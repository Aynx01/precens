import Foundation

/// How strictly a face must look like a face before it counts.
enum DetectionSensitivity: String, Codable, CaseIterable, Identifiable, Sendable {
    case low, balanced, high

    var id: String { rawValue }

    var title: String {
        switch self {
        case .low: "Low"
        case .balanced: "Balanced"
        case .high: "High"
        }
    }

    var summary: String {
        switch self {
        case .low: "Only clear, nearby faces count. Fewest false alerts."
        case .balanced: "Recommended for most desks and lighting."
        case .high: "Also counts smaller or partly turned faces. More alerts."
        }
    }
}

/// How often a camera frame is analysed. Lower rates use less energy.
enum DetectionFrequency: String, Codable, CaseIterable, Identifiable, Sendable {
    case batterySaver, balanced, responsive

    var id: String { rawValue }

    /// Frames analysed per second.
    var analysesPerSecond: Double {
        switch self {
        case .batterySaver: 1
        case .balanced: 3
        case .responsive: 6
        }
    }

    var title: String {
        switch self {
        case .batterySaver: "Battery Saver"
        case .balanced: "Balanced"
        case .responsive: "Responsive"
        }
    }

    var summary: String {
        switch self {
        case .batterySaver: "1 frame per second"
        case .balanced: "3 frames per second"
        case .responsive: "6 frames per second"
        }
    }
}

enum OverlayStyle: String, Codable, CaseIterable, Identifiable, Sendable {
    /// Fully covers the screen.
    case solid
    /// Blurs the screen. Shapes and large text can remain faintly visible.
    case frosted

    var id: String { rawValue }

    var title: String {
        switch self {
        case .solid: "Solid"
        case .frosted: "Frosted"
        }
    }

    var summary: String {
        switch self {
        case .solid: "Covers your screens completely."
        case .frosted: "Blurs your screens. Large shapes and text may still be faintly visible."
        }
    }
}

/// How long activity history is kept.
enum HistoryRetention: String, Codable, CaseIterable, Identifiable, Sendable {
    case week, month, quarter, forever

    var id: String { rawValue }

    var days: Int? {
        switch self {
        case .week: 7
        case .month: 30
        case .quarter: 90
        case .forever: nil
        }
    }

    var title: String {
        switch self {
        case .week: "1 week"
        case .month: "30 days"
        case .quarter: "90 days"
        case .forever: "Until I clear it"
        }
    }
}

enum AppearancePreference: String, Codable, CaseIterable, Identifiable, Sendable {
    case system, light, dark

    var id: String { rawValue }

    var title: String {
        switch self {
        case .system: "System"
        case .light: "Light"
        case .dark: "Dark"
        }
    }
}

/// All user-configurable settings. Stored as JSON. Every field decodes leniently,
/// so adding, removing or renaming a setting never resets the others.
struct PresenceSettings: Codable, Equatable, Sendable {
    // Detection
    var presenceDetectionEnabled = true
    var additionalPersonDetectionEnabled = true
    var sensitivity: DetectionSensitivity = .balanced
    var frequency: DetectionFrequency = .balanced
    /// Seconds without a face before the user counts as away.
    var absenceTimeout: TimeInterval = 1
    /// Seconds a condition must persist before it is confirmed.
    var confirmationDuration: TimeInterval = 2
    /// `nil` means "use the built-in camera, or the first available one".
    var selectedCameraID: String?
    var reduceFrequencyOnBattery = true
    /// Once the owner's face is set up, only the owner counts as "at the Mac":
    /// anyone else on their own is treated as the owner being away.
    var recognizeOwner = true

    // Screen cover
    /// Hide the screen every time protection is on and nobody is at the Mac. On by
    /// default: there's no work to interrupt, and an uncovered screen is the risk.
    var coverScreenWhenAway = true
    /// Every cover needs Touch ID or the account password to remove, so whoever is
    /// at the Mac can't just dismiss it. (Stored under its original name.)
    var lockCoverWhenAway = true
    var overlayStyle: OverlayStyle = .frosted

    // Data
    var historyRetention: HistoryRetention = .month

    // General
    var notificationsEnabled = true
    var showInMenuBar = true
    /// Off makes Presence a menu bar–only app. Ignored while the menu bar icon is
    /// hidden, so the app always has at least one way back in.
    var showInDock = true
    var appearance: AppearancePreference = .system
    var hasCompletedOnboarding = false

    /// Whether the app shows a Dock icon. True whenever the menu bar icon is hidden.
    var usesDockIcon: Bool { showInDock || !showInMenuBar }

    static let absenceTimeoutOptions: [TimeInterval] = [1, 2, 3, 5, 10, 15, 30, 60, 120, 300]
    static let confirmationDurationOptions: [TimeInterval] = [1, 2, 3, 5]

    init() {}

    init(from decoder: Decoder) throws {
        self.init()
        let c = try decoder.container(keyedBy: CodingKeys.self)
        presenceDetectionEnabled = c.lenient(.presenceDetectionEnabled) ?? presenceDetectionEnabled
        additionalPersonDetectionEnabled = c.lenient(.additionalPersonDetectionEnabled) ?? additionalPersonDetectionEnabled
        sensitivity = c.lenient(.sensitivity) ?? sensitivity
        frequency = c.lenient(.frequency) ?? frequency
        absenceTimeout = c.lenient(.absenceTimeout) ?? absenceTimeout
        confirmationDuration = c.lenient(.confirmationDuration) ?? confirmationDuration
        selectedCameraID = c.lenient(.selectedCameraID) ?? selectedCameraID
        reduceFrequencyOnBattery = c.lenient(.reduceFrequencyOnBattery) ?? reduceFrequencyOnBattery
        recognizeOwner = c.lenient(.recognizeOwner) ?? recognizeOwner
        coverScreenWhenAway = c.lenient(.coverScreenWhenAway) ?? coverScreenWhenAway
        lockCoverWhenAway = c.lenient(.lockCoverWhenAway) ?? lockCoverWhenAway
        overlayStyle = c.lenient(.overlayStyle) ?? overlayStyle
        historyRetention = c.lenient(.historyRetention) ?? historyRetention
        notificationsEnabled = c.lenient(.notificationsEnabled) ?? notificationsEnabled
        showInMenuBar = c.lenient(.showInMenuBar) ?? showInMenuBar
        showInDock = c.lenient(.showInDock) ?? showInDock
        appearance = c.lenient(.appearance) ?? appearance
        hasCompletedOnboarding = c.lenient(.hasCompletedOnboarding) ?? hasCompletedOnboarding
    }
}

private extension KeyedDecodingContainer {
    /// Decodes a value if present and valid; returns nil instead of throwing.
    func lenient<T: Decodable>(_ key: Key) -> T? {
        (try? decodeIfPresent(T.self, forKey: key)) ?? nil
    }
}

extension TimeInterval {
    /// "10 seconds", "1 minute", "5 minutes".
    var durationDescription: String {
        let formatter = DateComponentsFormatter()
        formatter.unitsStyle = .full
        formatter.allowedUnits = self >= 60 && self.truncatingRemainder(dividingBy: 60) == 0 ? [.minute] : [.minute, .second]
        return formatter.string(from: self) ?? "\(Int(self)) s"
    }
}
