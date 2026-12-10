import SwiftUI

struct DetectionSettingsView: View {
    var body: some View {
        PageScroll { DetectionContent() }
            .navigationTitle("Detection")
    }
}

/// The Detection page's content (also used by the debug snapshot renderer).
struct DetectionContent: View {
    @Environment(AppModel.self) private var model
    @State private var scanning = false
    @State private var confirmingDelete = false

    var body: some View {
        @Bindable var settings = model.settings
        let presentation = model.presenceState.presentation

        PageHeader(symbol: "scope", title: "Detection",
                   subtitle: "Choose what Presence notices and how quickly it responds.") {
            StatePill(tone: presentation.tone, text: presentation.eyebrow, pulsing: model.monitor.isCameraActive)
        }

        SectionCard(symbol: "video", title: "Camera",
                    footer: model.monitor.canStart ? nil : "Both detection types are off, so protection can't run.") {
            SettingRow(title: "Camera", detail: cameraDetail, detailColor: selectedCameraMissing ? Theme.Palette.alert : nil) {
                CameraPicker().labelsHidden()
            }
            RowDivider()
            SettingRow(title: "Protection", detail: monitoringDetail) {
                monitoringButton
            }
        }

        SectionCard(symbol: "person.2", title: "What to notice") {
            SwitchRow(title: "Presence detection",
                      detail: "Notices when you leave your Mac and when you come back.",
                      isOn: $settings.value.presenceDetectionEnabled)
            RowDivider()
            SwitchRow(title: "Additional-person detection",
                      detail: "Notices when more than one face is in view. It can't tell whether anyone is looking at your screen.",
                      isOn: $settings.value.additionalPersonDetectionEnabled)
            RowDivider()
            SettingRow(title: "Sensitivity", detail: settings.value.sensitivity.summary) {
                Picker("Sensitivity", selection: $settings.value.sensitivity) {
                    ForEach(DetectionSensitivity.allCases) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .frame(width: 240)
            }
        }

        SectionCard(symbol: "faceid", title: "Your face",
                    footer: "Your face is kept on this Mac as a set of numbers, never as a photo. It isn't uploaded or backed up.") {
            SwitchRow(title: "Recognise me",
                      detail: model.ownerFace.isEnrolled
                        ? "Only you count as being at your Mac. If someone else is in view without you, Presence acts as if you've left."
                        : "Set up your face first.",
                      isOn: $settings.value.recognizeOwner)
                .disabled(!model.ownerFace.isEnrolled || !settings.value.presenceDetectionEnabled)
            RowDivider()
            SettingRow(title: "Face data",
                       detail: model.ownerFace.isEnrolled ? "Set up." : "Not set up.") {
                HStack(spacing: Theme.Spacing.s) {
                    if model.ownerFace.isEnrolled {
                        Button("Delete…", role: .destructive) { confirmingDelete = true }
                            .buttonStyle(.pill)
                    }
                    Button(model.ownerFace.isEnrolled ? "Scan Again…" : "Set Up…") { scanning = true }
                        .buttonStyle(model.ownerFace.isEnrolled ? .pill : .pillProminent)
                        .disabled(model.cameraPermission.permission != .authorized)
                }
            }
        }
        .sheet(isPresented: $scanning) { FaceScanSheet() }
        .confirmationDialog("Delete your face data?", isPresented: $confirmingDelete) {
            Button("Delete", role: .destructive) { model.ownerFace.delete() }
        } message: {
            Text("Presence will go back to counting faces and won't be able to tell you from other people.")
        }

        SectionCard(symbol: "timer", title: "Timing") {
            SettingRow(title: "Absence timeout",
                       detail: "How long nobody must be in view before you count as away. Looking down or turning your head doesn't count: Presence also checks for someone sitting close to the camera.") {
                Picker("Absence timeout", selection: $settings.value.absenceTimeout) {
                    ForEach(PresenceSettings.absenceTimeoutOptions, id: \.self) { Text($0.durationDescription).tag($0) }
                }
                .labelsHidden()
            }
            RowDivider()
            SettingRow(title: "Confirmation time",
                       detail: "How long a change must last before Presence acts, so a single frame never triggers anything.") {
                Picker("Confirmation time", selection: $settings.value.confirmationDuration) {
                    ForEach(PresenceSettings.confirmationDurationOptions, id: \.self) { Text($0.durationDescription).tag($0) }
                }
                .labelsHidden()
            }
        }

        SectionCard(symbol: "gauge.with.dots.needle.33percent", title: "Performance") {
            SettingRow(title: "Analysis rate",
                       detail: settings.value.frequency.summary + ". Frames are downscaled before analysis.") {
                Picker("Analysis rate", selection: $settings.value.frequency) {
                    ForEach(DetectionFrequency.allCases) { Text($0.title).tag($0) }
                }
                .labelsHidden()
            }
            RowDivider()
            SwitchRow(title: "Reduce analysis rate on battery",
                      detail: "Halves the rate when your Mac isn't plugged in.",
                      isOn: $settings.value.reduceFrequencyOnBattery)
        }
    }

    private var selectedCameraMissing: Bool {
        guard let selected = model.settings.value.selectedCameraID else { return false }
        return model.cameras.devices.allSatisfy { $0.id != selected }
    }

    private var cameraDetail: String {
        selectedCameraMissing ? "The selected camera isn't connected." : "The camera Presence uses while monitoring."
    }

    private var monitoringDetail: String {
        if let rate = model.monitor.analysisRate {
            return "On · analysing \(rate.formatted(.number.precision(.fractionLength(0...1)))) frames per second"
        }
        return model.isMonitoring ? "Starting…" : "Off · the camera is off."
    }

    @ViewBuilder
    private var monitoringButton: some View {
        if model.cameraPermission.permission == .notDetermined {
            Button("Allow Camera Access…") { Task { await model.cameraPermission.requestAccess() } }
                .buttonStyle(.pillProminent)
        } else if model.cameraPermission.permission != .authorized {
            Button("Open Camera Settings") { model.cameraPermission.openSystemSettings() }
                .buttonStyle(.pill)
        } else if model.isMonitoring {
            Button { Task { await model.toggleMonitoring() } } label: {
                Label("Turn Off", systemImage: "stop.fill")
            }
            .buttonStyle(.pill)
        } else {
            Button { Task { await model.toggleMonitoring() } } label: {
                Label("Turn On", systemImage: "play.fill")
            }
            .buttonStyle(.pillProminent)
            .disabled(!model.monitor.canStart)
        }
    }
}

/// Camera selection, shared by the Detection screen and Settings.
struct CameraPicker: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var settings = model.settings
        let selected = settings.value.selectedCameraID
        let selectedIsMissing = selected != nil && model.cameras.devices.allSatisfy { $0.id != selected }

