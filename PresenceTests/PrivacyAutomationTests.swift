import Foundation
import Testing
import UserNotifications

private func makeDefaults() -> UserDefaults {
    UserDefaults(suiteName: "PresenceTests.\(UUID().uuidString)")!
}

// MARK: - Fakes

@MainActor
final class FakeOverlayPresenter: PrivacyOverlayPresenting {
    var onDismissRequest: (@MainActor () -> Void)?
    private(set) var shown: [PrivacyOverlayPresentation] = []
    private(set) var hideCount = 0
    var isShowing = false

    func show(_ presentation: PrivacyOverlayPresentation) {
        shown.append(presentation)
        isShowing = true
    }

    func hide() {
        hideCount += 1
        isShowing = false
    }

    /// Simulates the user pressing Show My Screen / Esc / Turn Off.
    func userDismisses() { onDismissRequest?() }
}

actor DeliveredNotifications {
    private(set) var items: [(title: String, body: String)] = []
    func append(_ title: String, _ body: String) { items.append((title, body)) }
    var titles: [String] { items.map(\.title) }
}

/// A sleep that only finishes when the test says so.
@MainActor
final class ManualSleeper {
    private var waiters: [CheckedContinuation<Void, Never>] = []
    private(set) var requested: [TimeInterval] = []

    func sleep(_ seconds: TimeInterval) async {
        requested.append(seconds)
        await withCheckedContinuation { waiters.append($0) }
    }

    func finishAll() {
        let pending = waiters
        waiters.removeAll()
        pending.forEach { $0.resume() }
    }
}

// MARK: - Rule engine

struct PrivacyRuleEngineTests {
    private let t0 = Date(timeIntervalSince1970: 1_000_000)

    private func rule(_ trigger: RuleTrigger, enabled: Bool = true) -> PrivacyRule {
        PrivacyRule(name: "r", isEnabled: enabled, trigger: trigger, actions: RuleActions(notify: true))
    }

    @Test func userLeftMatchesOnlyTheTransitionIntoAway() {
        #expect(PrivacyRuleEngine.matches(.userLeft, from: .present, to: .away))
        #expect(PrivacyRuleEngine.matches(.userLeft, from: .searching, to: .away))
        #expect(!PrivacyRuleEngine.matches(.userLeft, from: .away, to: .away))
        #expect(!PrivacyRuleEngine.matches(.userLeft, from: .away, to: .present))
    }

    @Test func userReturnedRequiresHavingBeenAway() {
        #expect(PrivacyRuleEngine.matches(.userReturned, from: .away, to: .present))
        #expect(PrivacyRuleEngine.matches(.userReturned, from: .away, to: .additionalPeople(count: 2)))
        #expect(!PrivacyRuleEngine.matches(.userReturned, from: .searching, to: .present))
        #expect(!PrivacyRuleEngine.matches(.userReturned, from: .away, to: .searching))
    }

    @Test func peopleThresholdFiresWhenCrossedUpward() {
        let two = RuleTrigger.peopleInView(minimum: 2)
        let three = RuleTrigger.peopleInView(minimum: 3)
        #expect(PrivacyRuleEngine.matches(two, from: .present, to: .additionalPeople(count: 2)))
        #expect(!PrivacyRuleEngine.matches(three, from: .present, to: .additionalPeople(count: 2)))
        #expect(PrivacyRuleEngine.matches(three, from: .additionalPeople(count: 2), to: .additionalPeople(count: 3)))
        // Already above the threshold: no repeat.
        #expect(!PrivacyRuleEngine.matches(two, from: .additionalPeople(count: 2), to: .additionalPeople(count: 3)))
        // Going down never fires.
        #expect(!PrivacyRuleEngine.matches(two, from: .additionalPeople(count: 3), to: .present))
    }

    @Test func disabledRulesAndRulesWithoutActionsNeverFire() {
        var engine = PrivacyRuleEngine()
        var empty = rule(.userLeft)
        empty.actions = RuleActions()
        let fired = engine.evaluate([rule(.userLeft, enabled: false), empty], from: .present, to: .away, at: t0)
        #expect(fired.isEmpty)
    }

