import Foundation

enum WindowID {
    static let main = "main"
}

/// Static product information shown in About and Settings.
enum AppInfo {
    static let name = "Presence"
    static let tagline = "Your space. Your privacy."

    static var version: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "—"
    }

    static var build: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "—"
    }

    static var copyright: String {
        Bundle.main.object(forInfoDictionaryKey: "NSHumanReadableCopyright") as? String ?? ""
    }

    // PLACEHOLDERS: replace with the real pages before release.
    static let privacyPolicyURL = URL(string: "https://example.com/presence/privacy")!
    static let termsURL = URL(string: "https://example.com/presence/terms")!
    static let websiteURL = URL(string: "https://example.com/presence")!
}
