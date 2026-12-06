import Foundation

/// A test build's end date. `scripts/make-dmg.sh` writes it into the app's
/// Info.plist when it packages a beta; builds without it (development builds,
/// or a release built with BETA_DAYS=0) never expire.
///
/// After the end date Presence stops monitoring and shows a "beta has ended"
/// screen. It never locks anyone out: a screen cover that's already up can still
/// be removed with Touch ID or the password.
struct BetaPolicy: Sendable, Equatable {
    static let infoKey = "PresenceBetaExpiry"

    let expiresAt: Date?

    init(expiresAt: Date?) {
        self.expiresAt = expiresAt
    }

    init(bundle: Bundle = .main) {
        let raw = bundle.object(forInfoDictionaryKey: Self.infoKey) as? String
        self.init(expiresAt: raw.flatMap(Self.parse))
    }

    var isBeta: Bool { expiresAt != nil }

    func isExpired(at now: Date) -> Bool {
        guard let expiresAt else { return false }
        return now >= expiresAt
    }

    /// Whole days left, rounded up: 1 on the last day, 0 once it has ended.
    func daysRemaining(at now: Date) -> Int? {
        guard let expiresAt else { return nil }
        let seconds = expiresAt.timeIntervalSince(now)
        return seconds <= 0 ? 0 : Int((seconds / 86_400).rounded(.up))
    }

    /// "21 Dec 2026".
    var formattedEndDate: String? {
        expiresAt?.formatted(date: .abbreviated, time: .omitted)
    }

    static func parse(_ string: String) -> Date? {
        try? Date(string, strategy: .iso8601)
    }
}
