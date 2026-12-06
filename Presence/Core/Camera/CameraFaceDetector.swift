import AVFoundation
import os
import Vision

/// Captures low-resolution frames with AVFoundation and counts faces with Vision.
///
/// Threading: capture session work runs on `sessionQueue`; frames arrive on
/// `videoQueue`. State shared between them lives in `shared`, behind a lock.
/// Pixel buffers are analysed in place and released when the delegate callback
/// returns. Nothing is copied, written to disk or kept.
final class CameraFaceDetector: NSObject, @unchecked Sendable {
    private struct Shared {
        var continuation: AsyncStream<DetectorOutput>.Continuation?
        var configuration = DetectorConfiguration(cameraID: nil, analysisInterval: 1.0 / 3, sensitivity: .balanced)
        var lastAnalysis: TimeInterval = 0
        var isAnalysing = false
        var framesDelivered = 0
        var framesAnalysed = 0
    }

    /// Frames the camera delivered and frames actually analysed since start (diagnostics).
    var frameCounts: (delivered: Int, analysed: Int) {
        shared.withLock { ($0.framesDelivered, $0.framesAnalysed) }
    }

    private let shared = OSAllocatedUnfairLock(initialState: Shared())
    private let sessionQueue = DispatchQueue(label: "com.yourcompany.presence.camera.session")
    private let videoQueue = DispatchQueue(label: "com.yourcompany.presence.camera.video", qos: .utility)
    private static let log = Logger(subsystem: "com.yourcompany.presence", category: "camera")

    // Confined to sessionQueue.
    private var session: AVCaptureSession?
    private var observers: [NSObjectProtocol] = []

    /// Finds the device for a camera ID: the built-in camera when `nil`.
    static func resolveDevice(id: String?) throws(DetectorFailure) -> AVCaptureDevice {
        let discovery = AVCaptureDevice.DiscoverySession(
            deviceTypes: [.builtInWideAngleCamera, .external, .continuityCamera],
            mediaType: .video,
            position: .unspecified
        )
        let devices = discovery.devices
        if let id {
            guard let device = devices.first(where: { $0.uniqueID == id }) else { throw .selectedCameraNotFound }
            return device
        }
        guard let device = devices.first(where: { $0.deviceType == .builtInWideAngleCamera }) ?? devices.first else {
            throw .noCamera
        }
        return device
    }

    // MARK: - Session lifecycle (sessionQueue)

    private func startSession(configuration: DetectorConfiguration) throws(DetectorFailure) {
        teardownSession()

        guard AVCaptureDevice.authorizationStatus(for: .video) == .authorized else { throw .permissionDenied }
        let device = try Self.resolveDevice(id: configuration.cameraID)

        let session = AVCaptureSession()
        session.beginConfiguration()
        // Face detection doesn't need more than VGA; smaller frames cost less to analyse.
        if session.canSetSessionPreset(.vga640x480) {
            session.sessionPreset = .vga640x480
        } else if session.canSetSessionPreset(.low) {
            session.sessionPreset = .low
        }

        let input: AVCaptureDeviceInput
        do {
            input = try AVCaptureDeviceInput(device: device)
        } catch {
            session.commitConfiguration()
            throw .configurationFailed(error.localizedDescription)
        }
        guard session.canAddInput(input) else {
            session.commitConfiguration()
            throw .configurationFailed("The camera can't be added to the capture session.")
        }
        session.addInput(input)

        let output = AVCaptureVideoDataOutput()
        output.alwaysDiscardsLateVideoFrames = true
        // Bi-planar YUV is Vision's native format, so no conversion is needed.
        output.videoSettings = [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange]
        output.setSampleBufferDelegate(self, queue: videoQueue)
        guard session.canAddOutput(output) else {
            session.commitConfiguration()
            throw .configurationFailed("The capture output can't be added to the capture session.")
        }
        session.addOutput(output)
        session.commitConfiguration()

        let center = NotificationCenter.default
        observers.append(center.addObserver(forName: AVCaptureSession.runtimeErrorNotification, object: session, queue: nil) { [weak self] note in
            let error = note.userInfo?[AVCaptureSessionErrorKey] as? Error
            self?.emit(.failure(.runtimeError(error?.localizedDescription ?? "The camera stopped unexpectedly.")))
        })
        observers.append(center.addObserver(forName: AVCaptureDevice.wasDisconnectedNotification, object: device, queue: nil) { [weak self] _ in
            self?.emit(.failure(.deviceDisconnected))
        })

        session.startRunning()
        guard session.isRunning else {
            teardownSession(session)
            throw .configurationFailed("The camera didn't start. Another app may be using it exclusively.")
        }
        self.session = session
        // After starting: the session applies its preset's frame rate when it starts.
        Self.lowerFrameRate(of: device, analysisInterval: configuration.analysisInterval)
        Self.log.info("Capture started on \(device.localizedName, privacy: .public)")
    }

