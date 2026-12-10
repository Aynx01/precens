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
        var ownerTracker = OwnerTracker()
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
    private var device: AVCaptureDevice?
    private var output: AVCaptureVideoDataOutput?
    private var inUseObservation: NSKeyValueObservation?
    /// Whether the camera is shared with another app (a video call), so Presence
    /// leaves its resolution and frame rate alone.
    private var isSharingCamera = false
    /// Whether Presence lowered the camera's frame rate and must put it back.
    private var loweredFrameRate = false
    private var analysisInterval: TimeInterval = 1.0 / 3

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
        // Another app (Zoom, Teams, FaceTime) may already be using the camera. Then
        // Presence must not lower the camera's resolution or frame rate, or the
        // call's video would drop to Presence's low-cost settings.
        let shared = device.isInUseByAnotherApplication
        session.sessionPreset = Self.preset(for: session, sharing: shared)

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
        output.videoSettings = Self.videoSettings(for: device, sharing: shared)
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
        self.device = device
        self.output = output
        isSharingCamera = shared
        analysisInterval = configuration.analysisInterval
        // After starting: the session applies its preset's frame rate when it starts.
        if !shared {
            loweredFrameRate = Self.lowerFrameRate(of: device, analysisInterval: configuration.analysisInterval)
        }
        inUseObservation = device.observe(\.isInUseByAnotherApplication, options: [.new]) { [weak self] device, _ in
            guard let self else { return }
            let inUse = device.isInUseByAnotherApplication
            self.sessionQueue.async { self.cameraSharingChanged(inUse) }
        }
        Self.log.info("Capture started on \(device.localizedName, privacy: .public)\(shared ? " (shared with another app)" : "", privacy: .public)")
    }

    private func teardownSession(_ explicitSession: AVCaptureSession? = nil) {
        observers.forEach(NotificationCenter.default.removeObserver)
        observers.removeAll()
        inUseObservation?.invalidate()
        inUseObservation = nil
        if loweredFrameRate, let device { Self.restoreFrameRate(of: device) }
        loweredFrameRate = false
        device = nil
        output = nil
        isSharingCamera = false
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
    @discardableResult
    private static func lowerFrameRate(of device: AVCaptureDevice, analysisInterval: TimeInterval) -> Bool {
        let wanted = min(15, max(5, 2 / analysisInterval))
        // The slowest rate the current format allows, but no slower than wanted.
        let ranges = device.activeFormat.videoSupportedFrameRateRanges
        guard let lowest = ranges.map(\.minFrameRate).min(),
              let highest = ranges.map(\.maxFrameRate).max() else { return false }
        let rate = min(max(wanted, lowest), highest)
        do {
            try device.lockForConfiguration()
            device.activeVideoMinFrameDuration = CMTime(seconds: 1 / rate, preferredTimescale: 600)
            device.unlockForConfiguration()
            log.info("Camera frame rate capped at \(rate, format: .fixed(precision: 1), privacy: .public) fps")
            return true
        } catch {
            log.debug("Couldn't lower frame rate: \(error.localizedDescription, privacy: .public)")
            return false
        }
    }

    /// Hands the camera's frame rate back to its default.
    private static func restoreFrameRate(of device: AVCaptureDevice) {
        do {
            try device.lockForConfiguration()
            device.activeVideoMinFrameDuration = .invalid
            device.unlockForConfiguration()
        } catch {
            log.debug("Couldn't restore frame rate: \(error.localizedDescription, privacy: .public)")
        }
    }

    /// VGA when Presence has the camera to itself, so frames are cheap to analyse.
    /// When the camera is shared, Presence never asks for less than the call uses:
    /// it asks for high quality and scales its own copy of each frame down instead.
    static func preset(for session: AVCaptureSession, sharing: Bool) -> AVCaptureSession.Preset {
        if sharing { return .high }
        if session.canSetSessionPreset(.vga640x480) { return .vga640x480 }
        return session.canSetSessionPreset(.low) ? .low : .high
    }

    /// Bi-planar YUV is Vision's native format. When the camera is shared and runs at
    /// the other app's resolution, frames are scaled down to 640 pixels wide for
    /// Presence only, which doesn't affect the other app.
    static func videoSettings(for device: AVCaptureDevice, sharing: Bool) -> [String: Any] {
        var settings: [String: Any] = [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange]
        guard sharing else { return settings }
        let dimensions = CMVideoFormatDescriptionGetDimensions(device.activeFormat.formatDescription)
        guard dimensions.width > 640, dimensions.height > 0 else { return settings }
        let height = Int((640 * Double(dimensions.height) / Double(dimensions.width) / 2).rounded()) * 2
        settings[kCVPixelBufferWidthKey as String] = 640
        settings[kCVPixelBufferHeightKey as String] = height
        return settings
    }

    /// Another app started or stopped using the camera, e.g. a call began or ended.
    private func cameraSharingChanged(_ inUse: Bool) {
        guard let session, let device, let output, inUse != isSharingCamera else { return }
        isSharingCamera = inUse
        if inUse, loweredFrameRate {
            Self.restoreFrameRate(of: device)
            loweredFrameRate = false
        }
        session.beginConfiguration()
        session.sessionPreset = Self.preset(for: session, sharing: inUse)
        output.videoSettings = Self.videoSettings(for: device, sharing: inUse)
        session.commitConfiguration()
        if !inUse {
            loweredFrameRate = Self.lowerFrameRate(of: device, analysisInterval: analysisInterval)
        }
        Self.log.info("Camera \(inUse ? "now shared with another app" : "no longer shared", privacy: .public)")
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
            $0.ownerTracker.reset()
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
        let templates = configuration.ownerTemplates.flatMap { $0.isEmpty ? nil : $0 }
        // Faces are always found with the rectangles request: it is fast and steady.
        // (Landmarks detection on the whole frame misses faces in many frames.)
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
        let thresholds = FaceFilter.thresholds(for: configuration.sensitivity)
        let faces = (request.results ?? []).filter {
            $0.confidence >= thresholds.minimumConfidence && $0.boundingBox.height >= thresholds.minimumRelativeHeight
        }
        let count = faces.count
        let nearby = (body.results ?? []).contains {
            BodyFilter.isNearby(confidence: $0.confidence, relativeHeight: $0.boundingBox.height)
        }
        var ownerInView: Bool?
        if let templates {
            ownerInView = recognizeOwner(among: faces, in: pixelBuffer, templates: templates, at: now)
        }
        emit(.sample(DetectionSample(faceCount: count, timestamp: now, personNearby: nearby, ownerInView: ownerInView)))
    }
}

