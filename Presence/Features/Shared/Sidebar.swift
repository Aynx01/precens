import SwiftUI

enum SidebarItem: String, CaseIterable, Identifiable, Hashable {
    case dashboard, detection, rules, privacyMode, activity

    var id: String { rawValue }

    var title: String {
        switch self {
        case .dashboard: "Dashboard"
        case .detection: "Detection"
        case .rules: "Privacy Rules"
        case .privacyMode: "Screen Cover"
        case .activity: "Activity"
        }
    }

    var symbol: String {
        switch self {
        case .dashboard: "house"
        case .detection: "scope"
        case .rules: "checkmark.shield"
        case .privacyMode: "eye.slash"
        case .activity: "clock.arrow.circlepath"
        }
    }
}

/// The main window's sidebar: brand, sections, a tagline card and a live status row.
/// Custom rather than a `List` so the selection pill and cards match the dashboard.
struct Sidebar: View {
    @Binding var selection: SidebarItem?
    @Environment(AppModel.self) private var model

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            brand
                .padding(.horizontal, Theme.Spacing.l)
                .padding(.top, Theme.Spacing.s)
                .padding(.bottom, Theme.Spacing.xl)

            VStack(alignment: .leading, spacing: 2) {
                row(.dashboard)
                row(.detection)
                sectionTitle("Protection")
                row(.rules)
                row(.privacyMode)
                sectionTitle("History")
                row(.activity)
            }
            .padding(.horizontal, Theme.Spacing.s + 2)

            Spacer(minLength: Theme.Spacing.l)

            VStack(spacing: Theme.Spacing.s) {
                TaglineCard()
                statusRow
            }
            .padding(.horizontal, Theme.Spacing.s + 2)
            .padding(.bottom, Theme.Spacing.m)
        }
        .frame(maxHeight: .infinity, alignment: .top)
    }

    private var brand: some View {
        HStack(spacing: Theme.Spacing.s + 2) {
            LogoMark(size: 30)
            Text("Presence")
                .font(.system(size: 18, weight: .bold))
                .tracking(-0.2)
        }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
    }

    private func sectionTitle(_ title: String) -> some View {
        Text(title)
            .font(.system(size: 11, weight: .semibold))
            .foregroundStyle(.secondary)
            .padding(.horizontal, Theme.Spacing.m)
            .padding(.top, Theme.Spacing.l)
            .padding(.bottom, Theme.Spacing.xs)
            .accessibilityAddTraits(.isHeader)
    }

    private func row(_ item: SidebarItem) -> some View {
        SidebarRow(item: item, isSelected: (selection ?? .dashboard) == item) {
            selection = item
        }
    }

    private var statusRow: some View {
        let presentation = model.presenceState.presentation
        return HStack(spacing: Theme.Spacing.s) {
            StatusDot(tone: presentation.tone, pulsing: model.monitor.isCameraActive, size: 7)
                .frame(width: 14, height: 14)
            Text(presentation.title)
                .font(.system(size: 12, weight: .medium))
                .lineLimit(1)
                .minimumScaleFactor(0.85)
            Spacer(minLength: 0)
            SettingsLink {
                Image(systemName: "gearshape")
                    .font(.system(size: 13))
                    .foregroundStyle(.secondary)
                    .frame(width: 24, height: 24)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.borderless)
            .help("Settings")
            .accessibilityLabel("Settings")
        }
        .padding(.leading, Theme.Spacing.m)
        .padding(.trailing, Theme.Spacing.s)
        .padding(.vertical, Theme.Spacing.s)
        .background(Capsule().fill(Theme.Palette.sidebarCard))
        .overlay(Capsule().strokeBorder(Theme.Palette.border))
    }
}

private struct SidebarRow: View {
    let item: SidebarItem
    let isSelected: Bool
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: Theme.Spacing.m) {
                Image(systemName: item.symbol)
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(isSelected ? Theme.Palette.accent : .secondary)
                    .frame(width: 20)
                Text(item.title)
                    .font(.system(size: 13, weight: isSelected ? .semibold : .regular))
                    .foregroundStyle(isSelected ? .primary : .secondary)
                Spacer(minLength: 0)
                if isSelected {
                    Circle()
                        .fill(Theme.Palette.accent)
                        .frame(width: 6, height: 6)
                        .shadow(color: Theme.Palette.accent.opacity(0.7), radius: 4)
                }
            }
            .padding(.horizontal, Theme.Spacing.m)
            .padding(.vertical, 8)
            .background {
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(isSelected ? Theme.Palette.accent.opacity(0.13) : (hovering ? Theme.Palette.sidebarCard : .clear))
            }
            .overlay {
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(isSelected ? Theme.Palette.accent.opacity(0.22) : .clear)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .animation(Theme.Motion.quick, value: hovering)
        .accessibilityAddTraits(isSelected ? [.isSelected] : [])
    }
}

/// The product's promise, under the sections.
private struct TaglineCard: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Image(systemName: "sparkle")
                .font(.system(size: 14))
                .foregroundStyle(Theme.Palette.accent)
                .padding(.bottom, 2)
            Text("Your space. Your privacy.")
                .font(.system(size: 12.5, weight: .semibold))
            Text("Detection runs only on this Mac.")
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
            if let end = model.beta.formattedEndDate {
                let days = model.beta.daysRemaining(at: .now) ?? 0
                Text(days <= 3 ? "Beta ends \(end) (\(days) \(days == 1 ? "day" : "days") left)" : "Beta · ends \(end)")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(days <= 3 ? Theme.Palette.attention : Theme.Palette.accent)
                    .padding(.top, 2)
            }
        }
        .padding(Theme.Spacing.m)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background {
            ZStack {
                RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Theme.Palette.sidebarCard)
                WaveShape()
                    .fill(LinearGradient(colors: [Theme.Palette.accent.opacity(0), Theme.Palette.accent.opacity(0.16)],
                                         startPoint: .leading, endPoint: .trailing))
                    .frame(height: 40)
                    .frame(maxHeight: .infinity, alignment: .bottom)
            }
            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Theme.Palette.border))
        .accessibilityElement(children: .combine)
    }
}
