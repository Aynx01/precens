import AVFoundation
import Observation
import os
import Vision

/// A short, user-started camera check used during onboarding. It counts faces and
/// reports where they are so a preview can draw boxes. Video appears on screen only
/// if the user chooses the live preview; frames are never stored.
@MainActor
@Observable
final class CameraTestSession {
    enum State: Equatable {
        case idle
        case starting
        case running
        case failed(String)
    }

    private(set) var state: State = .idle
    private(set) var faceCount = 0
    /// Face bounds in Vision's normalised coordinates (origin bottom-left).
    private(set) var faceBounds: [CGRect] = []
    /// Whether the user opted into seeing the video.
    private(set) var showsVideo = false

    @ObservationIgnored private let pipeline = CameraTestPipeline()

    /// The capture session, for a preview layer. Only meaningful while running.
    var captureSession: AVCaptureSession { pipeline.session }

    func start(cameraID: String?, sensitivity: DetectionSensitivity, showVideo: Bool) async {
        guard state != .running, state != .starting else {
            showsVideo = showVideo
            return
        }
        state = .starting
        showsVideo = showVideo
        pipeline.onFaces = { [weak self] bounds in
            Task { @MainActor in
                guard let self, self.state == .running else { return }
                self.faceBounds = bounds
                self.faceCount = bounds.count
            }
        }
        do {
            try await pipeline.start(cameraID: cameraID, sensitivity: sensitivity)
            state = .running
        } catch {
            let failure = error as? DetectorFailure
            state = .failed(failure.map { CameraUnavailableReason.message(for: $0) } ?? error.localizedDescription)
        }
    }

    func setShowsVideo(_ show: Bool) {
        showsVideo = show
    }

    func stop() async {
        pipeline.onFaces = nil
        await pipeline.stop()
        state = .idle
        faceCount = 0
        faceBounds = []
        showsVideo = false
    }
}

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

/// Capture + Vision for the camera test. Session work on `sessionQueue`, frames on `videoQueue`.
final class CameraTestPipeline: NSObject, @unchecked Sendable, AVCaptureVideoDataOutputSampleBufferDelegate {
    let session = AVCaptureSession()

    private let sessionQueue = DispatchQueue(label: "com.yourcompany.presence.cameratest.session")
    private let videoQueue = DispatchQueue(label: "com.yourcompany.presence.cameratest.video", qos: .userInitiated)
    private let shared = OSAllocatedUnfairLock(initialState: (sensitivity: DetectionSensitivity.balanced, last: 0.0))
    private let callback = OSAllocatedUnfairLock<(@Sendable ([CGRect]) -> Void)?>(initialState: nil)

    var onFaces: (@Sendable ([CGRect]) -> Void)? {
        get { callback.withLock { $0 } }
        set { callback.withLock { $0 = newValue } }
    }

    func start(cameraID: String?, sensitivity: DetectionSensitivity) async throws {
        shared.withLock { $0 = (sensitivity, 0) }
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
        let sensitivity: DetectionSensitivity? = shared.withLock { state in
            guard now - state.last >= 0.2 else { return nil }
            state.last = now
            return state.sensitivity
        }
        guard let sensitivity, let pixelBuffer = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }
        let request = VNDetectFaceRectanglesRequest()
        guard (try? VNImageRequestHandler(cvPixelBuffer: pixelBuffer, orientation: .up).perform([request])) != nil else { return }
        let thresholds = FaceFilter.thresholds(for: sensitivity)
        let bounds = (request.results ?? [])
            .filter { $0.confidence >= thresholds.minimumConfidence && $0.boundingBox.height >= thresholds.minimumRelativeHeight }
            .map(\.boundingBox)
        onFaces?(bounds)
    }
}
