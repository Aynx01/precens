import SwiftUI

/// Menu bar commands. Section shortcuts bring the main window forward if it was closed.
struct PresenceCommands: Commands {
    let model: AppModel
    @Environment(\.openWindow) private var openWindow

    var body: some Commands {
        CommandGroup(replacing: .newItem) {}

        CommandGroup(before: .sidebar) {
            ForEach(Array(SidebarItem.allCases.enumerated()), id: \.element) { index, item in
                Button(item.title) {
                    model.selection = item
                    model.showMainWindow { openWindow(id: $0) }
                }
                .keyboardShortcut(KeyEquivalent(Character("\(index + 1)")), modifiers: .command)
            }
            Divider()
        }

        CommandMenu("Controls") {
            Button(model.isMonitoring ? "Turn Off Protection" : "Turn On Protection") {
                Task { await model.toggleMonitoring() }
            }
            .keyboardShortcut("m", modifiers: [.command, .shift])
            .disabled(model.betaExpired && !model.isMonitoring)

            Button(model.privacyMode.isActive ? "Show Screen…" : "Hide Screen Now") {
                model.privacyMode.toggle()
            }
            .keyboardShortcut("p", modifiers: [.command, .shift])
        }
    }
}
