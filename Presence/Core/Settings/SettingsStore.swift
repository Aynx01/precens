import Foundation
import Observation

/// Owns the persisted `PresenceSettings`. Writes through to UserDefaults on every change.
@MainActor
@Observable
final class SettingsStore {
    static let storageKey = "presence.settings.v1"

    @ObservationIgnored private let defaults: UserDefaults
    /// Called after every change with the old and new values.
    @ObservationIgnored var onChange: (@MainActor (PresenceSettings, PresenceSettings) -> Void)?

    var value: PresenceSettings {
        didSet {
            guard value != oldValue else { return }
            save()
            onChange?(oldValue, value)
        }
    }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        if let data = defaults.data(forKey: Self.storageKey),
           let decoded = try? JSONDecoder().decode(PresenceSettings.self, from: data) {
            value = decoded
        } else {
            value = PresenceSettings()
        }
    }

    func resetToDefaults() {
        let onboarding = value.hasCompletedOnboarding
        value = PresenceSettings()
        value.hasCompletedOnboarding = onboarding
    }

    private func save() {
        guard let data = try? JSONEncoder().encode(value) else { return }
        defaults.set(data, forKey: Self.storageKey)
    }
}
