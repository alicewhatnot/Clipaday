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

        var previewLayer: AVCaptureVideoPreviewLayer {
            // Safe: layerClass guarantees the backing layer's type.
            layer as! AVCaptureVideoPreviewLayer
        }

        override init(frame: CGRect) {
            super.init(frame: frame)
            // A half turn of an iPad (portrait to upside down, or landscape to landscape)
            // doesn't change the view's size, so it wouldn't trigger a layout by itself.
            NotificationCenter.default.addObserver(
                self, selector: #selector(orientationChanged),
                name: UIDevice.orientationDidChangeNotification, object: nil
            )
        }

        required init?(coder: NSCoder) { fatalError("Not used from a storyboard") }

        @objc private func orientationChanged() { setNeedsLayout() }

        override func layoutSubviews() {
            super.layoutSubviews()
            // The connection only exists once the session has an input, so this is
            // re-applied on layout. It follows the interface: always portrait on iPhone,
            // any way up on iPad. Capture orientation is set separately, from the device.
            let angle = Self.previewAngle(for: window?.windowScene?.effectiveGeometry.interfaceOrientation ?? .portrait)
            if let connection = previewLayer.connection, connection.isVideoRotationAngleSupported(angle) {
                connection.videoRotationAngle = angle
            }
        }

        /// The back camera's sensor is landscape, with its top towards the volume buttons.
        private static func previewAngle(for orientation: UIInterfaceOrientation) -> CGFloat {
            switch orientation {
            case .landscapeRight: 0
            case .portraitUpsideDown: 270
            case .landscapeLeft: 180
            default: 90
            }
        }
    }
}
