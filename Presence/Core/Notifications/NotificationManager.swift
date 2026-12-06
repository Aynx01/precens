import Foundation
import UserNotifications

/// Posts local notifications for rule events, respecting the app setting and the
/// system permission. Nothing is sent anywhere: these are local banners.
@MainActor
final class NotificationManager {
    typealias Deliver = @Sendable (_ title: String, _ body: String) async -> Void

    private let settings: SettingsStore
    private let permission: NotificationPermissionManager
    private let deliver: Deliver

    init(settings: SettingsStore, permission: NotificationPermissionManager, deliver: @escaping Deliver = NotificationManager.liveDeliver) {
        self.settings = settings
        self.permission = permission
        self.deliver = deliver
    }

    /// Posts a notification if allowed. Asks for permission the first time one is needed.
    func post(title: String, body: String) async {
        guard settings.value.notificationsEnabled else { return }
        await permission.refresh()
        if permission.permission == .notDetermined {
            await permission.requestAuthorization()
        }
        guard permission.permission == .authorized else { return }
        await deliver(title, body)
    }

    static let liveDeliver: Deliver = { title, body in
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.threadIdentifier = "presence.events"
        let request = UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil)
        try? await UNUserNotificationCenter.current().add(request)
    }
}
