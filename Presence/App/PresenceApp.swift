import SwiftUI

@main
struct PresenceApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @State private var model = AppModel(eventStore: SwiftDataEventStore.makeDefault())

    var body: some Scene {
        Window("Presence", id: WindowID.main) {
            MainWindow()
                .environment(model)
                .tint(Theme.Palette.accent)
        }
        .defaultSize(width: 1000, height: 660)
        .windowResizability(.contentMinSize)
        .commands {
            PresenceCommands(model: model)
        }

        Settings {
            SettingsView()
                .environment(model)
                .tint(Theme.Palette.accent)
        }

        MenuBarExtra(isInserted: menuBarBinding) {
            MenuBarContent()
                .environment(model)
        } label: {
            MenuBarLabel(state: model.presenceState, privacyModeActive: model.privacyModeActive)
        }
        .menuBarExtraStyle(.menu)
    }

    private var menuBarBinding: Binding<Bool> {
        Binding(
            get: { model.settings.value.showInMenuBar },
            set: { newValue in
                // Writing an unchanged value would still notify observers and re-render
                // the scenes, which writes the binding again: an endless update loop.
                guard model.settings.value.showInMenuBar != newValue else { return }
                model.settings.value.showInMenuBar = newValue
            }
        )
    }
}
