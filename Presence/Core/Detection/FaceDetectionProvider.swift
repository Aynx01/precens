import CoreGraphics
import Foundation

/// One analysed frame: how many qualifying faces were visible, and when.
/// `timestamp` is monotonic seconds (system uptime), never wall-clock time.
struct DetectionSample: Sendable, Equatable {
    let faceCount: Int
    let timestamp: TimeInterval
    /// A person's upper body fills a large part of the frame, whether or not a face
    /// was found: someone is sitting at the Mac looking down or away. Only keeps
    /// "away" from triggering; it never counts as a face or as a second person.
    var personNearby = false
    /// Whether the Mac's owner is among the faces. `nil` when owner recognition is
    /// off, and then every face counts as the user.
    var ownerInView: Bool?
}

/// What a detector needs to know to run.
struct DetectorConfiguration: Sendable, Equatable {
    /// `nil` selects the built-in camera, or the first available one.
    var cameraID: String?
    /// Minimum seconds between analysed frames.
    var analysisInterval: TimeInterval
    var sensitivity: DetectionSensitivity
    /// The owner's enrolled face templates. `nil` turns owner recognition off.
    var ownerTemplates: [FaceEmbedding]? = nil
}

enum DetectorFailure: Error, Sendable, Equatable {
    case permissionDenied
    case noCamera
    case selectedCameraNotFound
    case deviceDisconnected
    case configurationFailed(String)
    case runtimeError(String)
}

enum DetectorOutput: Sendable, Equatable {
    case sample(DetectionSample)
    case failure(DetectorFailure)
}

/// The boundary between the detection logic and the camera hardware.
/// `CameraFaceDetector` is the real implementation; tests use a mock.
@MainActor
protocol FaceDetectionProvider: AnyObject {
    /// Turns the camera on and returns a stream of samples and failures.
    /// The stream finishes when `stop()` is called.
    func start(configuration: DetectorConfiguration) async throws -> AsyncStream<DetectorOutput>
    /// Applies rate or sensitivity changes without restarting the camera.
    func update(configuration: DetectorConfiguration)
    /// Turns the camera off and releases the capture session. Safe to call repeatedly.
    func stop() async
}

/// Decides whether a Vision upper-body observation is someone sitting at the Mac.
enum BodyFilter {
    /// Seated at a laptop, your upper body fills well over half the frame height;
    /// someone walking past in the background is much smaller.
    static let minimumRelativeHeight: CGFloat = 0.4
    static let minimumConfidence: Float = 0.5

    static func isNearby(confidence: Float, relativeHeight: CGFloat) -> Bool {
        confidence >= minimumConfidence && relativeHeight >= minimumRelativeHeight
    }
}

/// Decides which Vision face observations count, based on sensitivity.
/// Pure, so it can be tested without Vision.
enum FaceFilter {
    struct Candidate: Sendable, Equatable {
        /// Vision's confidence, 0…1.
        let confidence: Float
        /// Face height as a fraction of the frame height, 0…1.
        let relativeHeight: CGFloat
    }

    struct Thresholds: Sendable, Equatable {
        let minimumConfidence: Float
        let minimumRelativeHeight: CGFloat
    }

    static func thresholds(for sensitivity: DetectionSensitivity) -> Thresholds {
        switch sensitivity {
        // A face at a normal laptop distance fills roughly 20–40% of the frame height.
        case .low: Thresholds(minimumConfidence: 0.8, minimumRelativeHeight: 0.12)
        case .balanced: Thresholds(minimumConfidence: 0.6, minimumRelativeHeight: 0.07)
        case .high: Thresholds(minimumConfidence: 0.4, minimumRelativeHeight: 0.035)
        }
    }

    static func count(_ candidates: [Candidate], sensitivity: DetectionSensitivity) -> Int {
        let t = thresholds(for: sensitivity)
        return candidates.filter {
            $0.confidence >= t.minimumConfidence && $0.relativeHeight >= t.minimumRelativeHeight
        }.count
    }
}
