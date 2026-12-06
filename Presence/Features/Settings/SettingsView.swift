import SwiftUI

struct SettingsView: View {
    var body: some View {
        TabView {
            GeneralSettingsTab()
                .tabItem { Label("General", systemImage: "gearshape") }
            CameraSettingsTab()
                .tabItem { Label("Camera", systemImage: "camera") }
            DetectionSettingsView()
                .frame(height: 520)
                .tabItem { Label("Detection", systemImage: "viewfinder") }
            NotificationSettingsTab()
                .tabItem { Label("Notifications", systemImage: "bell.badge") }
            PrivacySettingsTab()
                .tabItem { Label("Privacy", systemImage: "hand.raised") }
            AboutSettingsTab()
                .tabItem { Label("About", systemImage: "info.circle") }
        }
        .frame(width: 540)
    }
}

/// Shared styling for each settings pane.
private struct SettingsPane<Content: View>: View {
    @ViewBuilder var content: Content

    var body: some View {
        Form { content }
            .formStyle(.grouped)
            .frame(minHeight: 300, idealHeight: 460, maxHeight: 620)
    }
}

// MARK: - General

struct GeneralSettingsTab: View {
    @Environment(AppModel.self) private var model
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        @Bindable var settings = model.settings
        let launch = model.launchAtLogin
        SettingsPane {
            Section {
                Toggle(isOn: Binding(get: { launch.isEnabled }, set: { launch.setEnabled($0) })) {
                    Text("Launch at login")
                    if launch.requiresApproval {
                        Text("Waiting for approval in System Settings > General > Login Items.")
                    } else if let error = launch.lastError {
                        Text(error).foregroundStyle(Theme.Palette.alert)
                    }
                }
                if launch.requiresApproval {
                    Button("Open Login Items Settings") { launch.openLoginItemsSettings() }
                }
                Toggle(isOn: $settings.value.showInMenuBar) {
                    Text("Show in menu bar")
                    Text("Presence keeps running in the menu bar when its window is closed.")
                }
                // Hiding both icons would leave no way back into the app.
                .disabled(!settings.value.showInDock)
                Toggle(isOn: $settings.value.showInDock) {
                    Text("Show in Dock")
                    Text(settings.value.showInMenuBar
                         ? "Turn off to keep Presence in the menu bar only."
                         : "Always shown while the menu bar icon is hidden.")
                }
                .disabled(!settings.value.showInMenuBar)
            }
            Section {
                Picker("Appearance", selection: $settings.value.appearance) {
                    ForEach(AppearancePreference.allCases) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented)
            }
            Section {
                LabeledContent("Welcome guide") {
                    Button("Show Again…") {
                        settings.value.hasCompletedOnboarding = false
                        model.showMainWindow { openWindow(id: $0) }
                    }
                }
            }
        }
        .onChange(of: settings.value.appearance) { _, _ in model.applyAppearance() }
        .onAppear { launch.refresh() }
    }
}

// MARK: - Camera

struct CameraSettingsTab: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let permission = model.cameraPermission.permission
        SettingsPane {
            Section {
                LabeledContent("Camera access") {
                    HStack(spacing: Theme.Spacing.s) {
                        StatusCapsule(tone: permission.tone, text: permission.title)
                        switch permission {
                        case .notDetermined:
                            Button("Allow…") { Task { await model.cameraPermission.requestAccess() } }
                        case .denied, .restricted:
                            Button("Open System Settings") { model.cameraPermission.openSystemSettings() }
                        case .authorized:
                            EmptyView()
                        }
                    }
                }
                CameraPicker()
            } footer: {
                Text("Presence turns the camera on only while monitoring is running. macOS shows its green camera light whenever the camera is in use.")
                    .font(Theme.Typography.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }
}

// MARK: - Notifications

struct NotificationSettingsTab: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var settings = model.settings
        let permission = model.notifications.permission
        SettingsPane {
            Section {
                Toggle(isOn: $settings.value.notificationsEnabled) {
                    Text("Notify me about detection events")
                    Text("Which events notify you is set per rule in Privacy Rules.")
                }
                LabeledContent("System permission") {
                    HStack(spacing: Theme.Spacing.s) {
                        StatusCapsule(tone: permission.tone, text: permission.title)
                        switch permission {
                        case .notDetermined:
                            Button("Allow…") { Task { await model.notifications.requestAuthorization() } }
                        case .denied:
                            Button("Open System Settings") { model.notifications.openSystemSettings() }
                        case .authorized:
                            EmptyView()
                        }
                    }
                }
            }
        }
        .task { await model.notifications.refresh() }
    }
}

extension NotificationPermission {
    var title: String {
        switch self {
        case .notDetermined: "Not requested"
        case .authorized: "Allowed"
        case .denied: "Denied"
        }
    }

    var tone: StatusTone {
        switch self {
        case .authorized: .positive
        case .notDetermined: .neutral
        case .denied: .alert
        }
    }
}

// MARK: - Privacy

struct PrivacySettingsTab: View {
    @Environment(AppModel.self) private var model
    @State private var confirmingClear = false

