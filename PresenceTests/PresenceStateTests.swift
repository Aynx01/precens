import AVFoundation
import Testing
import UserNotifications

struct PresenceStatePresentationTests {
    @Test func additionalPersonIsAnAlertAndNamesTheCount() {
        let presentation = PresenceState.additionalPerson(count: 3).presentation
        #expect(presentation.tone == .alert)
        #expect(presentation.title.contains("3"))
        #expect(presentation.eyebrow == "Additional person detected")
    }

    @Test func additionalPersonDoesNotClaimShoulderSurfing() {
        let detail = PresenceState.additionalPerson(count: 2).presentation.detail
        #expect(detail.contains("does not mean anyone is reading your screen"))
    }

    @Test func everyCameraProblemReadsAsUnavailable() {
        let reasons: [CameraUnavailableReason] = [
            .permissionNotDetermined, .permissionDenied, .restricted,
            .noCamera, .selectedCameraDisconnected, .failed("x"),
        ]
        for reason in reasons {
            let presentation = PresenceState.cameraUnavailable(reason).presentation
            #expect(presentation.eyebrow == "Camera unavailable")
            #expect(presentation.tone == .alert)
        }
    }

    @Test func notMonitoringIsInactive() {
        #expect(PresenceState.notMonitoring.presentation.tone == .inactive)
    }
}

@MainActor
struct CameraPermissionTests {
    @Test(arguments: [
        (AVAuthorizationStatus.authorized, CameraPermission.authorized),
        (.denied, .denied),
        (.restricted, .restricted),
        (.notDetermined, .notDetermined),
    ])
    func mapsSystemStatus(status: AVAuthorizationStatus, expected: CameraPermission) {
        #expect(CameraPermission(status) == expected)
    }

    @Test func refreshPicksUpRevocation() {
        let status = StatusBox(.authorized)
        let manager = CameraPermissionManager(statusProvider: { status.value })
        #expect(manager.permission == .authorized)
        status.value = .denied
        manager.refresh()
        #expect(manager.permission == .denied)
    }

    @Test func deniedPermissionMakesTheAppReportCameraUnavailable() {
        let defaults = UserDefaults(suiteName: "PresenceTests.\(UUID().uuidString)")!
        let model = AppModel(
            settings: SettingsStore(defaults: defaults),
            cameraPermission: CameraPermissionManager(statusProvider: { .denied }),
            notifications: NotificationPermissionManager(authorizer: .stub(.notDetermined))
        )
        #expect(model.presenceState == .cameraUnavailable(.permissionDenied))
    }
}

@MainActor
private final class StatusBox {
    var value: AVAuthorizationStatus
    init(_ value: AVAuthorizationStatus) { self.value = value }
}

@MainActor
struct NotificationPermissionTests {
    @Test func reflectsSystemStatus() async {
        let manager = NotificationPermissionManager(authorizer: .stub(.denied))
        await manager.refresh()
        #expect(manager.permission == .denied)
    }

    @Test func provisionalCountsAsAllowed() {
        #expect(NotificationPermission(.provisional) == .authorized)
    }
}

extension NotificationAuthorizer {
    static func stub(_ status: UNAuthorizationStatus) -> NotificationAuthorizer {
        NotificationAuthorizer(currentStatus: { status }, requestAuthorization: {})
    }
}
