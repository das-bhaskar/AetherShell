import SwiftUI
import ARKit
import SceneKit

struct ARContainer: UIViewRepresentable {
    let frames: [UIImage]

    /// How long each frame is shown.
    static let frameInterval: TimeInterval = 0.1

    func makeUIView(context: Context) -> ARSCNView {
        let arView = ARSCNView()
        arView.delegate = context.coordinator
        context.coordinator.sceneView = arView
        context.coordinator.frames = frames

        // Dragging moves the drawing to the surface under the finger.
        let panGesture = UIPanGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.handlePan(_:)))
        arView.addGestureRecognizer(panGesture)

        let config = ARWorldTrackingConfiguration()
        config.planeDetection = .horizontal
        arView.session.run(config)

        context.coordinator.startFallbackTimer()
        return arView
    }

    func updateUIView(_ uiView: ARSCNView, context: Context) {
        context.coordinator.frames = frames
    }

    /// Stops the animation and the camera when the view is closed.
    static func dismantleUIView(_ uiView: ARSCNView, coordinator: Coordinator) {
        coordinator.stop()
        uiView.session.pause()
    }

    func makeCoordinator() -> Coordinator {
        Coordinator()
    }

    final class Coordinator: NSObject, ARSCNViewDelegate {
        var frames: [UIImage] = []
        weak var sceneView: ARSCNView?

        private var drawingNode: SCNNode?
        private var isPlaced = false
        private var frameIndex = 0
        private var animationTimer: Timer?
        private var fallbackTask: Task<Void, Never>?

        /// The drawing's longer side, in metres.
        private static let size: CGFloat = 0.4

        /// If no table has been found after three seconds, the drawing is
        /// placed in the air in front of the camera.
        func startFallbackTimer(after delay: Duration = .seconds(3)) {
            fallbackTask?.cancel()
            fallbackTask = Task { [weak self] in
                try? await Task.sleep(for: delay)
                guard !Task.isCancelled else { return }
                self?.placeInAir()
            }
        }

        func stop() {
            animationTimer?.invalidate()
            animationTimer = nil
            fallbackTask?.cancel()
            fallbackTask = nil
        }

        // Called on SceneKit's rendering thread.
        nonisolated func renderer(_ renderer: SCNSceneRenderer, didAdd node: SCNNode, for anchor: ARAnchor) {
            guard anchor is ARPlaneAnchor else { return }
            let point = anchor.transform.columns.3
            Task { @MainActor [weak self] in
                self?.place(at: SIMD3(point.x, point.y, point.z), onSurface: true)
            }
        }

        private func placeInAir() {
            guard !isPlaced else { return }
            guard let camera = sceneView?.session.currentFrame?.camera.transform else {
                // Tracking has not started yet.
                startFallbackTimer(after: .seconds(1))
                return
            }
            var ahead = matrix_identity_float4x4
            ahead.columns.3.z = -0.5 // 50 cm in front of the camera
            let point = matrix_multiply(camera, ahead).columns.3
            place(at: SIMD3(point.x, point.y, point.z), onSurface: false)
        }

        /// Adds the drawing at `point`; on a surface, it stands on it.
        private func place(at point: SIMD3<Float>, onSurface: Bool) {
            guard !isPlaced, let sceneView, let first = frames.first else { return }
            isPlaced = true
            fallbackTask?.cancel()

            // A thin card with the drawing's proportions. All frames of a
            // session are cropped alike, so the first frame's size applies.
            let width: CGFloat, height: CGFloat
            if first.size.width >= first.size.height {
                width = Self.size
                height = Self.size * first.size.height / max(first.size.width, 1)
            } else {
                width = Self.size * first.size.width / max(first.size.height, 1)
                height = Self.size
            }
            let node = SCNNode(geometry: SCNBox(width: width, height: height, length: 0.01, chamferRadius: 0))
            node.simdWorldPosition = onSurface ? point + SIMD3(0, Float(height) / 2, 0) : point

            // Upright, and turned about the vertical axis to face the viewer
            // whichever way the device is held.
            let facing = SCNBillboardConstraint()
            facing.freeAxes = .Y
            node.constraints = [facing]

            sceneView.scene.rootNode.addChildNode(node)
            drawingNode = node

            showNextFrame()
            animationTimer = Timer.scheduledTimer(withTimeInterval: ARContainer.frameInterval, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated { self?.showNextFrame() }
            }
        }

        /// Shows the current frame, starting with the first, then moves on.
        private func showNextFrame() {
            guard let node = drawingNode, !frames.isEmpty else { return }
            if frameIndex >= frames.count { frameIndex = 0 }
            node.geometry?.firstMaterial?.diffuse.contents = frames[frameIndex]
            frameIndex = (frameIndex + 1) % frames.count
        }

        @objc func handlePan(_ gesture: UIPanGestureRecognizer) {
            guard let sceneView, let node = drawingNode, let box = node.geometry as? SCNBox else { return }
            let location = gesture.location(in: sceneView)

            // Raycast to find where the touch meets a surface.
            guard let query = sceneView.raycastQuery(from: location, allowing: .estimatedPlane, alignment: .any),
                  let hit = sceneView.session.raycast(query).first
            else { return }
            let point = hit.worldTransform.columns.3
            var position = SIMD3(point.x, point.y, point.z)
            if hit.targetAlignment == .horizontal {
                position.y += Float(box.height) / 2 // stand on it
            }
            node.simdWorldPosition = position
        }
    }
}
