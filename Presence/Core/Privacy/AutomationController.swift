import AppKit
import Foundation
import Observation

/// Runs the user's privacy rules: listens for confirmed condition changes,
/// asks the rule engine which rules fire, and performs their actions.
@MainActor
@Observable
final class AutomationController {
    /// When a screen saver start is scheduled, the time it will start.
    private(set) var screenSaverScheduledFor: Date?

    @ObservationIgnored private let rules: RuleStore
    @ObservationIgnored private let privacyMode: PrivacyModeController
    @ObservationIgnored private let notifier: NotificationManager
    @ObservationIgnored private let startScreenSaver: @MainActor () -> Void
    @ObservationIgnored private let sleep: @MainActor (TimeInterval) async -> Void
    @ObservationIgnored private let now: @MainActor () -> Date
    @ObservationIgnored private var engine = PrivacyRuleEngine()
    @ObservationIgnored private var condition: DetectedCondition = .searching
    /// Bumped to cancel a pending screen saver start.
    @ObservationIgnored private var screenSaverGeneration = 0

    init(
        rules: RuleStore,
        privacyMode: PrivacyModeController,
        notifier: NotificationManager,
        startScreenSaver: @escaping @MainActor () -> Void = AutomationController.launchScreenSaver,
        sleep: @escaping @MainActor (TimeInterval) async -> Void = { try? await Task.sleep(for: .seconds($0)) },
        now: @escaping @MainActor () -> Date = { .now }
    ) {
        self.rules = rules
        self.privacyMode = privacyMode
        self.notifier = notifier
        self.startScreenSaver = startScreenSaver
        self.sleep = sleep
        self.now = now
    }

    func conditionChanged(from old: DetectedCondition, to new: DetectedCondition) {
        condition = new
        if new != .away { cancelScreenSaver() }
        for firing in engine.evaluate(rules.rules, from: old, to: new, at: now()) {
            perform(firing.rule, notifies: firing.notifies, condition: new)
        }
    }

    func cancelScreenSaver() {
        screenSaverGeneration += 1
        screenSaverScheduledFor = nil
    }

    private func perform(_ rule: PrivacyRule, notifies: Bool, condition: DetectedCondition) {
        let actions = rule.actions
        if actions.activatePrivacyMode {
            privacyMode.activate(source: .rule(name: rule.name))
        }
        if actions.deactivatePrivacyMode {
            privacyMode.deactivate()
        }
        if actions.startScreenSaver {
            scheduleScreenSaver(after: actions.screenSaverDelay)
        }
        if notifies {
            let message = Self.notification(for: rule, condition: condition)
            Task { await notifier.post(title: message.title, body: message.body) }
        }
    }

    /// Starts the screen saver after the delay, but only if the user is still away then.
    private func scheduleScreenSaver(after delay: TimeInterval) {
        screenSaverGeneration += 1
        let generation = screenSaverGeneration
        screenSaverScheduledFor = now().addingTimeInterval(delay)
        Task {
            if delay > 0 { await sleep(delay) }
            guard generation == screenSaverGeneration, condition == .away else { return }
            screenSaverScheduledFor = nil
            startScreenSaver()
        }
    }

    static func notification(for rule: PrivacyRule, condition: DetectedCondition) -> (title: String, body: String) {
        var extras: [String] = []
        if rule.actions.activatePrivacyMode { extras.append("Your screen is hidden.") }
        if rule.actions.deactivatePrivacyMode { extras.append("Unlock to show your screen.") }
        if rule.actions.startScreenSaver {
            let delay = rule.actions.screenSaverDelay
            extras.append(delay > 0 ? "The screen saver starts in \(delay.durationDescription) unless you return." : "Starting the screen saver.")
        }
        let suffix = extras.isEmpty ? "" : " " + extras.joined(separator: " ")
        switch rule.trigger {
        case .userLeft:
            return ("You stepped away", "Presence noticed you left your Mac." + suffix)
        case .userReturned:
            return ("Welcome back", "Presence noticed you're back." + suffix)
        case .peopleInView:
            let count = condition.confirmedFaceCount
            return ("\(count) people in view", "\(count) faces are visible to your Mac's camera." + suffix)
        }
    }

    /// Opens the system screen saver. It locks the Mac only if the user's Lock Screen
    /// settings require a password after the screen saver begins.
    static func launchScreenSaver() {
        let url = URL(fileURLWithPath: "/System/Library/CoreServices/ScreenSaverEngine.app")
        NSWorkspace.shared.openApplication(at: url, configuration: NSWorkspace.OpenConfiguration())
    }
}