    @Test func cooldownSilencesRepeatNotificationsButActionsStillRun() {
        var engine = PrivacyRuleEngine()
        var leave = rule(.userLeft)
        leave.actions = RuleActions(notify: true, activatePrivacyMode: true)
        #expect(engine.evaluate([leave], from: .present, to: .away, at: t0).map(\.notifies) == [true])
        #expect(engine.evaluate([leave], from: .present, to: .away, at: t0.addingTimeInterval(10)).map(\.notifies) == [false],
                "Leaving again soon after still fires, only without a second notification")
        #expect(engine.evaluate([leave], from: .present, to: .away, at: t0.addingTimeInterval(31)).map(\.notifies) == [true])
    }

    @Test func cooldownIsPerRule() {
        var engine = PrivacyRuleEngine()
        let a = rule(.userLeft)
        let b = rule(.userLeft)
        #expect(engine.evaluate([a], from: .present, to: .away, at: t0).count == 1)
        let second = engine.evaluate([a, b], from: .present, to: .away, at: t0.addingTimeInterval(1))
        #expect(second.filter(\.notifies).map(\.id) == [b.id])
    }
}

// MARK: - Rules model and store

@MainActor
struct RuleStoreTests {
    @Test func defaultsMatchTheProductSpecification() {
        let rules = PrivacyRule.defaults
        #expect(rules.map(\.trigger) == [.userLeft, .peopleInView(minimum: 2), .peopleInView(minimum: 3), .userReturned])
        #expect(rules[0].actions.activatePrivacyMode, "Leaving covers the screen")
        #expect(rules[1].actions.activatePrivacyMode)
        #expect(rules[3].actions.deactivatePrivacyMode)
    }

    @Test func nothingConsequentialIsOnByDefault() {
        #expect(PrivacyRule.defaults.allSatisfy { !$0.actions.startScreenSaver })
        #expect(PresenceSettings().coverScreenWhenAway, "Covering an unattended screen interrupts nobody")
        #expect(PresenceSettings().lockCoverWhenAway)
    }

    @Test func rulesPersistAcrossInstances() {
        let defaults = makeDefaults()
        let store = RuleStore(defaults: defaults)
        store.rules[0].actions.startScreenSaver = true
        store.rules[0].actions.screenSaverDelay = 60
        let added = store.addRule()
        let reloaded = RuleStore(defaults: defaults)
        #expect(reloaded.rules.count == 5)
        #expect(reloaded.rules[0].actions.startScreenSaver)
        #expect(reloaded.rules[0].actions.screenSaverDelay == 60)
        #expect(reloaded.rules.last?.id == added.id)
    }

    @Test func removeAndRestore() {
        let store = RuleStore(defaults: makeDefaults())
        store.remove(store.rules[0].id)
        #expect(store.rules.count == 3)
        store.restoreDefaults()
        #expect(store.rules.count == 4)
    }

    @Test func triggerKindEditingKeepsThreshold() {
        var rule = PrivacyRule.newRule()
        rule.triggerKind = .peopleInView
        rule.minimumPeople = 4
        #expect(rule.trigger == .peopleInView(minimum: 4))
        rule.minimumPeople = 99
        #expect(rule.trigger == .peopleInView(minimum: 6))
        rule.triggerKind = .userReturned
        #expect(rule.trigger == .userReturned)
    }
}

// MARK: - Privacy mode

@MainActor
struct PrivacyModeControllerTests {
    let settings = SettingsStore(defaults: makeDefaults())
    let log = EventLog()
    let presenter = FakeOverlayPresenter()

    let authenticator = FakeAuthenticator()

    private func makeController() -> PrivacyModeController {
        PrivacyModeController(settings: settings, eventLog: log, presenter: presenter, authenticator: authenticator)
    }

    @Test func activationShowsPresentationAndRecordsOnce() {
        let controller = makeController()
        controller.activate(source: .manual)
        controller.activate(source: .rule(name: "x"))
        #expect(controller.isActive)
        #expect(controller.source == .manual)
        #expect(presenter.shown.count == 1)
        #expect(log.events.filter { $0.kind == .privacyModeActivated }.count == 1)
    }

    @Test func presentationFollowsSettings() {
        settings.value.overlayStyle = .frosted
        let controller = makeController()
        controller.activate(source: .rule(name: "When someone else appears"))
        let shown = presenter.shown.last
        #expect(shown?.style == .frosted)
        #expect(shown?.title == "Screen hidden")
        #expect(shown?.reason.contains("When someone else appears") == true)
    }

    @Test func unlockedCoverDismissesAndRecords() {
        settings.value.lockCoverWhenAway = false
        let controller = makeController()
        controller.activate(source: .manual)
        presenter.userDismisses()
        #expect(!controller.isActive)
        #expect(!presenter.isShowing)
        #expect(log.last?.kind == .privacyModeDeactivated)
    }

    @Test func deactivatingWhenOffDoesNothing() {
        let controller = makeController()
        controller.deactivate()
        #expect(presenter.hideCount == 0)
        #expect(log.events.isEmpty)
    }

