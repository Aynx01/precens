import SwiftUI

/// A small status dot. When `pulsing`, a soft ring radiates outward to signal that
/// the camera is actively monitoring. The pulse is skipped with Reduce Motion.
struct StatusDot: View {
    let tone: StatusTone
    var pulsing = false
    var size: CGFloat = 8

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var expanded = false

    var body: some View {
        ZStack {
            if pulsing && !reduceMotion {
                Circle()
                    .fill(tone.color.opacity(0.45))
                    .frame(width: size, height: size)
                    .scaleEffect(expanded ? 2.6 : 1)
                    .opacity(expanded ? 0 : 0.9)
            }
            Circle()
                .fill(tone.color)
                .frame(width: size, height: size)
        }
        .frame(width: size * 2.6, height: size * 2.6)
        .onAppear(perform: updatePulse)
        .onChange(of: pulsing) { _, _ in updatePulse() }
        .accessibilityHidden(true)
    }

    private func updatePulse() {
        expanded = false
        guard pulsing, !reduceMotion else { return }
        withAnimation(.easeOut(duration: 1.8).repeatForever(autoreverses: false)) {
            expanded = true
        }
    }
}

/// A compact capsule with a dot and a label, used in the toolbar and sidebar.
struct StatusCapsule: View {
    let tone: StatusTone
    let text: String
    var pulsing = false

    var body: some View {
        HStack(spacing: Theme.Spacing.xs) {
            StatusDot(tone: tone, pulsing: pulsing, size: 6)
                .frame(width: 12, height: 12)
            Text(text)
                .font(.system(size: 11.5, weight: .medium))
                .foregroundStyle(.secondary)
        }
        .padding(.leading, Theme.Spacing.xs)
        .padding(.trailing, Theme.Spacing.s + 2)
        .padding(.vertical, 3)
        .background(Capsule().fill(Theme.Palette.surface))
        .overlay(Capsule().strokeBorder(Theme.Palette.border))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(text)
    }
}
