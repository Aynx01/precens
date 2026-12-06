import SwiftUI

struct PrivacyModeView: View {
    var body: some View {
        PageScroll { PrivacyModeContent() }
            .navigationTitle("Screen Cover")
    }
}

/// The Screen Cover page's content (also used by the debug snapshot renderer).
struct PrivacyModeContent: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var settings = model.settings

        PageHeader(symbol: "eye.slash", title: "Screen Cover",
                   subtitle: "Hide everything on your screen until you unlock it.")

        statusCard

        SectionCard(symbol: "rectangle.on.rectangle", title: "Cover",
                    footer: "The cover is not a macOS lock. It doesn't stop screenshots, screen recording or someone restarting your Mac, and it can't guarantee nobody sees your screen. For a full lock, add “Start the screen saver” to your “When I leave” rule with “Require password after screen saver begins” set in System Settings.") {
            SwitchRow(title: "Hide the screen when I step away",
                      detail: "Every time protection is on and nobody is at your Mac, whatever your rules say. How quickly depends on Detection → Absence timeout (now \(settings.value.absenceTimeout.durationDescription)).",
                      isOn: $settings.value.coverScreenWhenAway)
            RowDivider()
            SwitchRow(title: "Require Touch ID or your password to show the screen",
                      detail: authenticationAvailable
                        ? "Applies to every cover, however it was turned on. There's no button or Esc around it. Presence never sees your password: macOS checks it."
                        : "Set a login password for your Mac to use this. Until then, the cover can be removed with Show My Screen or Esc.",
                      isOn: $settings.value.lockCoverWhenAway)
                .disabled(!authenticationAvailable)
            RowDivider()
            SettingRow(title: "Style", detail: settings.value.overlayStyle.summary) {
                Picker("Style", selection: $settings.value.overlayStyle) {
                    ForEach(OverlayStyle.allCases) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .frame(width: 180)
            }
        }

        SectionCard(symbol: "checkmark.shield", title: "Rules that also hide the screen") {
            let activating = model.rules.rules.filter { $0.isEnabled && $0.actions.activatePrivacyMode }
            if activating.isEmpty {
                Text("None.")
                    .font(Theme.Typography.body)
                    .foregroundStyle(.secondary)
                    .padding(.vertical, 12)
            } else {
                ForEach(Array(activating.enumerated()), id: \.element.id) { index, rule in
                    if index > 0 { RowDivider() }
                    HStack(spacing: Theme.Spacing.m) {
                        IconChip(symbol: rule.trigger.symbol, color: rule.trigger.tone.emphasis, size: 28)
                        RowLabel(title: rule.name, detail: rule.trigger.summary)
                        Spacer()
                    }
                    .padding(.vertical, 10)
                }
            }
            RowDivider()
            HStack {
                Spacer()
                Button { model.selection = .rules } label: {
                    Label("Edit Rules", systemImage: "slider.horizontal.3")
                }
                .buttonStyle(.pill)
            }
            .padding(.vertical, 10)
        }

        SectionCard(symbol: "clock.arrow.circlepath", title: "Recent") {
            let events = Array(model.eventLog.events.filter {
                $0.kind == .privacyModeActivated || $0.kind == .privacyModeDeactivated
            }.prefix(5))
            if events.isEmpty {
                Text("Your screen hasn't been hidden yet.")
                    .font(Theme.Typography.body)
                    .foregroundStyle(.secondary)
                    .padding(.vertical, 12)
            } else {
                ForEach(Array(events.enumerated()), id: \.element.id) { index, event in
                    if index > 0 { RowDivider() }
                    EventRow(event: event, showsDate: true)
                }
            }
        }
    }

    private var statusCard: some View {
        let color = Theme.Palette.accent
        return HStack(spacing: Theme.Spacing.l) {
            IconChip(symbol: "eye.slash.fill", color: color, size: 56)
                .shadow(color: color.opacity(0.3), radius: 14)
            VStack(alignment: .leading, spacing: Theme.Spacing.xs) {
                Text("Hide your screen now")
                    .font(.system(size: 22, weight: .bold))
                Text(authenticationAvailable && model.settings.value.lockCoverWhenAway
                     ? "For when someone walks up while you're working. Touch ID or your Mac password shows it again."
                     : "For when someone walks up while you're working. Show My Screen or Esc removes it.")
                    .font(Theme.Typography.body)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: Theme.Spacing.l)
            Button {
                model.privacyMode.activate(source: .manual)
            } label: {
                Label("Hide Screen Now", systemImage: "eye.slash")
            }
            .buttonStyle(.pill(.prominent, large: true))
        }
        .padding(Theme.Spacing.xl)
        .background { HeroBackground(color: color) }
    }

    private var authenticationAvailable: Bool { SystemAuthenticator().isAvailable }
}

extension RuleTrigger {
    /// Symbol and tone for showing a trigger as an icon chip.
    var symbol: String {
        switch self {
        case .userLeft: "person.slash"
        case .userReturned: "person.fill.checkmark"
        case .peopleInView: "person.2.fill"
        }
    }

    var tone: StatusTone {
        switch self {
        case .userLeft: .attention
        case .userReturned: .positive
        case .peopleInView: .alert
        }
    }
}
