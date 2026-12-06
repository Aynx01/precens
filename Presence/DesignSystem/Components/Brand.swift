import SwiftUI

/// Presence's mark, drawn to match the app icon: a glowing ring around a dot,
/// with two faint arcs either side. Vector, so it stays sharp at any size.
struct LogoMark: View {
    var size: CGFloat = 28
    var glows = true

    var body: some View {
        Canvas { context, canvas in
            let s = min(canvas.width, canvas.height)
            let c = CGPoint(x: canvas.width / 2, y: canvas.height / 2)
            let green = GraphicsContext.Shading.color(Theme.Palette.accent)

            // Side arcs.
            for start in [-0.46, .pi - 0.46] {
                var arc = Path()
                arc.addArc(center: c, radius: s * 0.45, startAngle: .radians(start), endAngle: .radians(start + 0.92), clockwise: false)
                context.stroke(arc, with: .color(Theme.Palette.accent.opacity(0.42)),
                               style: StrokeStyle(lineWidth: s * 0.05, lineCap: .round))
            }
            // Ring.
            let ringRadius = s * 0.29
            let ring = Path(ellipseIn: CGRect(x: c.x - ringRadius, y: c.y - ringRadius, width: ringRadius * 2, height: ringRadius * 2))
            context.stroke(ring, with: green, lineWidth: s * 0.085)
            // Dot.
            let dot = s * 0.11
            context.fill(Path(ellipseIn: CGRect(x: c.x - dot, y: c.y - dot, width: dot * 2, height: dot * 2)), with: green)
        }
        .frame(width: size, height: size)
        .shadow(color: glows ? Theme.Palette.accent.opacity(0.45) : .clear, radius: size * 0.18)
        .accessibilityHidden(true)
    }
}

/// A rounded square holding a symbol, tinted with a status colour.
struct IconChip: View {
    let symbol: String
    var color: Color = Theme.Palette.accent
    var size: CGFloat = 30

    var body: some View {
        Image(systemName: symbol)
            .font(.system(size: size * 0.45, weight: .semibold))
            .foregroundStyle(color)
            .frame(width: size, height: size)
            .background(
                RoundedRectangle(cornerRadius: size * 0.3, style: .continuous)
                    .fill(LinearGradient(colors: [color.opacity(0.22), color.opacity(0.10)],
                                         startPoint: .topLeading, endPoint: .bottomTrailing))
            )
            .overlay(
                RoundedRectangle(cornerRadius: size * 0.3, style: .continuous)
                    .strokeBorder(color.opacity(0.28))
            )
            .accessibilityHidden(true)
    }
}

/// A soft hill along the bottom edge of cards.
struct WaveShape: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        path.move(to: CGPoint(x: rect.minX, y: rect.maxY))
        path.addCurve(
            to: CGPoint(x: rect.maxX, y: rect.minY),
            control1: CGPoint(x: rect.minX + rect.width * 0.55, y: rect.maxY),
            control2: CGPoint(x: rect.minX + rect.width * 0.6, y: rect.minY + rect.height * 0.1))
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY))
        path.closeSubpath()
        return path
    }
}

/// The dashboard's card: a rounded surface with a hairline border and a faint
/// tinted wave in the lower right.
struct Card<Content: View>: View {
    var tint: Color = Theme.Palette.accent
    var padding: CGFloat = Theme.Spacing.l
    var showsWave = true
    var isHighlighted = false
    @ViewBuilder var content: Content

    private var shape: RoundedRectangle {
        RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous)
    }

    var body: some View {
        content
            .padding(padding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background {
                ZStack(alignment: .bottomTrailing) {
                    shape.fill(Theme.Palette.surface)
                    if showsWave {
                        WaveShape()
                            .fill(LinearGradient(colors: [tint.opacity(0), tint.opacity(0.09)],
                                                 startPoint: .leading, endPoint: .trailing))
                            .frame(height: 38)
                            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
                    }
                }
                .clipShape(shape)
            }
            .overlay(shape.strokeBorder(isHighlighted ? Theme.Palette.borderStrong : Theme.Palette.border))
    }
}

/// A capsule with a dot and an uppercase label: the hero's state pill.
struct StatePill: View {
    let tone: StatusTone
    let text: String
    var pulsing = false

    var body: some View {
        HStack(spacing: 6) {
            StatusDot(tone: tone, pulsing: pulsing, size: 7)
                .frame(width: 12, height: 12)
            Text(text.uppercased())
                .font(Theme.Typography.eyebrow)
                .tracking(0.8)
                .foregroundStyle(.secondary)
        }
        .padding(.leading, 8)
        .padding(.trailing, 12)
        .padding(.vertical, 5)
        .background(Capsule().fill(Theme.Palette.sidebarCard))
        .overlay(Capsule().strokeBorder(Theme.Palette.border))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(text)
    }
}

// MARK: - Pill buttons

/// Rounded capsule buttons. `.prominent` is the green primary action; `.secondary`
/// is an outlined capsule.
struct PillButtonStyle: ButtonStyle {
    enum Kind { case prominent, secondary }
    var kind: Kind
    var large = false

    func makeBody(configuration: Configuration) -> some View {
        PillButton(configuration: configuration, kind: kind, large: large)
    }

    private struct PillButton: View {
        let configuration: ButtonStyleConfiguration
        let kind: Kind
        let large: Bool
        @State private var hovering = false
        @Environment(\.isEnabled) private var isEnabled

        var body: some View {
            configuration.label
                .font(.system(size: large ? 13.5 : 12.5, weight: .semibold))
                .lineLimit(1)
                .padding(.horizontal, large ? 18 : 14)
                .padding(.vertical, large ? 9 : 6)
                .foregroundStyle(kind == .prominent ? AnyShapeStyle(Theme.Palette.onAccent) : AnyShapeStyle(.primary))
                .background { background }
                .overlay {
                    Capsule().strokeBorder(kind == .prominent
                                           ? Color.white.opacity(0.18)
                                           : (hovering && isEnabled ? Theme.Palette.borderStrong : Theme.Palette.border))
                }
                .shadow(color: kind == .prominent && isEnabled ? Theme.Palette.accent.opacity(hovering ? 0.45 : 0.3) : .clear,
                        radius: hovering ? 12 : 8, y: 3)
                .scaleEffect(configuration.isPressed ? 0.97 : 1)
                .opacity(isEnabled ? (configuration.isPressed ? 0.85 : 1) : 0.45)
                .contentShape(Capsule())
                .onHover { hovering = $0 }
                .animation(Theme.Motion.quick, value: hovering)
                .animation(Theme.Motion.quick, value: configuration.isPressed)
        }

        @ViewBuilder
        private var background: some View {
            switch kind {
            case .prominent:
                Capsule().fill(LinearGradient(colors: [Theme.Palette.accentBright, Theme.Palette.accent],
                                              startPoint: .topLeading, endPoint: .bottomTrailing))
                    .brightness(hovering && isEnabled ? 0.04 : 0)
            case .secondary:
                Capsule().fill(hovering && isEnabled ? Theme.Palette.surfaceHover : Theme.Palette.surface.opacity(0.6))
            }
        }
    }
}

extension ButtonStyle where Self == PillButtonStyle {
    static var pill: PillButtonStyle { PillButtonStyle(kind: .secondary) }
    static var pillProminent: PillButtonStyle { PillButtonStyle(kind: .prominent) }
    static func pill(_ kind: PillButtonStyle.Kind, large: Bool = false) -> PillButtonStyle {
        PillButtonStyle(kind: kind, large: large)
    }
}
