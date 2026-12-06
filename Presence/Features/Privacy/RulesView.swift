import SwiftUI

struct RulesView: View {
    var body: some View {
        PageScroll { RulesContent() }
            .navigationTitle("Privacy Rules")
    }
}

/// The Privacy Rules page's content (also used by the debug snapshot renderer).
struct RulesContent: View {
    @Environment(AppModel.self) private var model
    @State private var confirmingRestore = false

    var body: some View {
        @Bindable var store = model.rules

        PageHeader(symbol: "checkmark.shield", title: "Privacy Rules",
                   subtitle: "Decide what Presence does when something changes.") {
            HStack(spacing: Theme.Spacing.s) {
                Menu {
                    Button("Restore Default Rules…") { confirmingRestore = true }
                } label: {
                    Image(systemName: "ellipsis")
                        .font(.system(size: 13, weight: .semibold))
                        .frame(width: 30, height: 30)
                        .background(Circle().fill(Theme.Palette.sidebarCard))
                        .overlay(Circle().strokeBorder(Theme.Palette.border))
                }
                .menuStyle(.button)
                .buttonStyle(.plain)
                .menuIndicator(.hidden)
                .fixedSize()
                .accessibilityLabel("More")
                Button {
                    withAnimation(Theme.Motion.standard) { _ = store.addRule() }
                } label: {
                    Label("New Rule", systemImage: "plus")
                }
                .buttonStyle(.pillProminent)
                .help("Add a rule")
            }
            .confirmationDialog("Restore the default rules?", isPresented: $confirmingRestore) {
                Button("Restore Defaults", role: .destructive) { store.restoreDefaults() }
            } message: {
                Text("Your current rules will be replaced.")
            }
        }

        if needsNotificationPermission {
            Card(tint: Theme.Palette.attention, showsWave: false) {
                NotificationPermissionBanner()
            }
        }

        if store.rules.isEmpty {
            Card {
                VStack(spacing: Theme.Spacing.m) {
                    IconChip(symbol: "checkmark.shield", size: 48)
                    Text("No rules. Presence will report what it detects but won't take any action.")
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, Theme.Spacing.xl)
            }
        }

        ForEach($store.rules) { $rule in
            RuleCard(rule: $rule) {
                withAnimation(Theme.Motion.standard) { store.remove(rule.id) }
            }
        }

        InfoNote(text: "Rules act only on confirmed changes, never on a single camera frame. Each rule fires at most once every 30 seconds.")
    }

    private var needsNotificationPermission: Bool {
        model.rules.usesNotifications
            && model.settings.value.notificationsEnabled
            && model.notifications.permission != .authorized
    }
}

private struct RuleCard: View {
    @Binding var rule: PrivacyRule
    let onDelete: () -> Void

