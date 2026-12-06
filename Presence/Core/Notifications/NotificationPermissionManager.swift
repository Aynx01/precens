import AppKit
import Observation
import UserNotifications

enum NotificationPermission: Sendable, Equatable {
    case notDetermined, authorized, denied

    init(_ status: UNAuthorizationStatus) {
        switch status {
        case .authorized, .provisional: self = .authorized
        case .denied: self = .denied
        case .notDetermined: self = .notDetermined
        @unknown default: self = .denied
        }
    }
}

/// The system calls the manager needs. Abstracted so tests never touch
/// `UNUserNotificationCenter`, which requires a real app bundle.
struct NotificationAuthorizer: Sendable {
    var currentStatus: @Sendable () async -> UNAuthorizationStatus
    var requestAuthorization: @Sendable () async -> Void

    static let live = NotificationAuthorizer(
        currentStatus: {
            await UNUserNotificationCenter.current().notificationSettings().authorizationStatus
        },
        requestAuthorization: {
            _ = try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound])
        }
    )
}

/// Tracks whether macOS allows Presence to show notifications.
@MainActor
@Observable
final class NotificationPermissionManager {
    private(set) var permission: NotificationPermission = .notDetermined

    @ObservationIgnored private let authorizer: NotificationAuthorizer

    init(authorizer: NotificationAuthorizer = .live) {
        self.authorizer = authorizer
    }

    func refresh() async {
        let mapped = NotificationPermission(await authorizer.currentStatus())
        if mapped != permission { permission = mapped }
    }

    func requestAuthorization() async {
        await authorizer.requestAuthorization()
        await refresh()
    }

    func openSystemSettings() {
        let bundleID = Bundle.main.bundleIdentifier ?? ""
        guard let url = URL(string: "x-apple.systempreferences:com.apple.Notifications-Settings.extension?id=\(bundleID)") else { return }
        NSWorkspace.shared.open(url)
    }
}
