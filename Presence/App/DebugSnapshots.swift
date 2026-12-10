#if DEBUG
import AppKit
import SwiftUI

/// Debug-only visual review. Launch with `-PresenceSnapshots YES` to render the main
/// screens in light and dark appearance to PNGs in the app's temporary directory
/// (`snapshots/`), then quit. Uses a scripted detector and in-memory data: the camera
/// is never touched.
@MainActor
enum DebugSnapshots {
    static var isRequested: Bool {
        UserDefaults.standard.bool(forKey: "PresenceSnapshots")
            || CommandLine.arguments.contains("-PresenceSnapshots")
    }

    static var directory: URL {
        FileManager.default.temporaryDirectory.appendingPathComponent("snapshots", isDirectory: true)
    }

    /// Set per pass. Applied to each snapshot window, because creating an AppModel
    /// re-applies the saved appearance setting to NSApp.
    private static var current: NSAppearance?

    static func run() async {
        try? FileManager.default.removeItem(at: directory)
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)

        for appearance in [NSAppearance.Name.aqua, .darkAqua] {
            let suffix = appearance == .aqua ? "light" : "dark"
            current = NSAppearance(named: appearance)

            let idle = makeModel(onboarded: true)
            await render(MainWindow(), model: idle, size: CGSize(width: 1000, height: 660), name: "01-dashboard-idle-\(suffix)")

            let present = makeModel(onboarded: true)
            await driveToPresent(present)
            await render(DashboardContent().frame(maxHeight: .infinity, alignment: .top).background(Theme.Palette.canvas),
                         model: present, size: CGSize(width: 860, height: 820), name: "50-dashboard-content-present-\(suffix)")
            await render(PageColumn { PrivacyModeContent() }.frame(maxHeight: .infinity, alignment: .top).background(Theme.Palette.canvas),
                         model: present, size: CGSize(width: 860, height: 980), name: "51-privacymode-present-\(suffix)")
            await render(SidebarSnapshot(), model: present, size: CGSize(width: 232, height: 660), name: "52-sidebar-present-\(suffix)")
            let away = makeModel(onboarded: true)
            await driveToAway(away)
            await render(DashboardContent().frame(maxHeight: .infinity, alignment: .top).background(Theme.Palette.canvas),
                         model: away, size: CGSize(width: 860, height: 820), name: "53-dashboard-content-away-\(suffix)")

            let active = makeModel(onboarded: true)
            await driveToAdditionalPerson(active)
            await render(MainWindow(), model: active, size: CGSize(width: 1000, height: 660), name: "02-dashboard-active-\(suffix)")
            await render(DashboardContent().frame(maxHeight: .infinity, alignment: .top).background(Theme.Palette.canvas),
                         model: idle, size: CGSize(width: 860, height: 820), name: "01b-dashboard-content-idle-\(suffix)")
            await render(DashboardContent().frame(maxHeight: .infinity, alignment: .top).background(Theme.Palette.canvas),
                         model: active, size: CGSize(width: 860, height: 820), name: "02b-dashboard-content-active-\(suffix)")
            let pages: [(String, AnyView)] = [
                ("detection", AnyView(PageColumn { DetectionContent() })),
                ("privacymode", AnyView(PageColumn { PrivacyModeContent() })),
                ("rules", AnyView(PageColumn { RulesContent() })),
                ("activity", AnyView(PageColumn { ActivityContent() })),
            ]
            for (name, page) in pages {
                await render(page.frame(maxHeight: .infinity, alignment: .top).background(Theme.Palette.canvas),
                             model: active, size: CGSize(width: 860, height: name == "rules" ? 1500 : (name == "detection" ? 1200 : 980)),
                             name: "03b-\(name)-\(suffix)")
            }
            await render(SidebarSnapshot(), model: active, size: CGSize(width: 232, height: 660), name: "00-sidebar-\(suffix)")
            for (index, item) in [SidebarItem.detection, .rules, .privacyMode, .activity].enumerated() {
                active.selection = item
                await render(MainWindow(), model: active, size: CGSize(width: 1000, height: 660), name: "0\(index + 3)-\(item.rawValue)-\(suffix)")
            }

            let enrolled = makeModel(onboarded: true)
            enrolled.ownerFace.save([[1, 0], [0, 1]])
            await render(PageColumn { DetectionContent() }.frame(maxHeight: .infinity, alignment: .top).background(Theme.Palette.canvas),
                         model: enrolled, size: CGSize(width: 860, height: 1200), name: "03c-detection-face-set-up-\(suffix)")

            for step in OnboardingStep.allCases {
                await render(OnboardingView(initialStep: step), model: idle, size: CGSize(width: 640, height: 560),
                             name: "10-onboarding-\(step.rawValue)-\(suffix)")
            }

            let tabs: [(String, AnyView)] = [
                ("general", AnyView(GeneralSettingsTab())),
                ("camera", AnyView(CameraSettingsTab())),
                ("notifications", AnyView(NotificationSettingsTab())),
                ("privacy", AnyView(PrivacySettingsTab())),
                ("about", AnyView(AboutSettingsTab())),
            ]
            for (name, view) in tabs {
                await render(view.frame(width: 540), model: active, size: CGSize(width: 540, height: 620), name: "20-settings-\(name)-\(suffix)")
            }
        }
        await render(PrivacyOverlayView(style: .solid, title: "Screen hidden", reason: PrivacyModeSource.manual.description,
                                        isLocked: true, onDismiss: {}),
                     model: makeModel(onboarded: true), size: CGSize(width: 1000, height: 620), name: "31-overlay-solid")
        await render(PrivacyOverlayView(style: .solid, title: "Locked while you were away", reason: PrivacyModeSource.away.description,
                                        isLocked: true, onDismiss: {}),
                     model: makeModel(onboarded: true), size: CGSize(width: 1000, height: 620), name: "32-overlay-away")
        let ended = AppModel(
            settings: SettingsStore(defaults: UserDefaults(suiteName: "PresenceSnapshots.\(UUID().uuidString)")!),
            cameraPermission: CameraPermissionManager(statusProvider: { .authorized }),
            detector: ScriptedFaceDetector(),
            beta: BetaPolicy(expiresAt: .now.addingTimeInterval(-60)))
        await render(BetaEndedView(), model: ended, size: CGSize(width: 1000, height: 620), name: "40-beta-ended")
        let beta = AppModel(
            settings: SettingsStore(defaults: UserDefaults(suiteName: "PresenceSnapshots.\(UUID().uuidString)")!),
            cameraPermission: CameraPermissionManager(statusProvider: { .authorized }),
            detector: ScriptedFaceDetector(),
            beta: BetaPolicy(expiresAt: .now.addingTimeInterval(86_400 * 15)))
        await render(Sidebar(selection: .constant(.dashboard)), model: beta, size: CGSize(width: 240, height: 620), name: "41-sidebar-beta")
        NSApp.terminate(nil)
    }

    private static func makeModel(onboarded: Bool) -> AppModel {
        let suite = "PresenceSnapshots.\(UUID().uuidString)"
        let settings = SettingsStore(defaults: UserDefaults(suiteName: suite)!)
        settings.value.hasCompletedOnboarding = onboarded
        return AppModel(
            settings: settings,
            cameraPermission: CameraPermissionManager(statusProvider: { .authorized }),
            notifications: NotificationPermissionManager(authorizer: NotificationAuthorizer(currentStatus: { .authorized }, requestAuthorization: {})),
            rules: RuleStore(defaults: UserDefaults(suiteName: suite)!),
            detector: ScriptedFaceDetector(),
            overlayPresenter: SilentOverlayPresenter(),
            ownerFace: OwnerFace(store: InMemoryFaceTemplateStore())
        )
    }

    private static func driveToPresent(_ model: AppModel) async {
        await model.monitor.start()
        guard let detector = model.monitor.debugProvider as? ScriptedFaceDetector else { return }
        var t: TimeInterval = 0
        while t < 4 { detector.emit(1, at: t); t += 0.25 }
        for _ in 0..<2000 { await Task.yield() }
    }

    private static func driveToAway(_ model: AppModel) async {
        await model.monitor.start()
        guard let detector = model.monitor.debugProvider as? ScriptedFaceDetector else { return }
        var t: TimeInterval = 0
        while t < 3 { detector.emit(1, at: t); t += 0.25 }
        while t < 6 { detector.emit(0, at: t); t += 0.25 }
        for _ in 0..<2000 { await Task.yield() }
    }

    private static func driveToAdditionalPerson(_ model: AppModel) async {
        await model.monitor.start()
        guard let detector = model.monitor.debugProvider as? ScriptedFaceDetector else { return }
        var t: TimeInterval = 0
        while t < 3 { detector.emit(1, at: t); t += 0.25 }
        while t < 6 { detector.emit(2, at: t); t += 0.25 }
        for _ in 0..<2000 { await Task.yield() }
    }

    private static func render<V: View>(_ view: V, model: AppModel, size: CGSize, name: String) async {
        let root = view
            .environment(model)
            .tint(Theme.Palette.accent)
            // Offscreen windows are never key, so controls would draw in their inactive grey.
            .environment(\.controlActiveState, .key)
            .frame(width: size.width, height: size.height)
        let host = NSHostingView(rootView: root)
        host.frame = NSRect(origin: .zero, size: size)
        let window = NSWindow(contentRect: host.frame, styleMask: [.titled, .fullSizeContentView], backing: .buffered, defer: false)
        window.appearance = current
        window.contentView = host
        window.setFrameOrigin(NSPoint(x: -20_000, y: -20_000))
        window.orderFrontRegardless()
        try? await Task.sleep(for: .milliseconds(600))
        host.layoutSubtreeIfNeeded()
        host.displayIfNeeded()
        // SwiftUI draws into layers, which `cacheDisplay` misses; render the layer tree.
        let scale = window.backingScaleFactor
        let pixels = CGSize(width: size.width * scale, height: size.height * scale)
        if let layer = window.contentView?.superview?.layer ?? host.layer,
           let context = CGContext(data: nil, width: Int(pixels.width), height: Int(pixels.height), bitsPerComponent: 8,
                                   bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                   bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) {
            context.scaleBy(x: scale, y: scale)
            forceDisplay(layer)
            CATransaction.flush()
            layer.render(in: context)
            if let image = context.makeImage() {
                let rep = NSBitmapImageRep(cgImage: image)
                try? rep.representation(using: .png, properties: [:])?.write(to: directory.appendingPathComponent("\(name).png"))
            }
        }
        window.orderOut(nil)
    }
}

