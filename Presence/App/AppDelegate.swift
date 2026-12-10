import AppKit
import UserNotifications

/// Lets the app model veto quitting while the away cover is locked.
@MainActor
enum TerminationGuard {
    static var blocksQuit: () -> Bool = { false }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    /// Set when macOS is shutting down, restarting or logging out: never block those.
    private static var systemIsEnding = false

    func applicationDidFinishLaunching(_ notification: Notification) {
        UNUserNotificationCenter.current().delegate = self
        NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.willPowerOffNotification, object: nil, queue: .main
        ) { _ in
            MainActor.assumeIsolated { AppDelegate.systemIsEnding = true }
        }
        #if DEBUG
        if DetectorSelfTest.isRequested {
            Task { await DetectorSelfTest.run() }
        } else if DebugSnapshots.isRequested {
            Task { await DebugSnapshots.run() }
        } else if FaceRecognitionSelfTest.isRequested {
            Task { await FaceRecognitionSelfTest.run() }
        }
        #endif
    }

    /// While the away cover is locked, quitting would uncover the screen, so it's
    /// refused (shutdown, restart and log out still go ahead).
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        if !Self.systemIsEnding && TerminationGuard.blocksQuit() { return .terminateCancel }
        return .terminateNow
    }

    /// Presence keeps running in the menu bar after its window closes.
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        false
    }
}

extension AppDelegate: UNUserNotificationCenterDelegate {
    /// Show rule notifications even while Presence is the frontmost app.
    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification
    ) async -> UNNotificationPresentationOptions {
        [.banner, .list]
    }
}
