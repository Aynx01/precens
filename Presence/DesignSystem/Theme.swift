import AppKit
import SwiftUI

/// Presence's design tokens. Every colour adapts to light and dark appearance.
enum Theme {
    enum Palette {
        /// Window content background: deep charcoal in dark mode, warm off-white in light mode.
        static let canvas = Color(light: 0xF5F5F4, dark: 0x131416)
        /// Panels sitting on the canvas.
        static let surface = Color(light: 0xFFFFFF, dark: 0x1B1C1F)
        /// Hovered or pressed surfaces.
        static let surfaceHover = Color(light: 0xF0F0EE, dark: 0x232428)
        /// Hairline borders.
        static let border = Color(light: 0x000000, lightAlpha: 0.08, dark: 0xFFFFFF, darkAlpha: 0.07)
        static let borderStrong = Color(light: 0x000000, lightAlpha: 0.14, dark: 0xFFFFFF, darkAlpha: 0.13)

        /// Restrained green used for "everything is fine" and primary actions.
        static let accent = Color(light: 0x1F9D5C, dark: 0x3CCB7F)
        static let attention = Color(light: 0xB7791F, dark: 0xE3A44B)
        static let alert = Color(light: 0xC2413A, dark: 0xF0695E)
        static let inactive = Color(light: 0x8D8D92, dark: 0x6B6B70)
        /// Quiet slate for neutral icon chips.
        static let slate = Color(light: 0x5B6B7A, dark: 0x8FA3B5)

        /// Brighter end of the accent gradient on prominent buttons.
        static let accentBright = Color(light: 0x2BB56C, dark: 0x62DE9B)
        /// Text and icons drawn on the accent colour.
        static let onAccent = Color(light: 0xFFFFFF, dark: 0x06140C)

        /// Hero card base, tinted with the current state's colour on top.
        static let heroEnd = Color(light: 0xFFFFFF, dark: 0x16181B)
        /// The faint second surface used inside the sidebar.
        static let sidebarCard = Color(light: 0x000000, lightAlpha: 0.035, dark: 0xFFFFFF, darkAlpha: 0.04)
    }

    enum Spacing {
        static let xxs: CGFloat = 2
        static let xs: CGFloat = 4
        static let s: CGFloat = 8
        static let m: CGFloat = 12
        static let l: CGFloat = 16
        static let xl: CGFloat = 24
        static let xxl: CGFloat = 32
    }

    enum Radius {
        static let small: CGFloat = 6
        static let medium: CGFloat = 10
        static let card: CGFloat = 16
        static let hero: CGFloat = 22
    }

    enum Typography {
        static let display = Font.system(size: 26, weight: .semibold)
        static let hero = Font.system(size: 34, weight: .bold)
        static let title = Font.system(size: 15, weight: .semibold)
        static let tileValue = Font.system(size: 17, weight: .semibold).monospacedDigit()
        static let body = Font.system(size: 13)
        static let caption = Font.system(size: 11.5)
        static let eyebrow = Font.system(size: 10.5, weight: .semibold)
    }

    enum Motion {
        static let quick = Animation.easeOut(duration: 0.15)
        static let standard = Animation.spring(response: 0.35, dampingFraction: 0.85)
    }
}

/// Semantic status colour, shared by indicators, tiles and the menu bar.
enum StatusTone: Sendable, Equatable {
    case positive, attention, alert, neutral, inactive

    var color: Color {
        switch self {
        case .positive: Theme.Palette.accent
        case .attention: Theme.Palette.attention
        case .alert: Theme.Palette.alert
        case .neutral: .secondary
        case .inactive: Theme.Palette.inactive
        }
    }

    /// Colour for decorative emphasis (icon chips, glows, highlighted words). Quiet
    /// states borrow the brand green or slate instead of grey.
    var emphasis: Color {
        switch self {
        case .positive, .inactive: Theme.Palette.accent
        case .attention: Theme.Palette.attention
        case .alert: Theme.Palette.alert
        case .neutral: Theme.Palette.slate
        }
    }
}

extension Color {
    /// A colour that resolves differently in light and dark appearance.
    init(light: UInt32, lightAlpha: CGFloat = 1, dark: UInt32, darkAlpha: CGFloat = 1) {
        self.init(nsColor: NSColor(name: nil) { appearance in
            let isDark = appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
            return isDark ? NSColor(hex: dark, alpha: darkAlpha) : NSColor(hex: light, alpha: lightAlpha)
        })
    }
}

extension NSColor {
    convenience init(hex: UInt32, alpha: CGFloat = 1) {
        self.init(
            srgbRed: CGFloat((hex >> 16) & 0xFF) / 255,
            green: CGFloat((hex >> 8) & 0xFF) / 255,
            blue: CGFloat(hex & 0xFF) / 255,
            alpha: alpha
        )
    }
}
