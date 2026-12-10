import CoreImage
import CoreML
import os
import Vision

/// Five face points in image pixels, origin top-left: the eyes, the nose tip and the
/// mouth corners, ordered left to right as they appear in the image.
struct FacePoints: Sendable, Equatable {
    var leftEye: CGPoint
    var rightEye: CGPoint
    var nose: CGPoint
    var mouthLeft: CGPoint
    var mouthRight: CGPoint

    var all: [CGPoint] { [leftEye, rightEye, nose, mouthLeft, mouthRight] }

    /// Where the face model expects these points in its 112 x 112 input (the standard
    /// alignment the model was trained with).
    static let reference = FacePoints(
        leftEye: CGPoint(x: 38.2946, y: 51.6963),
        rightEye: CGPoint(x: 73.5318, y: 51.5014),
        nose: CGPoint(x: 56.0252, y: 71.7366),
        mouthLeft: CGPoint(x: 41.5493, y: 92.3655),
        mouthRight: CGPoint(x: 70.7299, y: 92.2041))

    /// Reads the five points from a Vision observation that has landmarks.
    init?(_ face: VNFaceObservation, imageSize: CGSize) {
        guard let landmarks = face.landmarks,
              let leftPupil = landmarks.leftPupil?.pointsInImage(imageSize: imageSize).first,
              let rightPupil = landmarks.rightPupil?.pointsInImage(imageSize: imageSize).first,
              let crest = landmarks.noseCrest?.pointsInImage(imageSize: imageSize), !crest.isEmpty,
              let lips = landmarks.outerLips?.pointsInImage(imageSize: imageSize), lips.count >= 2
        else { return nil }
        // Vision's image points start at the bottom left; flip to top-left.
        func flip(_ p: CGPoint) -> CGPoint { CGPoint(x: p.x, y: imageSize.height - p.y) }
        let eyes = [flip(leftPupil), flip(rightPupil)].sorted { $0.x < $1.x }
        // The nose crest runs from the bridge down to the tip: its lowest point.
        let tip = crest.map(flip).max { $0.y < $1.y }!
        let mouth = lips.map(flip)
        self.init(leftEye: eyes[0], rightEye: eyes[1], nose: tip,
                  mouthLeft: mouth.min { $0.x < $1.x }!, mouthRight: mouth.max { $0.x < $1.x }!)
    }

    init(leftEye: CGPoint, rightEye: CGPoint, nose: CGPoint, mouthLeft: CGPoint, mouthRight: CGPoint) {
        self.leftEye = leftEye
        self.rightEye = rightEye
        self.nose = nose
        self.mouthLeft = mouthLeft
        self.mouthRight = mouthRight
    }
}

enum FaceAlignment {
    /// The rotation, uniform scale and shift that best maps `source` onto
    /// `destination` (least squares, no mirroring). Both in top-left pixel space.
    static func similarityTransform(from source: [CGPoint], to destination: [CGPoint]) -> CGAffineTransform? {
        guard source.count == destination.count, source.count >= 2 else { return nil }
        let n = CGFloat(source.count)
        let sMean = CGPoint(x: source.map(\.x).reduce(0, +) / n, y: source.map(\.y).reduce(0, +) / n)
        let dMean = CGPoint(x: destination.map(\.x).reduce(0, +) / n, y: destination.map(\.y).reduce(0, +) / n)
        // As complex numbers: a = Σ conj(s)·d / Σ |s|², with both sets centred.
        var re: CGFloat = 0, im: CGFloat = 0, norm: CGFloat = 0
        for (s, d) in zip(source, destination) {
            let sx = s.x - sMean.x, sy = s.y - sMean.y
            let dx = d.x - dMean.x, dy = d.y - dMean.y
            re += sx * dx + sy * dy
            im += sx * dy - sy * dx
            norm += sx * sx + sy * sy
        }
        guard norm > 0 else { return nil }
        let a = re / norm, b = im / norm
        let tx = dMean.x - (a * sMean.x - b * sMean.y)
        let ty = dMean.y - (b * sMean.x + a * sMean.y)
        return CGAffineTransform(a: a, b: b, c: -b, d: a, tx: tx, ty: ty)
    }
}

