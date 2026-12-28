import AVFoundation
import SwiftUI

/// Live camera feed for a capture session.
struct CameraPreview: UIViewRepresentable {
    let session: AVCaptureSession

    func makeUIView(context: Context) -> PreviewView {
        let view = PreviewView()
        view.previewLayer.session = session
        view.previewLayer.videoGravity = .resizeAspectFill
        return view
    }

    func updateUIView(_ uiView: PreviewView, context: Context) {}

    final class PreviewView: UIView {
        override class var layerClass: AnyClass { AVCaptureVideoPreviewLayer.self }

        #if DEBUG
        private var lastSummary = ""
        #endif

        var previewLayer: AVCaptureVideoPreviewLayer {
            // Safe: layerClass guarantees the backing layer's type.
            layer as! AVCaptureVideoPreviewLayer
        }

        override func layoutSubviews() {
            super.layoutSubviews()
            // The connection only exists once the session has an input, so this is
            // re-applied on layout. The UI is portrait-only, hence a fixed 90°.
            if let connection = previewLayer.connection, connection.isVideoRotationAngleSupported(90) {
                connection.videoRotationAngle = 90
            }
            #if DEBUG
            let summary = "Preview \(Int(bounds.width))x\(Int(bounds.height)), connection \(previewLayer.connection != nil), session \(previewLayer.session != nil)"
            if summary != lastSummary {
                lastSummary = summary
                CameraDiagnostics.shared.add(summary)
            }
            #endif
        }
    }
}
