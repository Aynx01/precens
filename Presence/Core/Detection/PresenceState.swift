import Foundation

/// Why the camera can't be used right now.
enum CameraUnavailableReason: Sendable, Equatable {
    case permissionNotDetermined
    case permissionDenied
    case restricted
    case noCamera
    case selectedCameraDisconnected
    case disconnected
    case failed(String)
}

/// What Presence currently believes about the space in front of the Mac.
/// The detection engine is the only source of the `userPresent`, `userAway` and
/// `additionalPerson` states; nothing in the UI sets them directly.
enum PresenceState: Sendable, Equatable {
    case notMonitoring
    case starting
    /// Monitoring, but nothing confirmed yet (or only additional-person detection is on).
    case monitoring
    case userPresent
    case userAway
    case additionalPerson(count: Int)
    case cameraUnavailable(CameraUnavailableReason)
}

/// A recorded environmental change. Persisted in Stage 6.
struct PresenceEvent: Sendable, Equatable, Identifiable {
    enum Kind: String, Sendable, Codable {
        case userDetected
        case userLeft
        case additionalPersonDetected
        case additionalPersonCleared
        case privacyModeActivated
        case privacyModeDeactivated
        case monitoringStarted
        case monitoringStopped
        case cameraDisconnected
        case cameraPermissionChanged
    }

    let id: UUID
    let kind: Kind
    let date: Date
    var faceCount: Int?

    init(id: UUID = UUID(), kind: Kind, date: Date = .now, faceCount: Int? = nil) {
        self.id = id
        self.kind = kind
        self.date = date
        self.faceCount = faceCount
    }
}