    @Test func settingsChangesReapplyWhileActive() {
        let controller = makeController()
        controller.activate(source: .manual)
        settings.value.overlayStyle = .solid
        controller.settingsChanged()
        #expect(presenter.shown.count == 2)
        #expect(presenter.shown.last?.style == .solid)
    }

    @Test func turningTheLockSettingOffDoesNotUnlockACover() {
        let controller = makeController()
        controller.activate(source: .manual)
        settings.value.lockCoverWhenAway = false
        controller.settingsChanged()
        #expect(controller.isLocked)
        #expect(presenter.shown.last?.isLocked == true)
    }
}

// MARK: - Automation

@MainActor
struct AutomationControllerTests {
    let settings = SettingsStore(defaults: makeDefaults())
    let rules = RuleStore(defaults: makeDefaults())
    let log = EventLog()
    let presenter = FakeOverlayPresenter()
    let delivered = DeliveredNotifications()
    let sleeper = ManualSleeper()
    let privacyMode: PrivacyModeController
    let authenticator = FakeAuthenticator()
    var screenSaverStarts: Int { screenSaverCounter.value }
    let screenSaverCounter = Counter()
    let automation: AutomationController

    @MainActor final class Counter { var value = 0 }

    init() {
        privacyMode = PrivacyModeController(settings: settings, eventLog: log, presenter: presenter, authenticator: authenticator)
        let delivered = delivered
        let notifier = NotificationManager(
            settings: settings,
            permission: NotificationPermissionManager(authorizer: .stub(.authorized)),
            deliver: { title, body in await delivered.append(title, body) })
        let counter = screenSaverCounter
        let sleeper = sleeper
        automation = AutomationController(
            rules: rules, privacyMode: privacyMode, notifier: notifier,
            startScreenSaver: { counter.value += 1 },
            sleep: { await sleeper.sleep($0) })
    }

    private func settle() async {
        for _ in 0..<200 { await Task.yield() }
    }

    @Test func leavingSendsANotification() async {
        automation.conditionChanged(from: .present, to: .away)
        await settle()
        #expect(await delivered.titles == ["You stepped away"])
    }

    @Test func notificationsRespectTheAppSetting() async {
        settings.value.notificationsEnabled = false
        automation.conditionChanged(from: .present, to: .away)
        await settle()
        #expect(await delivered.items.isEmpty)
    }

    @Test func additionalPersonHidesTheScreenAndReturnAsksToUnlock() async {
        automation.conditionChanged(from: .present, to: .additionalPeople(count: 2))
        #expect(privacyMode.isActive)
        #expect(privacyMode.isLocked, "Whoever else is there can't just dismiss it")
        #expect(privacyMode.source == .rule(name: "When someone else appears"))

        automation.conditionChanged(from: .additionalPeople(count: 2), to: .present)
        await settle()
        #expect(privacyMode.isActive, "Returning to one person isn't the 'come back' trigger")
        #expect(authenticator.requests == 0)

        authenticator.result = false
        automation.conditionChanged(from: .present, to: .away)
        automation.conditionChanged(from: .away, to: .present)
        await settle()
        #expect(authenticator.requests == 1, "Coming back brings up the prompt")
        #expect(privacyMode.isActive, "and the screen stays hidden until it succeeds")
    }

    @Test func threePeopleFiresBothThresholdRules() async {
        automation.conditionChanged(from: .present, to: .additionalPeople(count: 3))
        await settle()
        #expect(await delivered.titles.count == 2)
    }

    @Test func screenSaverStartsAfterDelayIfStillAway() async {
        rules.rules[0].actions.startScreenSaver = true
        rules.rules[0].actions.screenSaverDelay = 30
        automation.conditionChanged(from: .present, to: .away)
        await settle()
        #expect(sleeper.requested == [30])
        #expect(automation.screenSaverScheduledFor != nil)
        #expect(screenSaverStarts == 0)
        sleeper.finishAll()
        await settle()
        #expect(screenSaverStarts == 1)
        #expect(automation.screenSaverScheduledFor == nil)
    }

    @Test func returningCancelsThePendingScreenSaver() async {
        rules.rules[0].actions.startScreenSaver = true
        automation.conditionChanged(from: .present, to: .away)
        await settle()
        automation.conditionChanged(from: .away, to: .present)
        sleeper.finishAll()
        await settle()
        #expect(screenSaverStarts == 0)
        #expect(automation.screenSaverScheduledFor == nil)
    }

