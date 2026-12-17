import SwiftUI
import AVFoundation

struct ConnectView: View {
    // The tunnel ID the hub prints, such as quiet-test-words.
    @State private var tunnelID: String = ""
    @State private var sessionID: String = ""
    @State private var isConnected: Bool = false
    @State private var isSearching: Bool = false
    @State private var isShowingScanner = false
    @State private var errorMessage: String?

    private var client: HubClient? { HubClient.forTunnel(tunnelID) }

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
                        .background(tunnelID.isEmpty ? Color.gray.opacity(0.5) : Color.blue)
                        .foregroundColor(.white)
                        .cornerRadius(15)
                        .shadow(color: tunnelID.isEmpty ? .clear : .blue.opacity(0.3), radius: 10, x: 0, y: 5)
                        .padding(.horizontal)
                }
                .disabled(tunnelID.isEmpty || isSearching)
                
                Spacer().frame(height: 20)
            }
            .toolbar(.hidden, for: .navigationBar)
            .sheet(isPresented: $isShowingScanner) {
                ScannerView(scannedCode: $tunnelID)
            }
            .navigationDestination(isPresented: $isConnected) {
                if let client {
                    FrameViewerView(client: client, sessionID: sessionID)
                }
            }
            .onChange(of: tunnelID) {
                // A session found through another tunnel belongs to another hub.
                sessionID = ""
                errorMessage = nil
            }
        }
    }

    private func findActiveSession() async {
        guard let client else {
            errorMessage = "Enter the tunnel ID the hub printed, such as quiet-test-words, or scan its QR code."
            return
        }

        isSearching = true
        errorMessage = nil
        defer { isSearching = false }

        do {
            if let id = try await client.latestSession() {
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
    @Environment(\.presentationMode) var presentationMode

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
            parent.presentationMode.wrappedValue.dismiss()
        }
    }
}

// Simple Camera Logic
protocol ScannerViewControllerDelegate: AnyObject {
    func didFindCode(_ code: String)
}

class ScannerViewController: UIViewController, AVCaptureMetadataOutputObjectsDelegate {
    weak var delegate: ScannerViewControllerDelegate?
    var captureSession: AVCaptureSession!
    var previewLayer: AVCaptureVideoPreviewLayer!

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .black
        captureSession = AVCaptureSession()

        guard let videoCaptureDevice = AVCaptureDevice.default(for: .video) else { return }
        let videoInput: AVCaptureDeviceInput

        do {
            videoInput = try AVCaptureDeviceInput(device: videoCaptureDevice)
        } catch { return }

        if (captureSession.canAddInput(videoInput)) {
            captureSession.addInput(videoInput)
        } else { return }

        let metadataOutput = AVCaptureMetadataOutput()

        if (captureSession.canAddOutput(metadataOutput)) {
            captureSession.addOutput(metadataOutput)
            metadataOutput.setMetadataObjectsDelegate(self, queue: DispatchQueue.main)
            metadataOutput.metadataObjectTypes = [.qr]
        } else { return }

        previewLayer = AVCaptureVideoPreviewLayer(session: captureSession)
        previewLayer.frame = view.layer.bounds
        previewLayer.videoGravity = .resizeAspectFill
        view.layer.addSublayer(previewLayer)

        captureSession.startRunning()
    }

    func metadataOutput(_ output: AVCaptureMetadataOutput, didOutput metadataObjects: [AVMetadataObject], from connection: AVCaptureConnection) {
        if let metadataObject = metadataObjects.first {
            guard let readableObject = metadataObject as? AVMetadataMachineReadableCodeObject else { return }
            guard let stringValue = readableObject.stringValue else { return }
            AudioServicesPlaySystemSound(SystemSoundID(kSystemSoundID_Vibrate))
            delegate?.didFindCode(stringValue)
            captureSession.stopRunning()
        }
    }
}
