import Foundation

/// Decides which rules fire for a confirmed condition change. Pure: time is passed in.
struct PrivacyRuleEngine: Sendable {
    /// A rule's notification isn't repeated within this many seconds, so a flapping
    /// reading can't produce a stream of them. Its other actions always run: leaving
    /// twice in a row must cover the screen twice.
    var cooldown: TimeInterval = 30

    struct Firing: Sendable {
        let rule: PrivacyRule
        /// False while the rule's notification is cooling down.
        let notifies: Bool
        var id: UUID { rule.id }
    }

    private var lastFired: [UUID: Date] = [:]

    static func matches(_ trigger: RuleTrigger, from old: DetectedCondition, to new: DetectedCondition) -> Bool {
        switch trigger {
        case .userLeft:
            return new == .away && old != .away
        case .userReturned:
            return old == .away && new.confirmedFaceCount >= 1
        case .peopleInView(let minimum):
            return new.confirmedFaceCount >= minimum && old.confirmedFaceCount < minimum
        }
    }

    /// Rules that fire for this change, in their configured order. Records notifications for the cooldown.
    mutating func evaluate(
        _ rules: [PrivacyRule],
        from old: DetectedCondition,
        to new: DetectedCondition,
        at now: Date
    ) -> [Firing] {
        var fired: [Firing] = []
        for rule in rules where rule.isEnabled && !rule.actions.isEmpty {
            guard Self.matches(rule.trigger, from: old, to: new) else { continue }
            var notifies = rule.actions.notify
            if notifies {
                if let last = lastFired[rule.id], now.timeIntervalSince(last) < cooldown {
                    notifies = false
                } else {
                    lastFired[rule.id] = now
                }
            }
            fired.append(Firing(rule: rule, notifies: notifies))
        }
        return fired
    }
}
