import AVFoundation
import SwiftUI

/// Live camera video with face boxes. Shown only after the user chooses the preview.
struct CameraPreviewView: NSViewRepresentable {
    let session: AVCaptureSession
    let faceBounds: [CGRect]

    func makeNSView(context: Context) -> PreviewNSView {
        PreviewNSView(session: session)
    }

    func updateNSView(_ view: PreviewNSView, context: Context) {
        view.showFaces(faceBounds)
    }

    static func dismantleNSView(_ view: PreviewNSView, coordinator: ()) {
        view.previewLayer.session = nil
    }
}

final class PreviewNSView: NSView {
    let previewLayer: AVCaptureVideoPreviewLayer
    private let boxesLayer = CALayer()

    init(session: AVCaptureSession) {
        previewLayer = AVCaptureVideoPreviewLayer(session: session)
        super.init(frame: .zero)
        wantsLayer = true
        layer = CALayer()
        layer?.backgroundColor = NSColor.black.cgColor
        previewLayer.videoGravity = .resizeAspectFill
        layer?.addSublayer(previewLayer)
        layer?.addSublayer(boxesLayer)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        previewLayer.frame = bounds
        boxesLayer.frame = bounds
        CATransaction.commit()
    }

    /// Draws boxes for Vision bounds (normalised, origin bottom-left).
    func showFaces(_ faces: [CGRect]) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        boxesLayer.sublayers?.forEach { $0.removeFromSuperlayer() }
        for face in faces {
            // Vision → capture-device metadata space (origin top-left), then into the layer.
            let metadataRect = CGRect(x: face.minX, y: 1 - face.maxY, width: face.width, height: face.height)
            let rect = previewLayer.layerRectConverted(fromMetadataOutputRect: metadataRect)
            let box = CALayer()
            box.frame = rect
            box.borderWidth = 2
            box.cornerRadius = 6
            box.borderColor = NSColor(hex: 0x3CCB7F).cgColor
            boxesLayer.addSublayer(box)
        }
        CATransaction.commit()
    }
}
