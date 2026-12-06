import SwiftUI

/// A settings-row switch: label on the left, switch aligned to the trailing edge,
/// so a stack of rows lines its switches up in one column.
struct RowToggleStyle: ToggleStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(alignment: .center, spacing: Theme.Spacing.l) {
            configuration.label
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityHidden(true)
            // The switch keeps the label for VoiceOver.
            Toggle(isOn: configuration.$isOn) { configuration.label }
                .labelsHidden()
                .toggleStyle(.switch)
        }
        .contentShape(Rectangle())
    }
}

extension ToggleStyle where Self == RowToggleStyle {
    static var row: RowToggleStyle { RowToggleStyle() }
}
