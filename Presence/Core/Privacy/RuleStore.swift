import Foundation
import Observation

/// Owns the user's privacy rules and persists them as JSON in UserDefaults.
@MainActor
@Observable
final class RuleStore {
    static let storageKey = "presence.rules.v1"

    @ObservationIgnored private let defaults: UserDefaults

    var rules: [PrivacyRule] {
        didSet {
            guard rules != oldValue else { return }
            save()
        }
    }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        if let data = defaults.data(forKey: Self.storageKey),
           let decoded = try? JSONDecoder().decode([PrivacyRule].self, from: data) {
            rules = decoded
        } else {
            rules = PrivacyRule.defaults
        }
    }

    @discardableResult
    func addRule() -> PrivacyRule {
        let rule = PrivacyRule.newRule()
        rules.append(rule)
        return rule
    }

    func remove(_ id: PrivacyRule.ID) {
        rules.removeAll { $0.id == id }
    }

    func restoreDefaults() {
        rules = PrivacyRule.defaults.map { var rule = $0; rule.id = UUID(); return rule }
    }

    var usesNotifications: Bool {
        rules.contains { $0.isEnabled && $0.actions.notify }
    }

    private func save() {
        guard let data = try? JSONEncoder().encode(rules) else { return }
        defaults.set(data, forKey: Self.storageKey)
    }
}