        Picker(selection: $settings.value.selectedCameraID) {
            Text(automaticTitle).tag(String?.none)
            if !model.cameras.devices.isEmpty { Divider() }
            ForEach(model.cameras.devices) { device in
                Text(device.name).tag(Optional(device.id))
            }
            if selectedIsMissing {
                Text("Disconnected camera").tag(selected)
            }
        } label: {
            Text("Camera")
            if selectedIsMissing {
                Text("The selected camera isn't connected.")
                    .foregroundStyle(Theme.Palette.alert)
            }
        }
    }

    private var automaticTitle: String {
        if let device = model.cameras.automaticDevice {
            "Automatic (\(device.name))"
        } else {
            "Automatic"
        }
    }
}

/// Sets up or replaces the owner's face from Detection settings.
private struct FaceScanSheet: View {
    @Environment(\.dismiss) private var dismiss
    @State private var session = FaceEnrollmentSession()

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.l) {
            Text("Set up your face")
                .font(.system(size: 20, weight: .bold))
            FaceScanView(session: session, diameter: 160)
            HStack {
                Spacer()
                Button("Done") {
                    Task { await session.stop() }
                    dismiss()
                }
                .buttonStyle(.pill(.prominent))
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(28)
        .frame(width: 560)
        .tint(Theme.Palette.accent)
        .onDisappear { Task { await session.stop() } }
    }
}
