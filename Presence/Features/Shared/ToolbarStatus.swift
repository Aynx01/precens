import SwiftUI

/// The window toolbar's status control: one glass capsule that says what Presence is
/// doing right now and turns protection on or off when clicked.
///
/// On macOS 26 the toolbar puts each item on its own glass; this control hides that
/// shared background and draws its own, tinted by the current state, so there is
/// exactly one capsule.
struct ToolbarStatus: View {
    @Environment(AppModel.self) private var model
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var hovering = false

    var body: some View {
        let state = model.presenceState
        let presentation = state.presentation
        let on = model.isMonitoring

        Button {
            Task { await model.toggleMonitoring() }
        } label: {
            HStack(spacing: 7) {
                badge(tone: presentation.tone, on: on)
                Text(Self.label(for: state))
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(on ? .primary : .secondary)
                    .contentTransition(.opacity)
                    .lineLimit(1)
                if hovering {
                    Text(on ? "Turn Off" : "Turn On")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(on ? Color.secondary : Theme.Palette.accent)
                        .transition(.opacity.combined(with: .move(edge: .trailing)))
                }
            }
            .padding(.leading, 5)
            .padding(.trailing, 12)
            .frame(height: 28)
            .modifier(StatusGlass(tone: presentation.tone, on: on))
            .contentShape(Capsule())
            .animation(reduceMotion ? nil : Theme.Motion.quick, value: hovering)
            .animation(reduceMotion ? nil : Theme.Motion.standard, value: state)
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .disabled(model.betaExpired || (!on && !model.monitor.canStart))
        .help(on ? "Protection is on. Click to turn it off." : "Protection is off. Click to turn it on.")
        .accessibilityLabel(Self.label(for: state))
        .accessibilityHint(on ? "Turns protection off" : "Turns protection on")
    }

    /// A round icon badge. While the camera is watching, a ring breathes around it.
    private func badge(tone: StatusTone, on: Bool) -> some View {
        ZStack {
            Circle()
                .fill(on ? tone.color.opacity(0.22) : Color.primary.opacity(0.07))
            if model.monitor.isCameraActive {
                BreathingRing(color: tone.color)
            }
            Image(systemName: on ? "checkmark.shield.fill" : "shield.slash")
                .font(.system(size: 10.5, weight: .bold))
                .foregroundStyle(on ? tone.color : .secondary)
                .contentTransition(.symbolEffect(.replace))
        }
        .frame(width: 20, height: 20)
    }

    static func label(for state: PresenceState) -> String {
        switch state {
        case .notMonitoring: "Protection off"
        case .starting: "Starting…"
        case .monitoring: "Protected"
        case .userPresent: "Protected · You're here"
        case .userAway: "Protected · You're away"
        case .additionalPerson(let count): "Protected · \(count) people in view"
        case .cameraUnavailable: "Camera unavailable"
        }
    }
}

/// A thin ring that breathes just around the badge while the camera is on. It stays
/// inside the capsule (the old pulse spilled out of it). Still with Reduce Motion.
private struct BreathingRing: View {
    let color: Color
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var breathing = false

    var body: some View {
        Circle()
            .strokeBorder(color.opacity(breathing ? 0.15 : 0.7), lineWidth: 1.5)
            .scaleEffect(breathing ? 1.2 : 1)
            .allowsHitTesting(false)
            .onAppear {
                guard !reduceMotion else { return }
                withAnimation(.easeInOut(duration: 1.4).repeatForever(autoreverses: true)) { breathing = true }
            }
    }
}

/// Liquid Glass tinted by state on macOS 26; a quiet material capsule before that.
private struct StatusGlass: ViewModifier {
    let tone: StatusTone
    let on: Bool

    func body(content: Content) -> some View {
        if #available(macOS 26, *) {
            content.glassEffect(.regular.tint(on ? tone.color.opacity(0.18) : nil).interactive(), in: .capsule)
        } else {
            content
                .background(Capsule().fill(.regularMaterial))
                .background(Capsule().fill(on ? tone.color.opacity(0.12) : .clear))
                .overlay(Capsule().strokeBorder(on ? tone.color.opacity(0.35) : Theme.Palette.border))
        }
    }
}

extension ToolbarContent {
    /// Hides the toolbar's shared glass behind an item that draws its own.
    @ToolbarContentBuilder
    func ownBackground() -> some ToolbarContent {
        if #available(macOS 26, *) {
            sharedBackgroundVisibility(.hidden)
        } else {
            self
        }
    }
}
