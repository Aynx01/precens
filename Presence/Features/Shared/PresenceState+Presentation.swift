import Foundation

/// User-facing wording and styling for a `PresenceState`. Kept out of Core so the
/// detection layer has no UI dependencies.
struct StatePresentation: Equatable {
    let eyebrow: String
    let title: String
    let detail: String
    let tone: StatusTone
    let symbol: String
    let menuBarSymbol: String
    /// The part of `title` the dashboard shows in colour, if any.
    var highlight: String? = nil
}

extension PresenceState {
    var presentation: StatePresentation {
        switch self {
        case .notMonitoring:
            StatePresentation(
                eyebrow: "Protection off",
                title: "Protection is off",
                detail: "The camera is off, so nothing happens when you step away. Turn on protection and Presence hides your screen every time you leave.",
                tone: .inactive, symbol: "circle.dashed", menuBarSymbol: "circle.dashed", highlight: "Protection")
        case .starting:
            StatePresentation(
                eyebrow: "Starting",
                title: "Starting camera…",
                detail: "Presence is connecting to the camera.",
                tone: .neutral, symbol: "camera", menuBarSymbol: "circle.dotted")
        case .monitoring:
            StatePresentation(
                eyebrow: "Protection on",
                title: "Watching your workspace",
                detail: "The camera is on. Presence is waiting for a steady reading before it reports anything.",
                tone: .positive, symbol: "viewfinder", menuBarSymbol: "person.crop.circle.badge.checkmark", highlight: "workspace")
        case .userPresent:
            StatePresentation(
                eyebrow: "Protection on",
                title: "You're at your Mac",
                detail: "Someone is in view of the camera, or was moments ago.",
                tone: .positive, symbol: "person.fill", menuBarSymbol: "person.fill", highlight: "your Mac")
        case .userAway:
            StatePresentation(
                eyebrow: "Protection on",
                title: "You've stepped away",
                detail: "No face has been in view for your absence timeout.",
                tone: .attention, symbol: "person.slash", menuBarSymbol: "person.slash", highlight: "away")
        case .additionalPerson(let count):
            StatePresentation(
                eyebrow: "Additional person detected",
                title: "\(count) people in view",
                detail: "More than one face is visible to the camera. This does not mean anyone is reading your screen.",
                tone: .alert, symbol: "person.2.fill", menuBarSymbol: "person.2.fill", highlight: "\(count) people")
        case .cameraUnavailable(let reason):
            reason.presentation
        }
    }
}

private extension CameraUnavailableReason {
    var presentation: StatePresentation {
        let (title, detail): (String, String) = switch self {
        case .permissionNotDetermined:
            ("Camera access needed", "Presence needs your permission before it can use the camera.")
        case .permissionDenied:
            ("Camera access is off", "Allow Presence in System Settings > Privacy & Security > Camera to turn on protection.")
        case .restricted:
            ("Camera access is restricted", "A device management profile or Screen Time setting blocks camera access on this Mac.")
        case .noCamera:
            ("No camera found", "Connect a camera, or open your MacBook's lid, to use Presence.")
        case .selectedCameraDisconnected:
            ("Selected camera disconnected", "Reconnect it, or choose another camera in Detection settings.")
        case .disconnected:
            ("Camera disconnected", "Monitoring will resume when the camera is available again.")
        case .failed(let message):
            ("Camera error", message)
        }
        return StatePresentation(
            eyebrow: "Camera unavailable", title: title, detail: detail,
            tone: .alert, symbol: "video.slash", menuBarSymbol: "video.slash")
    }
}

extension CameraPermission {
    var title: String {
        switch self {
        case .notDetermined: "Not requested"
        case .authorized: "Allowed"
        case .denied: "Denied"
        case .restricted: "Restricted"
        }
    }

    var tone: StatusTone {
        switch self {
        case .authorized: .positive
        case .notDetermined: .neutral
        case .denied, .restricted: .alert
        }
    }
}

extension PresenceEvent.Kind {
    var symbol: String {
        switch self {
        case .userDetected: "person.fill"
        case .userLeft: "person.slash"
        case .additionalPersonDetected: "person.2.fill"
        case .additionalPersonCleared: "person.2"
        case .privacyModeActivated: "eye.slash.fill"
        case .privacyModeDeactivated: "eye"
        case .monitoringStarted: "play.circle"
        case .monitoringStopped: "stop.circle"
        case .cameraDisconnected: "video.slash"
        case .cameraPermissionChanged: "lock.shield"
        }
    }

    var tone: StatusTone {
        switch self {
        case .userDetected, .privacyModeActivated: .positive
        case .userLeft: .attention
        case .additionalPersonDetected, .cameraDisconnected: .alert
        case .cameraPermissionChanged: .attention
        case .additionalPersonCleared, .privacyModeDeactivated, .monitoringStarted, .monitoringStopped: .neutral
        }
    }

    var title: String {
        switch self {
        case .userDetected: "User detected"
        case .userLeft: "User left"
        case .additionalPersonDetected: "Additional person"
        case .additionalPersonCleared: "Additional person gone"
        case .privacyModeActivated: "Screen hidden"
        case .privacyModeDeactivated: "Screen shown"
        case .monitoringStarted: "Monitoring started"
        case .monitoringStopped: "Monitoring stopped"
        case .cameraDisconnected: "Camera disconnected"
        case .cameraPermissionChanged: "Camera access changed"
        }
    }
}
