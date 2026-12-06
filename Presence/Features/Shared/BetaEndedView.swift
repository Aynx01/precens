import SwiftUI

/// Replaces the main window once a beta build's end date has passed.
struct BetaEndedView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        VStack(spacing: Theme.Spacing.l) {
            LogoMark(size: 72)
            VStack(spacing: Theme.Spacing.s) {
                Text("This beta has ended")
                    .font(.system(size: 26, weight: .bold))
                Text(detail)
                    .font(.system(size: 14))
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 440)
            }
            Button("Quit Presence") { NSApp.terminate(nil) }
                .buttonStyle(.pill(.prominent, large: true))
                .keyboardShortcut(.defaultAction)
            Text("Your settings stay on this Mac, ready for the next version.")
                .font(Theme.Typography.caption)
                .foregroundStyle(.tertiary)
        }
        .padding(Theme.Spacing.xxl)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background { HeroBackground(color: Theme.Palette.accent).padding(Theme.Spacing.l) }
    }

    private var detail: String {
        let date = model.beta.formattedEndDate.map { " on \($0)" } ?? ""
        return "Thanks for testing Presence. This test version stopped working\(date), and the camera is off. Ask the person who shared it with you for the latest version."
    }
}