    var body: some View {
        @Bindable var settings = model.settings
        SettingsPane {
            Section {
                PermissionRow(
                    symbol: "camera", title: "Camera",
                    explanation: "Needed to notice whether you, or someone else, is in front of your Mac. Used only while monitoring is on.",
                    status: model.cameraPermission.permission.title,
                    tone: model.cameraPermission.permission.tone,
                    action: model.cameraPermission.permission == .authorized ? nil : ("Open Settings", { model.cameraPermission.openSystemSettings() }))
                PermissionRow(
                    symbol: "bell", title: "Notifications",
                    explanation: "Lets your rules alert you when you leave, return, or someone else appears.",
                    status: model.notifications.permission.title,
                    tone: model.notifications.permission.tone,
                    action: model.notifications.permission == .authorized ? nil : ("Open Settings", { model.notifications.openSystemSettings() }))
            } header: {
                Text("Permissions")
            } footer: {
                Text("Presence asks for nothing else: no microphone, screen recording, accessibility, location or network access.")
                    .font(Theme.Typography.caption)
                    .foregroundStyle(.secondary)
            }

            Section("Activity history") {
                Picker("Keep history for", selection: $settings.value.historyRetention) {
                    ForEach(HistoryRetention.allCases) { Text($0.title).tag($0) }
                }
                LabeledContent("Stored events", value: "\(model.eventLog.events.count)")
                Button("Clear History…", role: .destructive) { confirmingClear = true }
                    .disabled(model.eventLog.events.isEmpty)
            }

            Section("What Presence processes") {
                PrivacyPoint(symbol: "cpu", text: "Low-resolution camera frames, analysed in memory on this Mac while monitoring is on.")
                PrivacyPoint(symbol: "clock", text: "The time and type of each event, such as “User left”, stored only on this Mac.")
            }
            Section("What Presence never does") {
                PrivacyPoint(symbol: "video.slash", text: "Record video or save camera images.")
                PrivacyPoint(symbol: "person.crop.circle.badge.questionmark", text: "Recognise or identify who someone is.")
                PrivacyPoint(symbol: "icloud.slash", text: "Upload data or send analytics.")
            }
            Section {
                Link("Privacy Policy", destination: AppInfo.privacyPolicyURL)
            }
        }
        .confirmationDialog("Clear all activity history?", isPresented: $confirmingClear) {
            Button("Clear History", role: .destructive) { model.eventLog.clear() }
        } message: {
            Text("This permanently deletes every recorded event from this Mac.")
        }
    }
}

private struct PermissionRow: View {
    let symbol: String
    let title: String
    let explanation: String
    let status: String
    let tone: StatusTone
    let action: (String, () -> Void)?

    var body: some View {
        HStack(alignment: .top, spacing: Theme.Spacing.m) {
            Image(systemName: symbol)
                .foregroundStyle(.secondary)
                .frame(width: 18)
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                Text(explanation)
                    .font(Theme.Typography.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer()
            VStack(alignment: .trailing, spacing: Theme.Spacing.xs) {
                StatusCapsule(tone: tone, text: status)
                if let action {
                    Button(action.0, action: action.1)
                        .controlSize(.small)
                }
            }
        }
    }
}

private struct PrivacyPoint: View {
    let symbol: String
    let text: String

    var body: some View {
        Label {
            Text(text).fixedSize(horizontal: false, vertical: true)
        } icon: {
            Image(systemName: symbol).foregroundStyle(.secondary)
        }
    }
}

// MARK: - About

struct AboutSettingsTab: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        VStack(spacing: Theme.Spacing.m) {
            LogoMark(size: 64)
                .padding(Theme.Spacing.m)
                .background(
                    Circle().fill(RadialGradient(colors: [Theme.Palette.accent.opacity(0.18), .clear],
                                                 center: .center, startRadius: 0, endRadius: 70))
                )
            VStack(spacing: Theme.Spacing.xs) {
                Text(AppInfo.name).font(.system(size: 20, weight: .semibold))
                Text(AppInfo.tagline).foregroundStyle(.secondary)
                Text("Version \(AppInfo.version) (\(AppInfo.build))")
                    .font(Theme.Typography.caption)
                    .foregroundStyle(.tertiary)
                    .textSelection(.enabled)
                if let end = model.beta.formattedEndDate {
                    Text("Beta build · works until \(end)")
                        .font(Theme.Typography.caption)
                        .foregroundStyle(Theme.Palette.attention)
                }
            }
            HStack(spacing: Theme.Spacing.l) {
                Link("Website", destination: AppInfo.websiteURL)
                Link("Privacy Policy", destination: AppInfo.privacyPolicyURL)
                Link("Terms", destination: AppInfo.termsURL)
            }
            .font(Theme.Typography.caption)
            .tint(Theme.Palette.accent)
            Text(AppInfo.copyright)
                .font(Theme.Typography.caption)
                .foregroundStyle(.tertiary)
        }
        .padding(Theme.Spacing.xxl)
        .frame(maxWidth: .infinity)
    }
}
