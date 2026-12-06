import SwiftUI

/// Decorative camera orb for the dashboard hero, drawn in code so it follows the
/// appearance and the current state's colour. Purely visual: hidden from VoiceOver.
struct HeroIllustration: View {
    let tone: StatusTone
    let isActive: Bool
    @Environment(\.colorScheme) private var colorScheme

    private var glow: Color { tone.emphasis }
    private var dark: Bool { colorScheme == .dark }

    var body: some View {
        ZStack {
            // Halo rings.
            Circle()
                .strokeBorder(glow.opacity(0.18), lineWidth: 1)
                .frame(width: 196, height: 196)
            Circle()
                .strokeBorder(glow.opacity(isActive ? 0.30 : 0.14), lineWidth: 1)
                .frame(width: 150, height: 150)
            Circle()
                .fill(RadialGradient(colors: [glow.opacity(isActive ? 0.35 : 0.18), .clear],
                                     center: .center, startRadius: 10, endRadius: 110))
                .frame(width: 220, height: 220)

            // Motion marks on the left.
            ForEach(0..<3, id: \.self) { index in
                Capsule()
                    .fill(Color.primary.opacity(0.22))
                    .frame(width: 18 - CGFloat(index) * 3, height: 2.5)
                    .rotationEffect(.degrees(Double(index - 1) * 28))
                    .offset(x: -112, y: CGFloat(index - 1) * 22 - 30)
            }

            stand.offset(y: 62)
            orb.offset(y: -6)

            // Shield badge and sparkle.
            Image(systemName: shieldSymbol)
                .font(.system(size: 34, weight: .light))
                .foregroundStyle(isActive ? glow : Color.primary.opacity(0.55))
                .shadow(color: glow.opacity(isActive ? 0.5 : 0), radius: 8)
                .rotationEffect(.degrees(-8))
                .offset(x: 88, y: -72)
            Image(systemName: "sparkle")
                .font(.system(size: 15, weight: .regular))
                .foregroundStyle(Theme.Palette.accent.opacity(0.8))
                .offset(x: 112, y: -12)
            Image(systemName: "sparkle")
                .font(.system(size: 9))
                .foregroundStyle(Color.primary.opacity(0.35))
                .offset(x: -82, y: -78)
        }
        .frame(width: 250, height: 200)
        .accessibilityHidden(true)
    }

    private var shieldSymbol: String {
        switch tone {
        case .alert: "exclamationmark.shield"
        case .positive where isActive: "checkmark.shield"
        default: "shield"
        }
    }

    private var orb: some View {
        ZStack {
            // Body.
            Circle()
                .fill(RadialGradient(
                    colors: dark ? [Color(white: 0.42), Color(white: 0.17), Color(white: 0.09)]
                                 : [Color(white: 1.0), Color(white: 0.86), Color(white: 0.70)],
                    center: UnitPoint(x: 0.32, y: 0.28), startRadius: 4, endRadius: 82))
                .frame(width: 112, height: 112)
                .shadow(color: .black.opacity(dark ? 0.55 : 0.18), radius: 14, y: 8)
            // Rim light in the state colour.
            Circle()
                .strokeBorder(LinearGradient(colors: [.clear, glow.opacity(0.55)],
                                             startPoint: .topLeading, endPoint: .bottomTrailing), lineWidth: 1.5)
                .frame(width: 112, height: 112)
            // Lens housing and lens.
            Circle()
                .fill(Color(white: dark ? 0.05 : 0.16))
                .frame(width: 58, height: 58)
                .overlay(Circle().strokeBorder(Color.white.opacity(0.16), lineWidth: 2))
            Circle()
                .fill(RadialGradient(colors: [glow.opacity(isActive ? 0.55 : 0.25), Color(white: 0.04)],
                                     center: .center, startRadius: 1, endRadius: 18))
                .frame(width: 30, height: 30)
            Circle()
                .fill(Color.white.opacity(0.75))
                .frame(width: 7, height: 7)
                .offset(x: -7, y: -7)
            // Status light.
            Circle()
                .fill(isActive ? glow : Color(white: 0.45))
                .frame(width: 5, height: 5)
                .shadow(color: isActive ? glow : .clear, radius: 4)
                .offset(y: 40)
        }
    }

    private var stand: some View {
        ZStack {
            Ellipse()
                .fill(glow.opacity(0.18))
                .frame(width: 170, height: 26)
                .blur(radius: 10)
                .offset(y: 16)
            RoundedRectangle(cornerRadius: 4, style: .continuous)
                .fill(Color(white: dark ? 0.16 : 0.78))
                .frame(width: 22, height: 20)
            Ellipse()
                .fill(LinearGradient(colors: dark ? [Color(white: 0.24), Color(white: 0.10)]
                                                  : [Color(white: 0.92), Color(white: 0.74)],
                                     startPoint: .top, endPoint: .bottom))
                .frame(width: 92, height: 18)
                .offset(y: 13)
        }
    }
}
