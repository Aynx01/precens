import Foundation
import Observation

/// What the screen cover should show.
struct PrivacyOverlayPresentation: Equatable, Sendable {
    var style: OverlayStyle
    /// Headline on the cover.
    var title: String
    /// Why the screen was hidden.
    var reason: String
    /// Only Touch ID or the account password removes the cover: no button, no Esc.
    var isLocked: Bool
}

/// Shows and hides the cover windows. The AppKit implementation lives in
/// Features/Privacy; tests use a fake.
@MainActor
protocol PrivacyOverlayPresenting: AnyObject {
    /// Called when the cover's Unlock (or, if unlocked, Show My Screen) is used.
    var onDismissRequest: (@MainActor () -> Void)? { get set }
    func show(_ presentation: PrivacyOverlayPresentation)
    func hide()
    /// The system authentication prompt is about to appear (true) or has closed (false).
    func setAuthenticating(_ authenticating: Bool)
}

extension PrivacyOverlayPresenting {
    func setAuthenticating(_ authenticating: Bool) {}
}

enum PrivacyModeSource: Equatable, Sendable {
    case manual
    case rule(name: String)
    /// "Cover the screen when you step away", not a rule.
    case away

    var description: String {
        switch self {
        case .manual: "Hidden by you"
        case .rule(let name): "Hidden by your “\(name)” rule"
        case .away: "Hidden when you stepped away"
        }
    }
}

/// The screen cover ("Hide Screen" in the interface; privacy mode in code and events).
/// While it's on, every screen is covered. With a Mac password set, only Touch ID or
/// that password removes it, so whoever is at the Mac can't simply dismiss it.
@MainActor
@Observable
final class PrivacyModeController {
    private(set) var isActive = false
    private(set) var activatedAt: Date?
    private(set) var source: PrivacyModeSource?
    /// Turning the cover off needs Touch ID or the account password, from any
    /// control and from rules alike.
    private(set) var isLocked = false
    private(set) var isAuthenticating = false

    @ObservationIgnored private let settings: SettingsStore
    @ObservationIgnored private let eventLog: EventLog
    @ObservationIgnored private let presenter: PrivacyOverlayPresenting
    @ObservationIgnored private let now: @MainActor () -> Date
    @ObservationIgnored private let authenticator: UserAuthenticating

    init(
        settings: SettingsStore,
        eventLog: EventLog,
        presenter: PrivacyOverlayPresenting,
        authenticator: UserAuthenticating = SystemAuthenticator(),
        now: @escaping @MainActor () -> Date = { .now }
    ) {
        self.settings = settings
        self.eventLog = eventLog
        self.presenter = presenter
        self.authenticator = authenticator
        self.now = now
        presenter.onDismissRequest = { [weak self] in self?.deactivate() }
    }

    func activate(source: PrivacyModeSource) {
        guard !isActive else { return }
        isActive = true
        activatedAt = now()
        self.source = source
        isLocked = shouldLock
        presenter.show(presentation)
        eventLog.record(.privacyModeActivated, at: activatedAt ?? now())
    }

    /// Removes the cover, from a control or a rule. While it's locked this asks for
    /// authentication instead, and removes it only if that succeeds.
    func deactivate() {
        guard isActive else { return }
        if isLocked {
            Task { await unlock() }
            return
        }
        finishDeactivation()
    }

    /// Shows the system Touch ID / password prompt and removes the lock if it succeeds.
    @discardableResult
    func unlock() async -> Bool {
        guard isActive, isLocked else { return true }
        guard !isAuthenticating else { return false }
        isAuthenticating = true
        presenter.setAuthenticating(true)
        let succeeded = await authenticator.authenticate(reason: "unlock your screen")
        presenter.setAuthenticating(false)
        isAuthenticating = false
        guard succeeded, isActive else { return false }
        isLocked = false
        finishDeactivation()
        return true
    }

    /// With no Mac password there's nothing to check, and a lock would shut the owner out.
    private var shouldLock: Bool {
        settings.value.lockCoverWhenAway && authenticator.isAvailable
    }

    private func finishDeactivation() {
        guard isActive else { return }
        isActive = false
        isLocked = false
        activatedAt = nil
        source = nil
        presenter.hide()
        eventLog.record(.privacyModeDeactivated, at: now())
    }

    func toggle() {
        isActive ? deactivate() : activate(source: .manual)
    }

    /// Detection's latest reading. Call before rules run on the same change.
    func presenceChanged(userAway: Bool) {
        if userAway {
            // Every time you leave, not only when a rule says so: rules can be edited
            // and their notifications cool down, the away cover can't depend on them.
            if settings.value.coverScreenWhenAway && !isActive {
                activate(source: .away)
            }
        } else if isLocked {
            // Someone is back. A face isn't proof it's you, so offer the prompt rather
            // than uncovering; rules that remove the cover end up here too.
            Task { await unlock() }
        }
    }

    /// Re-applies the cover's settings while it's on. Turning the lock setting off
    /// never unlocks a cover that's already locked.
    func settingsChanged() {
        guard isActive else { return }
        presenter.show(presentation)
    }

    var presentation: PrivacyOverlayPresentation {
        PrivacyOverlayPresentation(
            style: settings.value.overlayStyle,
            title: source == .away ? "Locked while you were away" : "Screen hidden",
            reason: source?.description ?? PrivacyModeSource.manual.description,
            isLocked: isLocked
        )
    }
}