    @Test func stoppingMonitoringCancelsThePendingScreenSaver() async {
        rules.rules[0].actions.startScreenSaver = true
        automation.conditionChanged(from: .present, to: .away)
        await settle()
        automation.conditionChanged(from: .away, to: .searching)  // monitoring stopped
        sleeper.finishAll()
        await settle()
        #expect(screenSaverStarts == 0)
    }

    @Test func screenSaverNeverStartsUnlessConfigured() async {
        automation.conditionChanged(from: .present, to: .away)
        sleeper.finishAll()
        await settle()
        #expect(screenSaverStarts == 0)
        #expect(sleeper.requested.isEmpty)
    }

    @Test func notificationTextDoesNotOverclaim() {
        let rule = PrivacyRule.defaults[1]
        let message = AutomationController.notification(for: rule, condition: .additionalPeople(count: 2))
        #expect(message.title == "2 people in view")
        #expect(!message.body.lowercased().contains("looking"))
        #expect(!message.body.lowercased().contains("watching"))
    }
}

// MARK: - End to end with the coordinator

@MainActor
struct DetectionToPrivacyModeTests {
    @Test func confirmedSecondFaceActivatesPrivacyModeAndStopDoesNotLeaveItStuck() async {
        let detector = MockFaceDetector()
        let presenter = FakeOverlayPresenter()
        let model = AppModel(
            settings: SettingsStore(defaults: makeDefaults()),
            cameraPermission: CameraPermissionManager(statusProvider: { .authorized }),
            notifications: NotificationPermissionManager(authorizer: .stub(.denied)),
            rules: RuleStore(defaults: makeDefaults()),
            detector: detector,
            overlayPresenter: presenter,
            authenticator: FakeAuthenticator()
        )
        await model.monitor.start()
        detector.emit(faces: 1, from: 0, to: 3)
        detector.emit(faces: 2, from: 3, to: 6)
        for _ in 0..<2000 { await Task.yield() }
        #expect(model.presenceState == .additionalPerson(count: 2))
        #expect(model.privacyModeActive)
        #expect(presenter.isShowing)

        // Stopping the camera doesn't silently uncover the screen, and unlocking always ends it.
        await model.monitor.stop()
        #expect(model.privacyModeActive)
        #expect(await model.privacyMode.unlock())
        #expect(!model.privacyModeActive)
        #expect(!presenter.isShowing)
    }
}

// MARK: - Covering the screen while away

extension PrivacyModeControllerTests {
    @Test func leavingCoversAndLocksTheScreen() {
        let controller = makeController()
        controller.presenceChanged(userAway: true)
        #expect(controller.isActive)
        #expect(controller.source == .away)
        #expect(presenter.shown.last?.isLocked == true)
        #expect(presenter.shown.last?.title == "Locked while you were away")
        controller.activate(source: .rule(name: "When I leave"))
        #expect(presenter.shown.count == 1, "A rule firing too changes nothing")
    }

    @Test func returningDoesNotUncoverOnItsOwn() {
        settings.value.lockCoverWhenAway = false
        let controller = makeController()
        controller.presenceChanged(userAway: true)
        let shownCount = presenter.shown.count
        controller.presenceChanged(userAway: false)
        #expect(presenter.shown.count == shownCount)
        #expect(presenter.hideCount == 0)
        controller.deactivate()
        #expect(presenter.hideCount == 1)
    }

    @Test func coverWhenAwayCanBeTurnedOff() {
        settings.value.coverScreenWhenAway = false
        let controller = makeController()
        controller.presenceChanged(userAway: true)
        #expect(!controller.isActive)
        #expect(presenter.shown.isEmpty)
    }
}

@MainActor
struct LeaveFlowTests {
    @Test func leavingWithDefaultRulesCoversTheScreenAndReturningUncovers() async {
        let presenter = FakeOverlayPresenter()
        let authenticator = FakeAuthenticator()
        let model = AppModel(
            settings: SettingsStore(defaults: makeDefaults()),
            cameraPermission: CameraPermissionManager(statusProvider: { .authorized }),
            notifications: NotificationPermissionManager(authorizer: .stub(.denied)),
            rules: RuleStore(defaults: makeDefaults()),
            detector: MockFaceDetector(),
            overlayPresenter: presenter,
            authenticator: authenticator
        )
        model.monitor.conditionHandler?(.present, .away)
        for _ in 0..<200 { await Task.yield() }
        #expect(model.privacyMode.isActive)
        #expect(presenter.isShowing)
        #expect(presenter.shown.last?.isLocked == true)
        #expect(TerminationGuard.blocksQuit(), "Quitting would uncover the screen")

        // Someone comes back: macOS asks for authentication; until it succeeds, it stays covered.
        authenticator.result = false
        model.monitor.conditionHandler?(.away, .present)
        for _ in 0..<200 { await Task.yield() }
        #expect(authenticator.requests >= 1)
        #expect(model.privacyMode.isActive)
        #expect(presenter.hideCount == 0)

        authenticator.result = true
        #expect(await model.privacyMode.unlock())
        #expect(!model.privacyMode.isActive)
        #expect(presenter.hideCount == 1)
        #expect(!TerminationGuard.blocksQuit())
    }

