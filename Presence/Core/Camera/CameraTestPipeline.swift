import AVFoundation
import Observation
import os
import Vision

extension CameraUnavailableReason {
    static func message(for failure: DetectorFailure) -> String {
        switch failure {
        case .permissionDenied: "Camera access isn't allowed."
        case .noCamera: "No camera was found."
        case .selectedCameraNotFound: "The selected camera isn't connected."
        case .deviceDisconnected: "The camera was disconnected."
        case .configurationFailed(let message), .runtimeError(let message): message
        }
    }
}

/// Capture + Vision for the face scan (and a simple face count). Session work on `sessionQueue`, frames on `videoQueue`.
final class CameraTestPipeline: NSObject, @unchecked Sendable, AVCaptureVideoDataOutputSampleBufferDelegate {
    let session = AVCaptureSession()

    private let sessionQueue = DispatchQueue(label: "com.yourcompany.presence.cameratest.session")
    private let videoQueue = DispatchQueue(label: "com.yourcompany.presence.cameratest.video", qos: .userInitiated)
    private let shared = OSAllocatedUnfairLock(initialState: (sensitivity: DetectionSensitivity.balanced, last: 0.0, enrolling: false))
    private let callback = OSAllocatedUnfairLock<(@Sendable ([CGRect]) -> Void)?>(initialState: nil)
    private let enrollmentCallback = OSAllocatedUnfairLock<(@Sendable (EnrollmentFrame) -> Void)?>(initialState: nil)

    /// What one analysed frame offers a face scan.
    enum EnrollmentFrame: Sendable {
        case noFace
        case severalFaces
        case tooFar
        /// A face was found but couldn't be read, e.g. turned too far away.
        case unclear
        case face(FaceEmbedding)
    }

    /// Smallest face, as a share of the frame height, accepted for a scan.
    static let minimumEnrollmentFaceHeight: CGFloat = 0.2

    /// Set to scan a face instead of counting faces.
    var onEnrollmentFrame: (@Sendable (EnrollmentFrame) -> Void)? {
        get { enrollmentCallback.withLock { $0 } }
        set { enrollmentCallback.withLock { $0 = newValue } }
    }

    var onFaces: (@Sendable ([CGRect]) -> Void)? {
        get { callback.withLock { $0 } }
        set { callback.withLock { $0 = newValue } }
    }

    func start(cameraID: String?, sensitivity: DetectionSensitivity, enrolling: Bool = false) async throws {
        shared.withLock { $0 = (sensitivity, 0, enrolling) }
        try await withCheckedThrowingContinuation { (resume: CheckedContinuation<Void, Error>) in
            sessionQueue.async {
                do {
                    try self.configureAndStart(cameraID: cameraID)
                    resume.resume()
                } catch {
                    resume.resume(throwing: error)
                }
            }
        }
    }

    func stop() async {
        await withCheckedContinuation { (resume: CheckedContinuation<Void, Never>) in
            sessionQueue.async {
                self.session.stopRunning()
                self.session.beginConfiguration()
                for output in self.session.outputs {
                    (output as? AVCaptureVideoDataOutput)?.setSampleBufferDelegate(nil, queue: nil)
                    self.session.removeOutput(output)
                }
                self.session.inputs.forEach(self.session.removeInput)
                self.session.commitConfiguration()
                resume.resume()
            }
        }
    }

    private func configureAndStart(cameraID: String?) throws(DetectorFailure) {
        guard AVCaptureDevice.authorizationStatus(for: .video) == .authorized else { throw .permissionDenied }
        let device = try CameraFaceDetector.resolveDevice(id: cameraID)
        session.beginConfiguration()
        session.inputs.forEach(session.removeInput)
        session.outputs.forEach(session.removeOutput)
        if session.canSetSessionPreset(.vga640x480) { session.sessionPreset = .vga640x480 }
        guard let input = try? AVCaptureDeviceInput(device: device), session.canAddInput(input) else {
            session.commitConfiguration()
            throw .configurationFailed("The camera couldn't be opened.")
        }
        session.addInput(input)
        let output = AVCaptureVideoDataOutput()
        output.alwaysDiscardsLateVideoFrames = true
        output.videoSettings = [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange]
        output.setSampleBufferDelegate(self, queue: videoQueue)
        guard session.canAddOutput(output) else {
            session.commitConfiguration()
            throw .configurationFailed("The camera output couldn't be configured.")
        }
        session.addOutput(output)
        session.commitConfiguration()
        session.startRunning()
        guard session.isRunning else { throw .configurationFailed("The camera didn't start.") }
    }

    func captureOutput(_ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer, from connection: AVCaptureConnection) {
        let now = ProcessInfo.processInfo.systemUptime
        // A responsive 5 analyses per second for the test.
        let frame: (sensitivity: DetectionSensitivity, enrolling: Bool)? = shared.withLock { state in
            guard now - state.last >= 0.2 else { return nil }
            state.last = now
            return (state.sensitivity, state.enrolling)
        }
        guard let frame, let pixelBuffer = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }
        if frame.enrolling {
            onEnrollmentFrame?(Self.enrollmentFrame(from: pixelBuffer))
            return
        }
        let sensitivity = frame.sensitivity
        let request = VNDetectFaceRectanglesRequest()
        guard (try? VNImageRequestHandler(cvPixelBuffer: pixelBuffer, orientation: .up).perform([request])) != nil else { return }
        let thresholds = FaceFilter.thresholds(for: sensitivity)
        let bounds = (request.results ?? [])
            .filter { $0.confidence >= thresholds.minimumConfidence && $0.boundingBox.height >= thresholds.minimumRelativeHeight }
            .map(\.boundingBox)
        onFaces?(bounds)
    }
}

extension CameraTestPipeline {
    /// Finds the one face in a frame and turns it into an embedding, in memory.
    static func enrollmentFrame(from pixelBuffer: CVPixelBuffer) -> EnrollmentFrame {
        let request = VNDetectFaceLandmarksRequest()
        guard (try? VNImageRequestHandler(cvPixelBuffer: pixelBuffer, orientation: .up).perform([request])) != nil else {
            return .unclear
        }
        let faces = (request.results ?? []).filter { $0.confidence >= 0.5 && $0.boundingBox.height >= 0.08 }
        guard !faces.isEmpty else { return .noFace }
        guard faces.count == 1, let face = faces.first else { return .severalFaces }
        guard face.boundingBox.height >= minimumEnrollmentFaceHeight else { return .tooFar }
        let size = CGSize(width: CVPixelBufferGetWidth(pixelBuffer), height: CVPixelBufferGetHeight(pixelBuffer))
        guard let embedder = try? FaceEmbedder.shared(),
              let points = FacePoints(face, imageSize: size),
              let embedding = try? embedder.embedding(of: pixelBuffer, points: points) else { return .unclear }
        return .face(embedding)
    }
}
