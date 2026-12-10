import AVFoundation
import Observation

/// A user-started face scan that sets up owner recognition. The video is shown only
/// in the window doing the scan; frames are analysed in memory and never stored.
/// Only the resulting templates (numbers) are kept, and only once the user saves them.
@MainActor
@Observable
final class FaceEnrollmentSession {
    enum State: Equatable {
        case idle
        case starting
        case scanning
        case finished
        case failed(String)
    }

    enum Hint: Equatable {
        case lookAtCamera
        case onlyYou
        case moveCloser
        case turnSlowly
        case sameFace

        var text: String {
            switch self {
            case .lookAtCamera: "Look at the camera."
            case .onlyYou: "Make sure only you are in view."
            case .moveCloser: "Move a little closer."
            case .turnSlowly: "Slowly move your head in a circle."
            case .sameFace: "Only you, please. Keep your face in the circle."
            }
        }
    }

    private(set) var state: State = .idle
    private(set) var hint: Hint = .lookAtCamera
    private(set) var progress: Double = 0
    /// The scanned templates, once the scan has finished.
    private(set) var templates: [FaceEmbedding]?

    @ObservationIgnored private let pipeline = CameraTestPipeline()
    @ObservationIgnored private var enrollment = FaceEnrollment()

    var captureSession: AVCaptureSession { pipeline.session }

    func start(cameraID: String?) async {
        guard state != .scanning, state != .starting else { return }
        guard (try? FaceEmbedder.shared()) != nil else {
            state = .failed("Face recognition isn't available on this Mac.")
            return
        }
        enrollment.reset()
        progress = 0
        templates = nil
        hint = .lookAtCamera
        state = .starting
        pipeline.onEnrollmentFrame = { [weak self] frame in
            let time = ProcessInfo.processInfo.systemUptime
            Task { @MainActor in self?.handle(frame, at: time) }
        }
        do {
            try await pipeline.start(cameraID: cameraID, sensitivity: .balanced, enrolling: true)
            if state == .starting { state = .scanning }
        } catch {
            pipeline.onEnrollmentFrame = nil
            let failure = error as? DetectorFailure
            state = .failed(failure.map { CameraUnavailableReason.message(for: $0) } ?? error.localizedDescription)
        }
    }

    /// Stops the camera. Templates from a finished scan are kept until `reset()`.
    func stop() async {
        pipeline.onEnrollmentFrame = nil
        await pipeline.stop()
        if state != .finished { state = .idle }
    }

    /// Forgets a finished scan so a new one can start.
    func reset() async {
        await stop()
        enrollment.reset()
        templates = nil
        progress = 0
        state = .idle
    }

    private func handle(_ frame: CameraTestPipeline.EnrollmentFrame, at time: TimeInterval) {
        guard state == .scanning else { return }
        switch frame {
        case .noFace, .unclear: hint = .lookAtCamera
        case .severalFaces: hint = .onlyYou
        case .tooFar: hint = .moveCloser
        case .face(let embedding):
            switch enrollment.offer(embedding, at: time) {
            case .inconsistent: hint = .sameFace
            case .accepted, .tooSimilar, .tooSoon: hint = .turnSlowly
            case .complete:
                templates = enrollment.samples
                state = .finished
                Task { await stop() }
            }
            progress = enrollment.progress
        }
    }
}
