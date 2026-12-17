//
//  FrameViewerView.swift
//  iAetherShell
//
//  Created by Bhaskar Das on 2026-01-15.
//

import ARKit
import SwiftUI

struct FrameViewerView: View {
    let client: HubClient
    let sessionID: String

    private enum Phase {
        case waiting
        case downloading(count: Int)
        case failed(String)
        case ready(frames: [UIImage], description: String?)
    }

    @State private var phase = Phase.waiting
    @State private var attempt = 0

    /// Frames are decoded at most this large; the AR card is 40 cm across, so
    /// more detail would not be visible and would only use memory.
    private static let maxFramePixels = 512
    private static let pollInterval = Duration.seconds(2)

    var body: some View {
        ZStack {
            switch phase {
            case .waiting:
                progress("Waiting for the drawing. Press X on the DS when it is finished.")
            case .downloading(let count):
                progress(count == 1 ? "Downloading the frame..." : "Downloading \(count) frames...")
            case .failed(let message):
                failure(message)
            case .ready(let frames, let description):
                viewer(frames: frames, description: description)
            }
        }
        .task(id: attempt) { await load() }
        .navigationTitle("AetherShell AR")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func progress(_ text: String) -> some View {
        VStack(spacing: 20) {
            ProgressView()
                .scaleEffect(1.5)
            Text(text)
                .font(.headline)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
        }
        .padding()
    }

    private func failure(_ message: String) -> some View {
        VStack(spacing: 20) {
            Image(systemName: "exclamationmark.triangle")
                .font(.largeTitle)
                .foregroundStyle(.orange)
            Text(message)
                .multilineTextAlignment(.center)
            Button("Try Again") { attempt += 1 }
                .buttonStyle(.borderedProminent)
        }
        .padding()
    }

    @ViewBuilder
    private func viewer(frames: [UIImage], description: String?) -> some View {
        if ARWorldTrackingConfiguration.isSupported {
            ARContainer(frames: frames)
                .ignoresSafeArea()
        } else {
            // Without world tracking (the simulator, some iPads) the animation
            // is shown flat instead.
            FramePlayer(frames: frames)
                .padding()
        }

        VStack {
            HStack(alignment: .top) {
                label("Session \(sessionID)")
                Spacer()
                if let description, !description.isEmpty {
                    label(description, systemImage: "sparkles")
                }
            }
            .padding()

            Spacer()

            if ARWorldTrackingConfiguration.isSupported {
                Text("Point at a table, or wait a moment. Drag to move the drawing.")
                    .font(.footnote)
                    .multilineTextAlignment(.center)
                    .padding()
                    .background(.black.opacity(0.5))
                    .foregroundStyle(.white)
                    .clipShape(.rect(cornerRadius: 20))
                    .padding(.bottom, 30)
            }
        }
    }

    private func label(_ text: String, systemImage: String? = nil) -> some View {
        Group {
            if let systemImage {
                Label(text, systemImage: systemImage)
            } else {
                Text(text)
            }
        }
        .font(.caption)
        .padding(8)
        .background(.ultraThinMaterial)
        .clipShape(.rect(cornerRadius: 8))
    }

    private func load() async {
        phase = .waiting
        do {
            let result = try await finishedResult()
            let names = result.images ?? []
            guard !names.isEmpty else {
                throw HubError("The hub finished the session but rendered no frames.")
            }
            phase = .downloading(count: names.count)
            let frames = try await client.frames(named: names, maxPixels: Self.maxFramePixels)
            phase = .ready(frames: frames, description: result.aiDescription)
        } catch is CancellationError {
            // The view went away or Try Again started a new attempt.
        } catch {
            phase = .failed(error.localizedDescription)
        }
    }

    /// Asks the hub for the session's result until it is finished. The result
    /// stays "processing" until X is pressed on the DS.
    private func finishedResult() async throws -> SessionResult {
        while true {
            let result = try await client.result(for: sessionID)
            switch result.status {
            case "success":
                return result
            case "error":
                let reason = result.error.map { " \($0)." } ?? ""
                throw HubError("The hub could not render this session.\(reason)")
            case "processing":
                // A session that is replaced on the DS never finishes.
                let current = try await client.latestSession()
                guard current == sessionID else {
                    throw HubError(current.map { "The DS has started a new session, \($0). Go back and search again." }
                        ?? "The hub no longer has this session. Go back and search again.")
                }
                try await Task.sleep(for: Self.pollInterval)
            default:
                throw HubError("The hub reported an unknown state for this session, \"\(result.status)\".")
            }
        }
    }
}

/// Plays the frames flat on the screen, for devices without AR.
private struct FramePlayer: View {
    let frames: [UIImage]
    @State private var start = Date.now

    var body: some View {
        TimelineView(.periodic(from: start, by: ARContainer.frameInterval)) { context in
            let elapsed = context.date.timeIntervalSince(start)
            let index = Int((elapsed / ARContainer.frameInterval).rounded()) % frames.count
            Image(uiImage: frames[index])
                .resizable()
                .scaledToFit()
                .background(.white)
                .clipShape(.rect(cornerRadius: 12))
        }
    }
}