extension CameraFaceDetector {
    /// Most faces compared with the owner per frame: the largest, nearest ones.
    private static let maximumFacesToRecognize = 3
    #if DEBUG
    private static let recognitionLog = Logger(subsystem: "com.yourcompany.presence", category: "recognition")
    #endif

    /// Whether the owner is among `faces`. Each face is embedded in memory and
    /// compared with the templates; only the yes/no leaves this function.
    private func recognizeOwner(among faces: [VNFaceObservation], in pixelBuffer: CVPixelBuffer,
                                templates: [FaceEmbedding], at time: TimeInterval) -> Bool {
        let size = CGSize(width: CVPixelBufferGetWidth(pixelBuffer), height: CVPixelBufferGetHeight(pixelBuffer))
        let embedder = try? FaceEmbedder.shared()
        let candidates = Array(faces.sorted { $0.boundingBox.height > $1.boundingBox.height }.prefix(Self.maximumFacesToRecognize))
        // Landmarks (to line each face up for the model) only for the faces found.
        var landmarked: [VNFaceObservation] = []
        if !candidates.isEmpty {
            let landmarks = VNDetectFaceLandmarksRequest()
            landmarks.inputFaceObservations = candidates
            try? VNImageRequestHandler(cvPixelBuffer: pixelBuffer, orientation: .up).perform([landmarks])
            landmarked = landmarks.results ?? []
        }
        let tracked: [OwnerTracker.Face] = candidates.map { face in
            let detailed = landmarked.first { OwnerTracker.iou($0.boundingBox, face.boundingBox) > 0.5 }
            guard let embedder, let detailed, let points = FacePoints(detailed, imageSize: size),
                  let embedding = try? embedder.embedding(of: pixelBuffer, points: points),
                  let score = OwnerMatcher.score(embedding, templates: templates) else {
                // Couldn't read this face (turned away, blurred): not a match, not a stranger.
                return OwnerTracker.Face(bounds: face.boundingBox, matchesOwner: false)
            }
            #if DEBUG
            Self.recognitionLog.notice("owner score \(score, format: .fixed(precision: 3), privacy: .public) height \(face.boundingBox.height, format: .fixed(precision: 2), privacy: .public)")
            #endif
            return OwnerTracker.Face(bounds: face.boundingBox,
                                     matchesOwner: score >= OwnerMatcher.threshold,
                                     isClearlyStranger: score < OwnerMatcher.strangerThreshold)
        }
        let owner = shared.withLock { $0.ownerTracker.update(tracked, at: time) }
        #if DEBUG
        Self.recognitionLog.notice("faces \(faces.count, privacy: .public) owner \(owner, privacy: .public)")
        #endif
        return owner
    }
}