    private func teardownSession(_ explicitSession: AVCaptureSession? = nil) {
        observers.forEach(NotificationCenter.default.removeObserver)
        observers.removeAll()
        guard let session = explicitSession ?? session else { return }
        session.stopRunning()
        session.beginConfiguration()
        for output in session.outputs {
            (output as? AVCaptureVideoDataOutput)?.setSampleBufferDelegate(nil, queue: nil)
            session.removeOutput(output)
        }
        session.inputs.forEach(session.removeInput)
        session.commitConfiguration()
        self.session = nil
        Self.log.info("Capture stopped and session released")
    }

    /// Asks the camera itself for fewer frames, when the device supports it, so frames
    /// we would drop are never produced. Failure is harmless: throttling still applies.
    private static func lowerFrameRate(of device: AVCaptureDevice, analysisInterval: TimeInterval) {
        let wanted = min(15, max(5, 2 / analysisInterval))
        // The slowest rate the current format allows, but no slower than wanted.
        let ranges = device.activeFormat.videoSupportedFrameRateRanges
        guard let lowest = ranges.map(\.minFrameRate).min(),
              let highest = ranges.map(\.maxFrameRate).max() else { return }
        let rate = min(max(wanted, lowest), highest)
        do {
            try device.lockForConfiguration()
            device.activeVideoMinFrameDuration = CMTime(seconds: 1 / rate, preferredTimescale: 600)
            device.unlockForConfiguration()
            log.info("Camera frame rate capped at \(rate, format: .fixed(precision: 1), privacy: .public) fps")
        } catch {
            log.debug("Couldn't lower frame rate: \(error.localizedDescription, privacy: .public)")
        }
    }

    // MARK: - Output

    private func emit(_ output: DetectorOutput) {
        let continuation = shared.withLock { $0.continuation }
        continuation?.yield(output)
    }
}

extension CameraFaceDetector: FaceDetectionProvider {
    func start(configuration: DetectorConfiguration) async throws -> AsyncStream<DetectorOutput> {
        let (stream, continuation) = AsyncStream.makeStream(of: DetectorOutput.self, bufferingPolicy: .bufferingNewest(16))
        shared.withLock {
            $0.continuation?.finish()
            $0.continuation = continuation
            $0.configuration = configuration
            $0.lastAnalysis = 0
            $0.framesDelivered = 0
            $0.framesAnalysed = 0
            $0.isAnalysing = false
        }
        do {
            try await withCheckedThrowingContinuation { (resume: CheckedContinuation<Void, Error>) in
                sessionQueue.async {
                    do {
                        try self.startSession(configuration: configuration)
                        resume.resume()
                    } catch {
                        resume.resume(throwing: error)
                    }
                }
            }
        } catch {
            shared.withLock { $0.continuation = nil }
            continuation.finish()
            throw error
        }
        return stream
    }

    func update(configuration: DetectorConfiguration) {
        shared.withLock { $0.configuration = configuration }
    }

    func stop() async {
        let continuation = shared.withLock { state -> AsyncStream<DetectorOutput>.Continuation? in
            defer { state.continuation = nil }
            return state.continuation
        }
        continuation?.finish()
        await withCheckedContinuation { (resume: CheckedContinuation<Void, Never>) in
            sessionQueue.async {
                self.teardownSession()
                resume.resume()
            }
        }
    }
}

extension CameraFaceDetector: AVCaptureVideoDataOutputSampleBufferDelegate {
    func captureOutput(_ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer, from connection: AVCaptureConnection) {
        let now = ProcessInfo.processInfo.systemUptime

        // Throttle: analyse at most one frame per interval, never two at once.
        let configuration: DetectorConfiguration? = shared.withLock { state in
            state.framesDelivered += 1
            guard state.continuation != nil, !state.isAnalysing,
                  now - state.lastAnalysis >= state.configuration.analysisInterval else { return nil }
            state.lastAnalysis = now
            state.isAnalysing = true
            state.framesAnalysed += 1
            return state.configuration
        }
        guard let configuration else { return }
        defer { shared.withLock { $0.isAnalysing = false } }

        guard let pixelBuffer = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }
        let request = VNDetectFaceRectanglesRequest()
        // Bodies only matter when no face is found (looking down, turned away), which
        // is when a short absence timeout would otherwise lock you out.
        let body = VNDetectHumanRectanglesRequest()
        body.upperBodyOnly = true
        do {
            try VNImageRequestHandler(cvPixelBuffer: pixelBuffer, orientation: .up).perform([request, body])
        } catch {
            Self.log.error("Vision request failed: \(error.localizedDescription, privacy: .public)")
            return
        }
        let candidates = (request.results ?? []).map {
            FaceFilter.Candidate(confidence: $0.confidence, relativeHeight: $0.boundingBox.height)
        }
        let count = FaceFilter.count(candidates, sensitivity: configuration.sensitivity)
        let nearby = (body.results ?? []).contains {
            BodyFilter.isNearby(confidence: $0.confidence, relativeHeight: $0.boundingBox.height)
        }
        emit(.sample(DetectionSample(faceCount: count, timestamp: now, personNearby: nearby)))
    }
}