enum FaceEmbedderError: Error {
    case modelMissing
    case alignmentFailed
    case renderFailed
}

/// Turns a face in a camera frame into a `FaceEmbedding` with the bundled SFace model
/// (OpenCV Zoo, Apache 2.0). Runs entirely on this Mac. The aligned 112 x 112 face
/// exists only in memory for the length of one call.
final class FaceEmbedder: @unchecked Sendable {
    static let side = 112

    private let model: MLModel
    private let context = CIContext(options: [.cacheIntermediates: false])
    private static let log = Logger(subsystem: "com.yourcompany.presence", category: "recognition")

    /// Loads the model once; later calls share it.
    static func shared() throws -> FaceEmbedder {
        try sharedResult.get()
    }

    private static let sharedResult: Result<FaceEmbedder, Error> = Result { try FaceEmbedder() }

    init(bundle: Bundle = .main) throws {
        guard let url = bundle.url(forResource: "SFace", withExtension: "mlmodelc") else {
            Self.log.error("SFace.mlmodelc is missing from the app bundle")
            throw FaceEmbedderError.modelMissing
        }
        let configuration = MLModelConfiguration()
        configuration.computeUnits = .all
        model = try MLModel(contentsOf: url, configuration: configuration)
    }

    /// The embedding of the face at `points` in `pixelBuffer`.
    func embedding(of pixelBuffer: CVPixelBuffer, points: FacePoints) throws -> FaceEmbedding {
        let image = CIImage(cvPixelBuffer: pixelBuffer)
        return try embedding(of: image, points: points)
    }

    func embedding(of image: CIImage, points: FacePoints) throws -> FaceEmbedding {
        let pixels = try alignedPixels(of: image, points: points)
        let side = Self.side
        let input = try MLMultiArray(shape: [1, 3, NSNumber(value: side), NSNumber(value: side)], dataType: .float32)
        let plane = side * side
        let pointer = input.dataPointer.bindMemory(to: Float32.self, capacity: 3 * plane)
        // RGB planes, 0…255, as the model was trained.
        for i in 0..<plane {
            pointer[i] = Float32(pixels[i * 4])
            pointer[plane + i] = Float32(pixels[i * 4 + 1])
            pointer[2 * plane + i] = Float32(pixels[i * 4 + 2])
        }
        let output = try model.prediction(from: MLDictionaryFeatureProvider(dictionary: ["face": input]))
        guard let values = output.featureValue(for: "embedding")?.multiArrayValue else { throw FaceEmbedderError.renderFailed }
        var vector = [Float](repeating: 0, count: values.count)
        for i in 0..<values.count { vector[i] = values[i].floatValue }
        return OwnerMatcher.normalised(vector)
    }

    /// The face rotated, scaled and cropped to 112 x 112 RGBA, rows top to bottom.
    func alignedPixels(of image: CIImage, points: FacePoints) throws -> [UInt8] {
        let side = CGFloat(Self.side)
        let height = image.extent.height
        guard let align = FaceAlignment.similarityTransform(from: points.all, to: FacePoints.reference.all) else {
            throw FaceEmbedderError.alignmentFailed
        }
        // Core Image works with the origin at the bottom left: flip in, align, flip out.
        let toTopLeft = CGAffineTransform(a: 1, b: 0, c: 0, d: -1, tx: -image.extent.minX, ty: height + image.extent.minY)
        let toBottomLeft = CGAffineTransform(a: 1, b: 0, c: 0, d: -1, tx: 0, ty: side)
        let aligned = image
            .transformed(by: toTopLeft.concatenating(align).concatenating(toBottomLeft))
            .cropped(to: CGRect(x: 0, y: 0, width: side, height: side))
        var pixels = [UInt8](repeating: 0, count: Self.side * Self.side * 4)
        context.render(aligned, toBitmap: &pixels, rowBytes: Self.side * 4,
                       bounds: CGRect(x: 0, y: 0, width: side, height: side),
                       format: .RGBA8, colorSpace: CGColorSpace(name: CGColorSpace.sRGB))
        return pixels
    }
}
