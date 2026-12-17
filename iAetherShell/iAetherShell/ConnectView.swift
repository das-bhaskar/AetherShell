import SwiftUI
import AVFoundation

struct ConnectView: View {
    // The tunnel ID the hub prints, such as quiet-test-words.
    @State private var tunnelID: String = ""
    // The hub's key, remembered between launches: it does not change when the hub restarts.
    @State private var hubKey: String = HubKeyStore.load()
    @State private var sessionID: String = ""
    @State private var isConnected: Bool = false
    @State private var isSearching: Bool = false
    @State private var isShowingScanner = false
    // What the scanner read: "<tunnel ID>#<key>".
    @State private var scannedCode = ""
    @State private var errorMessage: String?

    private var client: HubClient? { HubClient.forTunnel(tunnelID, key: hubKey) }
    private var canSearch: Bool { !tunnelID.isEmpty && !hubKey.isEmpty }

    var body: some View {
        NavigationStack {
            VStack(spacing: 25) {
                Spacer().frame(height: 20)
                
                VStack(spacing: 8) {
                    Text("AetherShell")
                        .font(.system(size: 40, weight: .black, design: .rounded))
                    Text("Enter Tunnel ID to Connect")
                        .font(.subheadline)
                        .foregroundColor(.secondary)
                }

                VStack(alignment: .leading, spacing: 10) {
                    Text("Tunnel ID")
                        .font(.caption)
                        .fontWeight(.bold)
                        .foregroundColor(.blue)
                        .padding(.leading, 5)
                    
                    HStack {
                        TextField("e.g. awards-expenditure-attract", text: $tunnelID)
                            .textFieldStyle(PlainTextFieldStyle())
                            .autocapitalization(.none)
                            .disableAutocorrection(true)
                        
                        Button(action: { isShowingScanner = true }) {
                            Image(systemName: "qrcode.viewfinder")
                                .font(.title2)
                                .foregroundColor(.blue)
                        }
                    }
                    .padding()
                    .background(Color(.systemGray6))
                    .cornerRadius(12)
                    .overlay(
                        RoundedRectangle(cornerRadius: 12)
                            .stroke(Color.blue.opacity(0.3), lineWidth: 1)
                    )

                    Text("Key")
                        .font(.caption)
                        .fontWeight(.bold)
                        .foregroundColor(.blue)
                        .padding(.leading, 5)

                    TextField("Filled in by the QR code", text: $hubKey)
                        .textFieldStyle(PlainTextFieldStyle())
                        .font(.system(.body, design: .monospaced))
                        .autocapitalization(.none)
                        .disableAutocorrection(true)
                        .padding()
                        .background(Color(.systemGray6))
                        .cornerRadius(12)
                        .overlay(
                            RoundedRectangle(cornerRadius: 12)
                                .stroke(Color.blue.opacity(0.3), lineWidth: 1)
                        )
                }
                .padding(.horizontal)

                if isSearching {
                    ProgressView()
                        .progressViewStyle(CircularProgressViewStyle(tint: .blue))
                        .scaleEffect(1.5)
                } else if !sessionID.isEmpty {
                    VStack(spacing: 12) {
                        HStack {
                            Image(systemName: "checkmark.circle.fill")
                            Text("Ready: \(sessionID)")
                        }
                        .font(.headline)
                        .foregroundColor(.green)
                        
                        Button(action: {
                            self.sessionID = ""
                            Task { await findActiveSession() }
                        }) {
                            Text("Refresh Session")
                                .font(.footnote)
                                .foregroundColor(.blue)
                        }
                    }
                    .padding()
                    .background(Color.green.opacity(0.1))
                    .cornerRadius(10)
                }

                if let error = errorMessage {
                    Text(error)
                        .foregroundColor(.red)
                        .font(.footnote)
                        .multilineTextAlignment(.center)
                        .padding(.horizontal)
                }

                Spacer()

                Button(action: {
                    if sessionID.isEmpty {
                        Task { await findActiveSession() }
                    } else {
                        isConnected = true
                    }
                }) {
                    Text(sessionID.isEmpty ? "Search Session" : "Join AR View")
                        .font(.headline)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 16)
                        .background(canSearch ? Color.blue : Color.gray.opacity(0.5))
                        .foregroundColor(.white)
                        .cornerRadius(15)
                        .shadow(color: canSearch ? .blue.opacity(0.3) : .clear, radius: 10, x: 0, y: 5)
                        .padding(.horizontal)
                }
                .disabled(!canSearch || isSearching)
                
                Spacer().frame(height: 20)
            }
            .toolbar(.hidden, for: .navigationBar)
            .sheet(isPresented: $isShowingScanner) {
                ScannerView(scannedCode: $scannedCode)
            }
            .navigationDestination(isPresented: $isConnected) {
                if let client {
                    FrameViewerView(client: client, sessionID: sessionID)
                }
            }
            .onChange(of: scannedCode) {
                guard !scannedCode.isEmpty else { return }
                let code = HubClient.splitCode(scannedCode)
                scannedCode = ""
                tunnelID = code.tunnelID
                // A QR code from a hub without a key leaves the saved key as it is.
                if let key = code.key {
                    hubKey = key
                    if HubClient.isValidKey(key) { HubKeyStore.save(key) }
                }
            }
            .onChange(of: tunnelID) {
                // A session found through another tunnel belongs to another hub.
                sessionID = ""
                errorMessage = nil
            }
            .onChange(of: hubKey) {
                let key = hubKey.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
                if key != hubKey { hubKey = key }
                sessionID = ""
                errorMessage = nil
            }
        }
    }

    private func findActiveSession() async {
        guard HubClient.isValidKey(hubKey) else {
            errorMessage = "Enter the hub's key, shown as KEY under its QR code. Scanning the QR code fills it in."
            return
        }
        guard let client else {
            errorMessage = "Enter the tunnel ID the hub printed, such as quiet-test-words, or scan its QR code."
            return
        }

        isSearching = true
        errorMessage = nil
        defer { isSearching = false }

        do {
            let found = try await client.latestSession()
            // The hub accepted the key: keep it for next time.
            HubKeyStore.save(hubKey)
            if let id = found {
                sessionID = id
            } else {
                errorMessage = "The hub is running, but has no session yet. Press Y on the DS to start one."
            }
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}

// MARK: - Simple QR Scanner View
struct ScannerView: UIViewControllerRepresentable {
    @Binding var scannedCode: String
    @Environment(\.dismiss) private var dismiss

    func makeUIViewController(context: Context) -> ScannerViewController {
        let viewController = ScannerViewController()
        viewController.delegate = context.coordinator
        return viewController
    }

    func updateUIViewController(_ uiViewController: ScannerViewController, context: Context) {}

    func makeCoordinator() -> Coordinator {
        Coordinator(self)
    }

    class Coordinator: NSObject, ScannerViewControllerDelegate {
        var parent: ScannerView

        init(_ parent: ScannerView) {
            self.parent = parent
        }

        func didFindCode(_ code: String) {
            parent.scannedCode = code
            parent.dismiss()
        }
    }
}

// Simple Camera Logic
protocol ScannerViewControllerDelegate: AnyObject {
    func didFindCode(_ code: String)
}

class ScannerViewController: UIViewController, AVCaptureMetadataOutputObjectsDelegate {
    weak var delegate: ScannerViewControllerDelegate?
    private let captureSession = AVCaptureSession()
    private var previewLayer: AVCaptureVideoPreviewLayer?
    private var isConfigured = false
    private var hasFoundCode = false
    // startRunning and stopRunning block until the camera has changed state,
    // so they are called on this queue rather than the main thread.
    private let sessionQueue = DispatchQueue(label: "ScannerViewController.session")

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .black

        guard let videoCaptureDevice = AVCaptureDevice.default(for: .video),
              let videoInput = try? AVCaptureDeviceInput(device: videoCaptureDevice),
              captureSession.canAddInput(videoInput)
        else {
            showMessage("The camera is not available. Allow camera access in Settings, or type the tunnel ID and key.")
            return
        }
        captureSession.addInput(videoInput)

        let metadataOutput = AVCaptureMetadataOutput()
        guard captureSession.canAddOutput(metadataOutput) else {
            showMessage("The camera cannot read QR codes on this device. Type the tunnel ID and key instead.")
            return
        }
        captureSession.addOutput(metadataOutput)
        metadataOutput.setMetadataObjectsDelegate(self, queue: DispatchQueue.main)
        metadataOutput.metadataObjectTypes = [.qr]

        let previewLayer = AVCaptureVideoPreviewLayer(session: captureSession)
        previewLayer.frame = view.layer.bounds
        previewLayer.videoGravity = .resizeAspectFill
        view.layer.addSublayer(previewLayer)
        self.previewLayer = previewLayer
        isConfigured = true
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        previewLayer?.frame = view.layer.bounds
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        guard isConfigured, !hasFoundCode else { return }
        let session = captureSession
        sessionQueue.async { session.startRunning() }
    }

    // Covers every way of closing the scanner, not only a successful scan.
    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        stopCamera()
    }

    private func stopCamera() {
        let session = captureSession
        sessionQueue.async { session.stopRunning() }
    }

    private func showMessage(_ text: String) {
        let label = UILabel()
        label.text = text
        label.textColor = .white
        label.numberOfLines = 0
        label.textAlignment = .center
        label.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(label)
        NSLayoutConstraint.activate([
            label.centerYAnchor.constraint(equalTo: view.centerYAnchor),
            label.leadingAnchor.constraint(equalTo: view.layoutMarginsGuide.leadingAnchor),
            label.trailingAnchor.constraint(equalTo: view.layoutMarginsGuide.trailingAnchor),
        ])
    }

    func metadataOutput(_ output: AVCaptureMetadataOutput, didOutput metadataObjects: [AVMetadataObject], from connection: AVCaptureConnection) {
        // The camera can report the same code several times before it stops.
        guard !hasFoundCode,
              let readableObject = metadataObjects.first as? AVMetadataMachineReadableCodeObject,
              let stringValue = readableObject.stringValue
        else { return }
        hasFoundCode = true
        stopCamera()
        AudioServicesPlaySystemSound(SystemSoundID(kSystemSoundID_Vibrate))
        delegate?.didFindCode(stringValue)
    }
}
