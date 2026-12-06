import Foundation
import Testing

struct PresenceSettingsTests {
    @Test func defaultsAreConservative() {
        let settings = PresenceSettings()
        #expect(settings.presenceDetectionEnabled)
        #expect(settings.additionalPersonDetectionEnabled)
        #expect(settings.sensitivity == .balanced)
        #expect(settings.frequency == .balanced)
        #expect(settings.absenceTimeout == 1)
        #expect(settings.confirmationDuration == 2)
        #expect(settings.selectedCameraID == nil)
        #expect(!settings.hasCompletedOnboarding)
    }

    @Test func defaultsAreAmongTheOfferedOptions() {
        let settings = PresenceSettings()
        #expect(PresenceSettings.absenceTimeoutOptions.contains(settings.absenceTimeout))
        #expect(PresenceSettings.confirmationDurationOptions.contains(settings.confirmationDuration))
    }

    @Test func roundTripsThroughJSON() throws {
        var settings = PresenceSettings()
        settings.absenceTimeout = 120
        settings.sensitivity = .high
        settings.selectedCameraID = "camera-1"
        let data = try JSONEncoder().encode(settings)
        #expect(try JSONDecoder().decode(PresenceSettings.self, from: data) == settings)
    }

    @Test func missingKeysFallBackToDefaults() throws {
        let json = Data(#"{"absenceTimeout": 60}"#.utf8)
        let settings = try JSONDecoder().decode(PresenceSettings.self, from: json)
        #expect(settings.absenceTimeout == 60)
        #expect(settings.presenceDetectionEnabled)
        #expect(settings.frequency == .balanced)
    }

    @Test func invalidValuesFallBackPerField() throws {
        let json = Data(#"{"sensitivity": "extreme", "absenceTimeout": "soon", "showInMenuBar": false}"#.utf8)
        let settings = try JSONDecoder().decode(PresenceSettings.self, from: json)
        #expect(settings.sensitivity == .balanced)
        #expect(settings.absenceTimeout == 1)
        #expect(settings.showInMenuBar == false)
    }

    @Test func appNeverHidesBothDockAndMenuBarIcons() throws {
        var settings = PresenceSettings()
        #expect(settings.usesDockIcon)
        settings.showInDock = false
        #expect(!settings.usesDockIcon)
        settings.showInMenuBar = false
        #expect(settings.usesDockIcon, "With the menu bar icon hidden, the Dock icon must stay")
        let decoded = try JSONDecoder().decode(PresenceSettings.self, from: Data(#"{"showInDock": false, "showInMenuBar": false}"#.utf8))
        #expect(decoded.usesDockIcon)
    }

    @Test(arguments: [(10.0, "10 seconds"), (60.0, "1 minute"), (300.0, "5 minutes")])
    func durationsReadNaturally(seconds: TimeInterval, expected: String) {
        #expect(seconds.durationDescription == expected)
    }
}

@MainActor
struct SettingsStoreTests {
    private func makeDefaults() -> UserDefaults {
        let suite = "PresenceTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defaults.removePersistentDomain(forName: suite)
        return defaults
    }

    @Test func persistsChangesAcrossInstances() {
        let defaults = makeDefaults()
        let store = SettingsStore(defaults: defaults)
        store.value.absenceTimeout = 120
        store.value.appearance = .dark

        let reloaded = SettingsStore(defaults: defaults)
        #expect(reloaded.value.absenceTimeout == 120)
        #expect(reloaded.value.appearance == .dark)
    }

    @Test func corruptDataLoadsDefaults() {
        let defaults = makeDefaults()
        defaults.set(Data("not json".utf8), forKey: SettingsStore.storageKey)
        #expect(SettingsStore(defaults: defaults).value == PresenceSettings())
    }

    @Test func resetKeepsOnboardingCompletion() {
        let store = SettingsStore(defaults: makeDefaults())
        store.value.hasCompletedOnboarding = true
        store.value.absenceTimeout = 300
        store.resetToDefaults()
        #expect(store.value.absenceTimeout == 1)
        #expect(store.value.hasCompletedOnboarding)
    }
}

// MARK: - Beta end date

@MainActor
struct BetaPolicyTests {
    private let end = Date(timeIntervalSince1970: 2_000_000_000)

    private static func freshDefaults() -> UserDefaults {
        UserDefaults(suiteName: "PresenceBetaTests.\(UUID().uuidString)")!
    }

    @Test func buildsWithoutAnEndDateNeverExpire() {
        let policy = BetaPolicy(expiresAt: nil)
        #expect(!policy.isBeta)
        #expect(!policy.isExpired(at: .distantFuture))
    }

    @Test func expiresAtTheEndDate() {
        let policy = BetaPolicy(expiresAt: end)
        #expect(!policy.isExpired(at: end.addingTimeInterval(-1)))
        #expect(policy.isExpired(at: end))
        #expect(policy.daysRemaining(at: end.addingTimeInterval(-86_400 * 14.5)) == 15)
        #expect(policy.daysRemaining(at: end.addingTimeInterval(-60)) == 1)
        #expect(policy.daysRemaining(at: end.addingTimeInterval(60)) == 0)
    }

    @Test func readsTheDateTheBuildScriptWrites() {
        #expect(BetaPolicy.parse("2026-12-21T10:30:00Z") != nil)
        #expect(BetaPolicy.parse("soon") == nil)
    }

    @Test func anEndedBetaWontStartTheCamera() async {
        let model = AppModel(
            settings: SettingsStore(defaults: Self.freshDefaults()),
            cameraPermission: CameraPermissionManager(statusProvider: { .authorized }),
            notifications: NotificationPermissionManager(authorizer: .stub(.denied)),
            rules: RuleStore(defaults: Self.freshDefaults()),
            detector: MockFaceDetector(),
            overlayPresenter: FakeOverlayPresenter(),
            authenticator: FakeAuthenticator(),
            beta: BetaPolicy(expiresAt: end),
            now: { [end] in end.addingTimeInterval(1) }
        )
        #expect(model.betaExpired)
        await model.toggleMonitoring()
        #expect(!model.isMonitoring)
        #expect(!model.monitor.isCameraActive)
    }

    @Test func monitoringStopsWhenTheBetaEndsWhileRunning() async {
        var clock = end.addingTimeInterval(-10)
        let model = AppModel(
            settings: SettingsStore(defaults: Self.freshDefaults()),
            cameraPermission: CameraPermissionManager(statusProvider: { .authorized }),
            notifications: NotificationPermissionManager(authorizer: .stub(.denied)),
            rules: RuleStore(defaults: Self.freshDefaults()),
            detector: MockFaceDetector(),
            overlayPresenter: FakeOverlayPresenter(),
            authenticator: FakeAuthenticator(),
            beta: BetaPolicy(expiresAt: end),
            now: { clock }
        )
        await model.toggleMonitoring()
        #expect(model.isMonitoring)
        clock = end.addingTimeInterval(1)
        model.checkBeta()
        for _ in 0..<200 { await Task.yield() }
        #expect(model.betaExpired)
        #expect(!model.isMonitoring)
    }
}
