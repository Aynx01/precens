import AppKit
import SwiftUI

/// AppKit side of the screen cover: one window per screen. Locked, only the system
/// Touch ID / password prompt removes it; unlocked (no Mac password, or the lock
/// turned off), Show My Screen and Esc do.
@MainActor
final class PrivacyOverlayController: PrivacyOverlayPresenting {
    var onDismissRequest: (@MainActor () -> Void)?

    private var overlays: [PrivacyOverlayWindow] = []
    private var screenObserver: NSObjectProtocol?
    private var current: PrivacyOverlayPresentation?
    /// The app that was in front before the overlay took focus; it gets focus back.
    private var previousApp: NSRunningApplication?

    init() {
        // Rebuild when displays are added, removed or rearranged.
        screenObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, let current = self.current else { return }
                self.show(current)
            }
        }
    }

    func show(_ presentation: PrivacyOverlayPresentation) {
        removeWindows()
        current = presentation
        if previousApp == nil, let front = NSWorkspace.shared.frontmostApplication,
           front.processIdentifier != ProcessInfo.processInfo.processIdentifier {
            previousApp = front
        }
        for screen in NSScreen.screens {
            overlays.append(makeOverlay(on: screen, presentation: presentation))
        }
        NSApp.activate()
        overlays.first?.makeKeyAndOrderFront(nil)
        overlays.dropFirst().forEach { $0.orderFrontRegardless() }
        setKioskMode(presentation.isLocked)
    }

    func hide() {
        current = nil
        let hadOverlay = !overlays.isEmpty
        setKioskMode(false)
        removeWindows()
        // Don't leave keystrokes going to Presence: hand focus back to what you were using.
        if hadOverlay, let app = previousApp, !app.isTerminated {
            app.activate()
        }
        previousApp = nil
    }

    /// While the system prompt is up, the cover drops to normal level so the prompt
    /// (another process's window) can't end up hidden behind it. Presence is the active
    /// app, so the cover still sits above every other app's ordinary windows.
    func setAuthenticating(_ authenticating: Bool) {
        for window in overlays {
            window.level = authenticating ? .normal : .screenSaver
        }
        if !authenticating { overlays.first?.makeKeyAndOrderFront(nil) }
    }

    /// While locked: hide the Dock and menu bar, and turn off app switching, Force
    /// Quit and Hide, so the cover can't simply be stepped around. macOS restores all
    /// of this as soon as the options are cleared or Presence stops running.
    private func setKioskMode(_ on: Bool) {
        let locked: NSApplication.PresentationOptions = [
            .hideDock, .hideMenuBar, .disableProcessSwitching, .disableForceQuit, .disableHideApplication, .disableAppleMenu,
        ]
        let options: NSApplication.PresentationOptions = on ? locked : []
        guard NSApp.presentationOptions != options else { return }
        NSApp.presentationOptions = options
    }

    private func removeWindows() {
        overlays.forEach { $0.orderOut(nil) }
        overlays.removeAll()
    }

    private func requestDismiss() {
        onDismissRequest?()
    }

    private func makeOverlay(on screen: NSScreen, presentation: PrivacyOverlayPresentation) -> PrivacyOverlayWindow {
        let window = PrivacyOverlayWindow(
            contentRect: screen.frame, styleMask: [.borderless], backing: .buffered, defer: false)
        window.level = .screenSaver
        window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        window.isReleasedWhenClosed = false
        window.hasShadow = false
        window.isOpaque = presentation.style == .solid
        window.backgroundColor = .clear
        window.appearance = NSAppearance(named: .darkAqua)
        // Esc only works on an unlocked cover; on a locked one it does nothing.
        if !presentation.isLocked {
            window.onCancel = { [weak self] in self?.requestDismiss() }
        }
        window.contentView = NSHostingView(rootView: PrivacyOverlayView(
            style: presentation.style,
            title: presentation.title,
            reason: presentation.reason,
            isLocked: presentation.isLocked,
            onDismiss: { [weak self] in self?.requestDismiss() }
        ))
        window.setFrame(screen.frame, display: true)
        return window
    }
}

/// A borderless full-screen window that can take keyboard focus, so Esc dismisses it.
final class PrivacyOverlayWindow: NSWindow {
    var onCancel: (@MainActor () -> Void)?

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }

    override func cancelOperation(_ sender: Any?) {
        onCancel?()
    }
}

// MARK: - Views

struct PrivacyOverlayView: View {
    let style: OverlayStyle
    let title: String
    let reason: String
    var isLocked = false
    let onDismiss: () -> Void

    var body: some View {
        ZStack {
            switch style {
            case .solid:
                Color(nsColor: NSColor(hex: 0x0E0F10))
            case .frosted:
                VisualEffectBackground()
                // Dark enough over the blur that text behind it can't be read.
                Color.black.opacity(0.45)
            }
            VStack(spacing: Theme.Spacing.l) {
                Image(systemName: isLocked ? "lock.fill" : "eye.slash")
                    .font(.system(size: 34, weight: .light))
                    .foregroundStyle(Theme.Palette.accent)
                    .frame(width: 72, height: 72)
                    .background(Circle().fill(Theme.Palette.accent.opacity(0.12)))
                    .overlay(Circle().strokeBorder(Theme.Palette.accent.opacity(0.3)))
                VStack(spacing: Theme.Spacing.xs) {
                    Text(title)
                        .font(.system(size: 24, weight: .bold))
                    Text(isLocked ? "\(reason). Unlock with Touch ID or your Mac password to see it." : reason)
                        .font(Theme.Typography.body)
                        .foregroundStyle(.secondary)
                }
                if isLocked {
                    Button(action: onDismiss) {
                        Label("Unlock", systemImage: "touchid")
                    }
                    .buttonStyle(.pill(.prominent, large: true))
                    .keyboardShortcut(.defaultAction)
                    Text("Presence never sees your password. macOS checks it.")
                        .font(Theme.Typography.caption)
                        .foregroundStyle(.tertiary)
                } else {
                    Button("Show My Screen", action: onDismiss)
                        .buttonStyle(.pill(.prominent, large: true))
                        .keyboardShortcut(.defaultAction)
                    Text("or press Esc")
                        .font(Theme.Typography.caption)
                        .foregroundStyle(.tertiary)
                }
            }
            .foregroundStyle(.white)
        }
        .tint(Theme.Palette.accent)
        .environment(\.colorScheme, .dark)
        .ignoresSafeArea()
    }
}

private struct VisualEffectBackground: NSViewRepresentable {
    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.material = .fullScreenUI
        view.blendingMode = .behindWindow
        view.state = .active
        return view
    }

    func updateNSView(_ nsView: NSVisualEffectView, context: Context) {}
}