private struct SidebarSnapshot: View {
    @Environment(AppModel.self) private var model
    var body: some View {
        @Bindable var model = model
        Sidebar(selection: $model.selection)
            .padding(.top, 28)
            .background(Theme.Palette.canvas)
    }
}

@MainActor
private func forceDisplay(_ layer: CALayer) {
    layer.setNeedsDisplay()
    layer.displayIfNeeded()
    layer.sublayers?.forEach(forceDisplay)
}

@MainActor
private final class ScriptedFaceDetector: FaceDetectionProvider {
    private var continuation: AsyncStream<DetectorOutput>.Continuation?

    func start(configuration: DetectorConfiguration) async throws -> AsyncStream<DetectorOutput> {
        let (stream, continuation) = AsyncStream.makeStream(of: DetectorOutput.self)
        self.continuation = continuation
        return stream
    }

    func update(configuration: DetectorConfiguration) {}

    func stop() async {
        continuation?.finish()
        continuation = nil
    }

    func emit(_ faces: Int, at time: TimeInterval) {
        continuation?.yield(.sample(DetectionSample(faceCount: faces, timestamp: time)))
    }
}

@MainActor
private final class SilentOverlayPresenter: PrivacyOverlayPresenting {
    var onDismissRequest: (@MainActor () -> Void)?
    func show(_ presentation: PrivacyOverlayPresentation) {}
    func hide() {}
}
#endif
