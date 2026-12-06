import Foundation
import Testing

@MainActor
struct EventHistoryTests {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    @Test func eventsSurviveRelaunch() throws {
        let store = try SwiftDataEventStore.inMemory()
        let log = EventLog(store: store)
        log.record(.monitoringStarted, at: now)
        log.record(.additionalPersonDetected, faceCount: 3, at: now.addingTimeInterval(5))

        let reopened = EventLog(store: store)
        #expect(reopened.events.map(\.kind) == [.additionalPersonDetected, .monitoringStarted])
        #expect(reopened.events.first?.faceCount == 3)
        #expect(reopened.events.map(\.id) == log.events.map(\.id))
    }

    @Test func clearDeletesStoredEvents() throws {
        let store = try SwiftDataEventStore.inMemory()
        let log = EventLog(store: store)
        log.record(.userLeft, at: now)
        log.clear()
        #expect(log.events.isEmpty)
        #expect(store.count() == 0)
        #expect(EventLog(store: store).events.isEmpty)
    }

    @Test func retentionDeletesOnlyOldEvents() throws {
        let store = try SwiftDataEventStore.inMemory()
        let log = EventLog(store: store)
        log.record(.userLeft, at: now.addingTimeInterval(-40 * 86_400))
        log.record(.userDetected, at: now.addingTimeInterval(-10 * 86_400))
        log.applyRetention(.month, now: now)
        #expect(log.events.map(\.kind) == [.userDetected])
        #expect(store.count() == 1)
    }

    @Test func foreverRetentionKeepsEverything() throws {
        let store = try SwiftDataEventStore.inMemory()
        let log = EventLog(store: store)
        log.record(.userLeft, at: now.addingTimeInterval(-400 * 86_400))
        log.applyRetention(.forever, now: now)
        #expect(store.count() == 1)
    }

    @Test func storedRecordsHoldNoImageData() {
        // Guard against someone adding image or embedding fields to the model later.
        let record = PresenceEventRecord(PresenceEvent(kind: .userDetected))
        let fields = Set(Mirror(reflecting: record).children.compactMap(\.label).map { $0.replacingOccurrences(of: "_", with: "") })
        #expect(fields.isSubset(of: ["id", "date", "kindRaw", "faceCount", "$backingData", "backingData", "$observationRegistrar", "observationRegistrar"]))
    }

    @Test func inMemoryLogWorksWithoutAStore() {
        let log = EventLog()
        log.record(.userLeft)
        #expect(!log.isPersistent)
        #expect(log.events.count == 1)
    }

    @Test func memoryCapacityIsBounded() {
        let log = EventLog()
        for _ in 0..<(EventLog.capacity + 10) { log.record(.userDetected) }
        #expect(log.events.count == EventLog.capacity)
    }

    @Test func retentionDefaultsToThirtyDays() throws {
        #expect(PresenceSettings().historyRetention == .month)
        let decoded = try JSONDecoder().decode(PresenceSettings.self, from: Data(#"{"historyRetention":"week"}"#.utf8))
        #expect(decoded.historyRetention.days == 7)
    }
}

struct ActivityPresentationTests {
    @Test func groupsByDayNewestFirst() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        let day1 = Date(timeIntervalSince1970: 1_800_000_000)
        let events = [
            PresenceEvent(kind: .userLeft, date: day1),
            PresenceEvent(kind: .userDetected, date: day1.addingTimeInterval(3600)),
            PresenceEvent(kind: .monitoringStarted, date: day1.addingTimeInterval(86_400)),
        ]
        let days = ActivityDay.group(events, calendar: calendar)
        #expect(days.count == 2)
        #expect(days[0].events.map(\.kind) == [.monitoringStarted])
        #expect(days[1].events.map(\.kind) == [.userDetected, .userLeft])
    }

    @Test func filtersCoverEveryEventKind() {
        let all: [PresenceEvent.Kind] = [
            .userDetected, .userLeft, .additionalPersonDetected, .additionalPersonCleared,
            .privacyModeActivated, .privacyModeDeactivated, .monitoringStarted, .monitoringStopped,
            .cameraDisconnected, .cameraPermissionChanged,
        ]
        for kind in all {
            let matching = ActivityFilter.allCases.filter { $0 != .all && $0.includes(kind) }
            #expect(matching.count == 1, "\(kind) should belong to exactly one filter")
        }
    }
}

struct OnboardingFlowTests {
    @Test func stepsRunInOrder() {
        #expect(OnboardingStep.allCases.map(\.rawValue) == Array(0..<6))
        #expect(OnboardingStep.welcome.previous == nil)
        #expect(OnboardingStep.finish.next == nil)
        #expect(OnboardingStep.permission.next == .cameraTest)
    }

    @Test func permissionIsExplainedBeforeItIsRequested() {
        #expect(OnboardingStep.howItWorks.rawValue < OnboardingStep.permission.rawValue)
        #expect(OnboardingStep.permission.rawValue < OnboardingStep.cameraTest.rawValue)
    }
}

@MainActor
struct PermissionEventTests {
    @Test func permissionChangeWhileIdleIsRecorded() {
        let status = PermissionBox(.authorized)
        let model = AppModel(
            settings: SettingsStore(defaults: UserDefaults(suiteName: "PresenceTests.\(UUID().uuidString)")!),
            cameraPermission: CameraPermissionManager(statusProvider: { status.status }),
            notifications: NotificationPermissionManager(authorizer: .stub(.denied)),
            rules: RuleStore(defaults: UserDefaults(suiteName: "PresenceTests.\(UUID().uuidString)")!),
            detector: MockFaceDetector(),
            overlayPresenter: FakeOverlayPresenter()
        )
        status.status = .denied
        model.refreshSystemState()
        #expect(model.eventLog.last?.kind == .cameraPermissionChanged)
        #expect(model.presenceState == .cameraUnavailable(.permissionDenied))
    }
}
