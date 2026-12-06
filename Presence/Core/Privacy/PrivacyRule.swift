import Foundation

/// What makes a rule fire. Each trigger fires once per change, never continuously.
enum RuleTrigger: Codable, Equatable, Hashable, Sendable {
    /// The user has been out of view for the absence timeout.
    case userLeft
    /// The user is back after being away.
    case userReturned
    /// At least `minimum` faces are in view (2 = one additional person).
    case peopleInView(minimum: Int)

    enum Kind: String, CaseIterable, Identifiable, Sendable {
        case userLeft, userReturned, peopleInView
        var id: String { rawValue }
        var title: String {
            switch self {
            case .userLeft: "I leave my Mac"
            case .userReturned: "I come back"
            case .peopleInView: "More people are in view"
            }
        }
    }

    var kind: Kind {
        switch self {
        case .userLeft: .userLeft
        case .userReturned: .userReturned
        case .peopleInView: .peopleInView
        }
    }

    var summary: String {
        switch self {
        case .userLeft: "When you leave your Mac"
        case .userReturned: "When you come back"
        case .peopleInView(let minimum) where minimum <= 2: "When an additional person is in view"
        case .peopleInView(let minimum): "When \(minimum) or more people are in view"
        }
    }
}

/// What a rule does. Every consequential action is off unless the user turns it on.
struct RuleActions: Codable, Equatable, Hashable, Sendable {
    var notify = false
    var activatePrivacyMode = false
    var deactivatePrivacyMode = false
    var startScreenSaver = false
    /// Seconds to wait before starting the screen saver. Cancelled if the user returns.
    var screenSaverDelay: TimeInterval = 30

    static let screenSaverDelayOptions: [TimeInterval] = [0, 10, 30, 60, 120, 300]

    var isEmpty: Bool {
        !notify && !activatePrivacyMode && !deactivatePrivacyMode && !startScreenSaver
    }
}

struct PrivacyRule: Codable, Identifiable, Equatable, Hashable, Sendable {
    var id = UUID()
    var name: String
    var isEnabled = true
    var trigger: RuleTrigger
    var actions: RuleActions

    /// The four starting rules. Leaving or someone else appearing hides the screen;
    /// coming back brings up the unlock prompt. The screen saver action is off.
    static let defaults: [PrivacyRule] = [
        PrivacyRule(
            name: "When I leave",
            trigger: .userLeft,
            actions: RuleActions(notify: true, activatePrivacyMode: true)),
        PrivacyRule(
            name: "When someone else appears",
            trigger: .peopleInView(minimum: 2),
            actions: RuleActions(notify: true, activatePrivacyMode: true)),
        PrivacyRule(
            name: "When several people are in view",
            trigger: .peopleInView(minimum: 3),
            actions: RuleActions(notify: true)),
        PrivacyRule(
            name: "When I come back",
            trigger: .userReturned,
            actions: RuleActions(notify: true, deactivatePrivacyMode: true)),
    ]

    static func newRule() -> PrivacyRule {
        PrivacyRule(name: "New rule", trigger: .userLeft, actions: RuleActions(notify: true))
    }
}

extension PrivacyRule {
    /// Editable view of the trigger kind, keeping the people threshold when possible.
    var triggerKind: RuleTrigger.Kind {
        get { trigger.kind }
        set {
            switch newValue {
            case .userLeft: trigger = .userLeft
            case .userReturned: trigger = .userReturned
            case .peopleInView: trigger = .peopleInView(minimum: minimumPeople)
            }
        }
    }

    var minimumPeople: Int {
        get {
            if case .peopleInView(let minimum) = trigger { return minimum }
            return 2
        }
        set {
            if case .peopleInView = trigger { trigger = .peopleInView(minimum: min(max(newValue, 2), 6)) }
        }
    }
}

extension DetectedCondition {
    /// The face count a confirmed condition stands for.
    var confirmedFaceCount: Int {
        switch self {
        case .present: 1
        case .additionalPeople(let count): count
        case .searching, .away: 0
        }
    }
}