    var body: some View {
        Card(tint: rule.trigger.tone.emphasis, padding: 0, showsWave: false) {
            VStack(alignment: .leading, spacing: 0) {
                header
                    .padding(Theme.Spacing.l)
                RowDivider()
                VStack(alignment: .leading, spacing: 0) {
                    SettingRow(title: "When") {
                        Picker("When", selection: $rule.triggerKind) {
                            ForEach(RuleTrigger.Kind.allCases) { Text($0.title).tag($0) }
                        }
                        .labelsHidden()
                    }
                    if rule.triggerKind == .peopleInView {
                        RowDivider()
                        SettingRow(title: "At least", detail: "\(rule.minimumPeople) people in view") {
                            Stepper("At least", value: $rule.minimumPeople, in: 2...6)
                                .labelsHidden()
                        }
                    }
                    RowDivider()
                    actionRow("Send a notification", symbol: "bell", isOn: $rule.actions.notify)
                    actionRow("Hide the screen", symbol: "eye.slash", detail: "Touch ID or your Mac password shows it again.", isOn: $rule.actions.activatePrivacyMode)
                    actionRow("Ask to show the screen", symbol: "eye", detail: "Brings up the Touch ID or password prompt. The screen stays hidden until it succeeds.", isOn: $rule.actions.deactivatePrivacyMode)
                    if rule.trigger == .userLeft {
                        actionRow("Start the screen saver", symbol: "moon",
                                  detail: "Locks your Mac only if “Require password after screen saver begins” is set in System Settings > Lock Screen. Cancelled if you return first.",
                                  isOn: $rule.actions.startScreenSaver)
                        if rule.actions.startScreenSaver {
                            SettingRow(title: "After") {
                                Picker("After", selection: $rule.actions.screenSaverDelay) {
                                    ForEach(RuleActions.screenSaverDelayOptions, id: \.self) { delay in
                                        Text(delay == 0 ? "Immediately" : delay.durationDescription).tag(delay)
                                    }
                                }
                                .labelsHidden()
                            }
                            .padding(.leading, 38)
                        }
                    }
                }
                .padding(.horizontal, Theme.Spacing.l)
                .disabled(!rule.isEnabled)
                .opacity(rule.isEnabled ? 1 : 0.55)

                RowDivider()
                HStack {
                    if rule.actions.isEmpty {
                        Label("This rule has no actions.", systemImage: "exclamationmark.circle")
                            .font(Theme.Typography.caption)
                            .foregroundStyle(Theme.Palette.attention)
                    }
                    Spacer()
                    Button(role: .destructive, action: onDelete) {
                        Label("Delete Rule", systemImage: "trash")
                    }
                    .buttonStyle(.borderless)
                    .font(Theme.Typography.caption)
                    .foregroundStyle(Theme.Palette.alert)
                }
                .padding(.horizontal, Theme.Spacing.l)
                .padding(.vertical, Theme.Spacing.s + 2)
            }
        }
        .onChange(of: rule.trigger) { _, trigger in
            if trigger != .userLeft { rule.actions.startScreenSaver = false }
        }
    }

    private var header: some View {
        HStack(spacing: Theme.Spacing.m) {
            IconChip(symbol: rule.trigger.symbol, color: rule.trigger.tone.emphasis, size: 38)
            VStack(alignment: .leading, spacing: 2) {
                TextField("Name", text: $rule.name, prompt: Text("Rule name"))
                    .textFieldStyle(.plain)
                    .font(.system(size: 15, weight: .semibold))
                    .labelsHidden()
                Text(rule.trigger.summary)
                    .font(Theme.Typography.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            Toggle("Enabled", isOn: $rule.isEnabled)
                .toggleStyle(.switch)
                .labelsHidden()
                .help(rule.isEnabled ? "Turn this rule off" : "Turn this rule on")
        }
    }

    private func actionRow(_ title: String, symbol: String, detail: String? = nil, isOn: Binding<Bool>) -> some View {
        Toggle(isOn: isOn) {
            HStack(alignment: .center, spacing: Theme.Spacing.m) {
                Image(systemName: symbol)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(isOn.wrappedValue ? Theme.Palette.accent : .secondary)
                    .frame(width: 26)
                RowLabel(title: title, detail: detail)
            }
        }
        .toggleStyle(.row)
        .controlSize(.small)
        .padding(.vertical, 8)
    }
}

/// Shown when a rule would notify but macOS hasn't allowed notifications.
struct NotificationPermissionBanner: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        HStack(spacing: Theme.Spacing.m) {
            IconChip(symbol: "bell.slash", color: Theme.Palette.attention, size: 32)
            VStack(alignment: .leading, spacing: 2) {
                Text("Notifications aren't allowed")
                    .font(.system(size: 13, weight: .medium))
                Text("Rules that send notifications can't show them until you allow Presence.")
                    .font(Theme.Typography.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            switch model.notifications.permission {
            case .notDetermined:
                Button("Allow…") { Task { await model.notifications.requestAuthorization() } }
                    .buttonStyle(.pillProminent)
            case .denied:
                Button("Open Settings") { model.notifications.openSystemSettings() }
                    .buttonStyle(.pill)
            case .authorized:
                EmptyView()
            }
        }
        .task { await model.notifications.refresh() }
    }
}