    @Test func leavingAgainSoonAfterCoversTheScreenAgain() async {
        let presenter = FakeOverlayPresenter()
        let authenticator = FakeAuthenticator()
        let model = AppModel(
            settings: SettingsStore(defaults: makeDefaults()),
            cameraPermission: CameraPermissionManager(statusProvider: { .authorized }),
            notifications: NotificationPermissionManager(authorizer: .stub(.denied)),
            rules: RuleStore(defaults: makeDefaults()),
            detector: MockFaceDetector(),
            overlayPresenter: presenter,
            authenticator: authenticator
        )
        for round in 1...3 {
            model.monitor.conditionHandler?(.present, .away)
            for _ in 0..<200 { await Task.yield() }
            #expect(model.privacyMode.isLocked, "Leave number \(round) covers and locks")
            #expect(presenter.isShowing)
            model.monitor.conditionHandler?(.away, .present)
            for _ in 0..<200 { await Task.yield() }
            #expect(!model.privacyMode.isActive, "Unlocked on return \(round)")
        }
    }

    @Test func leavingCoversTheScreenEvenWithNoRules() async {
        let presenter = FakeOverlayPresenter()
        let defaults = makeDefaults()
        let rules = RuleStore(defaults: defaults)
        rules.rules = []
        let model = AppModel(
            settings: SettingsStore(defaults: defaults),
            cameraPermission: CameraPermissionManager(statusProvider: { .authorized }),
            notifications: NotificationPermissionManager(authorizer: .stub(.denied)),
            rules: rules,
            detector: MockFaceDetector(),
            overlayPresenter: presenter,
            authenticator: FakeAuthenticator()
        )
        model.monitor.conditionHandler?(.present, .away)
        #expect(model.privacyMode.isLocked)
        #expect(model.privacyMode.source == .away)
    }
}

@MainActor
final class FakeAuthenticator: UserAuthenticating {
    var isAvailable = true
    var result = true
    private(set) var requests = 0

    func authenticate(reason: String) async -> Bool {
        requests += 1
        return result
    }
}

// MARK: - Locked away cover

extension PrivacyModeControllerTests {
    private func lockedController() -> PrivacyModeController {
        let controller = makeController()
        controller.presenceChanged(userAway: true)
        return controller
    }

    @Test func hidingTheScreenByHandLocksItToo() {
        let controller = makeController()
        controller.activate(source: .manual)
        #expect(controller.isLocked, "Someone at your Mac mustn't be able to press a button or Esc")
        #expect(presenter.shown.last?.isLocked == true)
    }

    @Test func everyTurnOffPathNeedsAuthentication() async {
        authenticator.result = false
        let controller = lockedController()
        controller.deactivate()              // rules, Esc, Unlock button
        presenter.userDismisses()            // the cover's Unlock button
        controller.toggle()                  // menu bar, dashboard, ⇧⌘P
        for _ in 0..<100 { await Task.yield() }
        #expect(controller.isActive)
        #expect(controller.isLocked)
        #expect(presenter.hideCount == 0)
        #expect(log.events.filter { $0.kind == .privacyModeDeactivated }.isEmpty)
    }

    @Test func successfulAuthenticationUncovers() async {
        let controller = lockedController()
        #expect(await controller.unlock())
        #expect(!controller.isActive)
        #expect(!controller.isLocked)
        #expect(presenter.hideCount == 1)
        #expect(authenticator.requests == 1)
    }

    @Test func returningOffersThePrompt() async {
        authenticator.result = false
        let controller = lockedController()
        controller.presenceChanged(userAway: false)
        for _ in 0..<100 { await Task.yield() }
        #expect(authenticator.requests == 1)
        #expect(controller.isActive)
    }

    @Test func noLockWithoutAMacPassword() {
        authenticator.isAvailable = false
        let controller = lockedController()
        #expect(!controller.isLocked, "Never lock someone out with no way back in")
        #expect(controller.isActive)
    }

    @Test func lockCanBeTurnedOff() {
        settings.value.lockCoverWhenAway = false
        let controller = lockedController()
        #expect(!controller.isLocked)
        controller.deactivate()
        #expect(!controller.isActive)
    }
}
