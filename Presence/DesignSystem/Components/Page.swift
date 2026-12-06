import SwiftUI

/// A scrolling section page with the app's standard width and padding.
struct PageScroll<Content: View>: View {
    @ViewBuilder var content: Content

    var body: some View {
        ScrollView {
            PageColumn { content }
        }
        .hidesToolbarTitle()
    }
}

/// The page column without a scroll view (also used by the debug snapshot renderer).
struct PageColumn<Content: View>: View {
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.l) {
            content
        }
        .padding(.horizontal, Theme.Spacing.xxl)
        .padding(.top, Theme.Spacing.l)
        .padding(.bottom, Theme.Spacing.xxl)
        .frame(maxWidth: 1040, alignment: .leading)
        .frame(maxWidth: .infinity)
    }
}

extension View {
    /// Pages draw their own large title, so the toolbar's copy is hidden where macOS
    /// allows it (15 and later). The navigation title still names the window.
    @ViewBuilder
    func hidesToolbarTitle() -> some View {
        if #available(macOS 15.0, *) {
            self.toolbar(removing: .title)
        } else {
            self
        }
    }
}

/// Large page title with an optional icon chip, subtitle and trailing controls.
struct PageHeader<Trailing: View>: View {
    var symbol: String?
    let title: String
    var subtitle: String?
    @ViewBuilder var trailing: Trailing

    var body: some View {
        HStack(alignment: .center, spacing: Theme.Spacing.m) {
            if let symbol {
                IconChip(symbol: symbol, size: 42)
                    .shadow(color: Theme.Palette.accent.opacity(0.2), radius: 10)
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.system(size: 26, weight: .bold))
                    .accessibilityAddTraits(.isHeader)
                if let subtitle {
                    Text(subtitle)
                        .font(.system(size: 13))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: Theme.Spacing.l)
            trailing
        }
        .padding(.bottom, Theme.Spacing.xs)
    }
}

extension PageHeader where Trailing == EmptyView {
    init(symbol: String? = nil, title: String, subtitle: String? = nil) {
        self.init(symbol: symbol, title: title, subtitle: subtitle) { EmptyView() }
    }
}

/// A titled group of rows inside a card.
struct SectionCard<Content: View>: View {
    var symbol: String?
    let title: String
    var tint: Color = Theme.Palette.accent
    var footer: String?
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.s) {
            HStack(spacing: Theme.Spacing.s) {
                if let symbol {
                    Image(systemName: symbol)
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(tint)
                }
                Text(title)
                    .font(.system(size: 13, weight: .semibold))
            }
            .padding(.leading, Theme.Spacing.xs)
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.isHeader)

            Card(tint: tint, padding: 0, showsWave: false) {
                VStack(alignment: .leading, spacing: 0) {
                    content
                }
                .padding(.horizontal, Theme.Spacing.l)
                .padding(.vertical, Theme.Spacing.xs)
            }

            if let footer {
                Text(footer)
                    .font(Theme.Typography.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, Theme.Spacing.xs)
            }
        }
    }
}

/// Title and optional explanation, stacked: the left side of a settings row.
struct RowLabel: View {
    let title: String
    var detail: String?
    var detailColor: Color?

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title)
                .font(.system(size: 13, weight: .medium))
            if let detail {
                Text(detail)
                    .font(Theme.Typography.caption)
                    .foregroundStyle(detailColor.map(AnyShapeStyle.init) ?? AnyShapeStyle(.secondary))
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

/// One row in a `SectionCard`: label on the left, a control on the right.
struct SettingRow<Control: View>: View {
    let title: String
    var detail: String?
    var detailColor: Color?
    @ViewBuilder var control: Control

    var body: some View {
        HStack(alignment: .center, spacing: Theme.Spacing.l) {
            RowLabel(title: title, detail: detail, detailColor: detailColor)
                .frame(maxWidth: .infinity, alignment: .leading)
            control
                .fixedSize()
        }
        .padding(.vertical, 11)
    }
}

/// A switch row in a `SectionCard`.
struct SwitchRow: View {
    let title: String
    var detail: String?
    @Binding var isOn: Bool

    var body: some View {
        Toggle(isOn: $isOn) {
            RowLabel(title: title, detail: detail)
        }
        .toggleStyle(.row)
        .padding(.vertical, 11)
    }
}

/// Hairline between rows in a card.
struct RowDivider: View {
    var body: some View {
        Rectangle()
            .fill(Theme.Palette.border)
            .frame(height: 1)
    }
}

/// A selectable capsule, used for filters.
struct FilterChip: View {
    let title: String
    let isSelected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 12, weight: isSelected ? .semibold : .medium))
                .foregroundStyle(isSelected ? Theme.Palette.accent : .secondary)
                .padding(.horizontal, 12)
                .padding(.vertical, 5)
                .background(Capsule().fill(isSelected ? Theme.Palette.accent.opacity(0.14) : Theme.Palette.sidebarCard))
                .overlay(Capsule().strokeBorder(isSelected ? Theme.Palette.accent.opacity(0.3) : Theme.Palette.border))
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isSelected ? [.isSelected] : [])
    }
}

/// A quiet informational note with an icon.
struct InfoNote: View {
    var symbol = "info.circle"
    let text: String
    var tint: Color = .secondary

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: Theme.Spacing.s) {
            Image(systemName: symbol)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(tint)
            Text(text)
                .font(Theme.Typography.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.horizontal, Theme.Spacing.xs)
    }
}
