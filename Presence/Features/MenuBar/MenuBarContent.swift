import SwiftUI

/// The menu bar icon. A template symbol, so macOS tints it for the menu bar.
struct MenuBarLabel: View {
    let state: PresenceState
    let privacyModeActive: Bool

    var body: some View {
        Image(systemName: privacyModeActive ? "eye.slash.fill" : state.presentation.menuBarSymbol)
            .accessibilityLabel("Presence: \(state.presentation.eyebrow)")
    }
}

/// A short native menu: status, the two main controls, and navigation.
struct MenuBarContent: View {
    @Environment(AppModel.self) private var model
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        let presentation = model.presenceState.presentation
        Text(model.betaExpired ? "This beta has ended" : presentation.eyebrow)
        if let camera = model.activeCamera, model.monitor.isCameraActive {
            Text("Using \(camera.name)")
        }

        Divider()

        Button(model.isMonitoring ? "Turn Off Protection" : "Turn On Protection") {
            Task { await model.toggleMonitoring() }
        }
        .disabled(!model.isMonitoring && (model.betaExpired || !model.monitor.canStart || model.cameraPermission.permission == .denied || model.cameraPermission.permission == .restricted))
        Button(model.privacyMode.isActive ? "Show Screen…" : "Hide Screen Now") {
            model.privacyMode.toggle()
        }

        Divider()

        Button("Open Presence") {
            model.showMainWindow { openWindow(id: $0) }
        }
        SettingsLink { Text("Settings…") }
            .keyboardShortcut(",")

        Divider()

        Button("Quit Presence") { NSApp.terminate(nil) }
            .keyboardShortcut("q")
    }
}
