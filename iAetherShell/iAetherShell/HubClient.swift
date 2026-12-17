import Foundation
import ImageIO
import UIKit

/// A failure to show to the user, already worded for them.
struct HubError: LocalizedError {
    let message: String
    init(_ message: String) { self.message = message }
    var errorDescription: String? { message }
}

/// What the hub reports for a session at `/session/results/{id}`.
nonisolated struct SessionResult: Decodable, Sendable {
    let status: String
    let images: [String]?
    let aiDescription: String?
    let error: String?

    enum CodingKeys: String, CodingKey {
        case status, images, error
        case aiDescription = "ai_description"
    }
}

/// Talks to the hub's iPhone port, through the cloudflared tunnel.
nonisolated struct HubClient: Sendable {
    let baseURL: URL
    /// Sent with every request; the hub refuses requests without it.
    let key: String

    /// Whether `key` can be the hub's key: 8 to 64 lowercase letters and digits.
    static func isValidKey(_ key: String) -> Bool {
        let allowed = Set("abcdefghijklmnopqrstuvwxyz0123456789")
        return (8...64).contains(key.count) && key.allSatisfy(allowed.contains)
    }

    /// Splits the code in the hub's QR code, `<tunnel ID>#<key>`. Text without a
    /// `#` is a tunnel ID alone.
    static func splitCode(_ code: String) -> (tunnelID: String, key: String?) {
        guard let hash = code.firstIndex(of: "#") else { return (code, nil) }
        let key = code[code.index(after: hash)...].trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return (String(code[..<hash]), key)
    }

    /// The hub's address for a tunnel ID as the hub prints it, such as
    /// `quiet-test-words`, or for a full trycloudflare.com address. Nil if the
    /// text cannot be either, or if `key` is not a valid key.
    static func forTunnel(_ input: String, key: String) -> HubClient? {
        guard isValidKey(key) else { return nil }
        var text = input.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        #if DEBUG
        // Development builds can reach a hub on this Mac from the simulator,
        // for example with localhost:8443.
        if let url = URL(string: "http://\(text)"), url.port != nil, url.path.isEmpty,
           url.host == "localhost" || url.host == "127.0.0.1" {
            return HubClient(baseURL: url, key: key)
        }
        #endif
        for scheme in ["https://", "http://"] where text.hasPrefix(scheme) {
            text.removeFirst(scheme.count)
        }
        while text.hasSuffix("/") { text.removeLast() }
        let domain = ".trycloudflare.com"
        if text.hasSuffix(domain) { text.removeLast(domain.count) }
        let allowed = Set("abcdefghijklmnopqrstuvwxyz0123456789-")
        guard !text.isEmpty, text.count <= 63, text.allSatisfy(allowed.contains),
              text.first != "-", text.last != "-",
              let url = URL(string: "https://\(text)\(domain)")
        else { return nil }
        return HubClient(baseURL: url, key: key)
    }

    private static let session: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 20
        config.requestCachePolicy = .reloadIgnoringLocalCacheData
        return URLSession(configuration: config)
    }()

    /// The current session's ID, or nil if the hub has none.
    func latestSession() async throws -> String? {
        let data = try await get(["session", "latest"])
        let text = String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        if text == "NONE" { return nil }
        let hex = Set("0123456789abcdef")
        guard text.count == 8, text.allSatisfy(hex.contains) else {
            throw HubError("This address answered, but not as an AetherShell hub. Check the tunnel ID.")
        }
        return text
    }

    func result(for sessionID: String) async throws -> SessionResult {
        let data = try await get(["session", "results", sessionID])
        do {
            return try JSONDecoder().decode(SessionResult.self, from: data)
        } catch {
            throw HubError("The hub's answer about this session could not be read.")
        }
    }

    /// Downloads the named frames, a few at a time, in the order given. Each is
    /// scaled down so that its longer side is at most `maxPixels`.
    @concurrent func frames(named names: [String], maxPixels: Int) async throws -> [UIImage] {
        var images = [UIImage?](repeating: nil, count: names.count)
        try await withThrowingTaskGroup(of: (Int, UIImage).self) { group in
            var next = 0
            func startNext() {
                guard next < names.count else { return }
                let index = next
                next += 1
                group.addTask { (index, try await frame(named: names[index], number: index + 1, maxPixels: maxPixels)) }
            }
            for _ in 0..<4 { startNext() }
            // Each result is stored by the index it was requested with, so the
            // order does not depend on which download finishes first.
            while let (index, image) = try await group.next() {
                images[index] = image
                startNext()
            }
        }
        return images.compactMap { $0 }
    }

    @concurrent private func frame(named name: String, number: Int, maxPixels: Int) async throws -> UIImage {
        guard !name.isEmpty, !name.contains("/"), name != ".", name != ".." else {
            throw HubError("The hub listed a frame with an invalid name.")
        }
        let data: Data
        do {
            data = try await get(["output", name])
        } catch let error as HubError {
            throw HubError("Frame \(number) could not be downloaded. \(error.message)")
        }
        guard let image = Self.downsample(data, maxPixels: maxPixels) else {
            throw HubError("Frame \(number) is not an image the app can read.")
        }
        return image
    }

    /// Decodes an image at a reduced size without decoding it at full size first.
    private static func downsample(_ data: Data, maxPixels: Int) -> UIImage? {
        let sourceOptions = [kCGImageSourceShouldCache: false] as CFDictionary
        guard let source = CGImageSourceCreateWithData(data as CFData, sourceOptions) else { return nil }
        let options = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixels,
        ] as CFDictionary
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options) else { return nil }
        return UIImage(cgImage: image)
    }

    private func get(_ components: [String]) async throws -> Data {
        var url = baseURL
        for component in components { url.append(component: component) }
        var request = URLRequest(url: url)
        request.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await Self.session.data(for: request)
        } catch let error as URLError {
            if error.code == .cancelled { throw CancellationError() }
            throw HubError(describe(error))
        }
        guard let http = response as? HTTPURLResponse else {
            throw HubError("The hub's answer could not be read.")
        }
        guard http.statusCode == 200 else { throw HubError(describe(status: http.statusCode)) }
        return data
    }

    private func describe(_ error: URLError) -> String {
        switch error.code {
        case .cannotFindHost, .dnsLookupFailed:
            return "No hub was found at this tunnel ID. The ID changes every time the hub starts: scan the new QR code."
        case .notConnectedToInternet, .networkConnectionLost, .dataNotAllowed:
            return "This device is not connected to the internet."
        case .timedOut:
            return "The hub did not answer in time. Check that it is still running."
        default:
            return "The hub could not be reached: \(error.localizedDescription)"
        }
    }

    private func describe(status: Int) -> String {
        switch status {
        case 530:
            // Cloudflare's answer when no tunnel is running under this name.
            return "No hub is running at this tunnel ID. The ID changes every time the hub starts: scan the new QR code."
        case 502, 503, 504:
            return "The tunnel is running, but the hub behind it did not answer (HTTP \(status)). Check that the hub is running."
        case 401:
            return "The hub did not accept the key. Scan the hub's QR code again, or type the key it shows."
        case 404:
            return "The hub does not have it (HTTP 404). It may have started a new session."
        default:
            return "The hub answered with HTTP \(status)."
        }
    }
}
