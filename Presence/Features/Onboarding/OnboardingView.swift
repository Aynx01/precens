import SwiftUI

enum OnboardingStep: Int, CaseIterable, Identifiable {
    case welcome, howItWorks, permission, cameraTest, rules, finish

    var id: Int { rawValue }
    var isFirst: Bool { self == .welcome }
    var isLast: Bool { self == .finish }
    var next: OnboardingStep? { OnboardingStep(rawValue: rawValue + 1) }
    var previous: OnboardingStep? { OnboardingStep(rawValue: rawValue - 1) }
}

struct OnboardingView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var step: OnboardingStep
    @State private var startMonitoring = true
    @State private var cameraTest = CameraTestSession()

    init(initialStep: OnboardingStep = .welcome) {
        _step = State(initialValue: initialStep)
    }

    var body: some View {
        VStack(spacing: 0) {
            ZStack {
                content
                    .id(step)
                    .transition(reduceMotion ? .opacity : .asymmetric(
                        insertion: .opacity.combined(with: .offset(x: 24)),
                        removal: .opacity.combined(with: .offset(x: -24))))
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .padding(.horizontal, 48)
            .padding(.top, 40)

            footer
        }
        .frame(width: 640, height: 560)
        .background {
            ZStack {
                Theme.Palette.canvas
                RadialGradient(colors: [Theme.Palette.accent.opacity(0.16), .clear],
                               center: UnitPoint(x: 0.1, y: 0.05), startRadius: 0, endRadius: 380)
                WaveShape()
                    .fill(LinearGradient(colors: [Theme.Palette.accent.opacity(0), Theme.Palette.accent.opacity(0.07)],
                                         startPoint: .leading, endPoint: .trailing))
                    .frame(height: 140)
                    .frame(maxHeight: .infinity, alignment: .bottom)
                    .padding(.bottom, 64)
            }
            .ignoresSafeArea()
        }
        .tint(Theme.Palette.accent)
        .onChange(of: step) { old, _ in
            if old == .cameraTest { Task { await cameraTest.stop() } }
        }
        .onDisappear { Task { await cameraTest.stop() } }
    }

    @ViewBuilder
    private var content: some View {
        switch step {
        case .welcome: WelcomeStep()
        case .howItWorks: HowItWorksStep()
        case .permission: PermissionStep()
        case .cameraTest: CameraTestStep(session: cameraTest)
        case .rules: RulesStep()
        case .finish: FinishStep(startMonitoring: $startMonitoring)
        }
    }

    private var footer: some View {
        HStack {
            if step.isFirst {
                Button("Skip Setup") { finish(start: false) }
                    .buttonStyle(.borderless)
                    .foregroundStyle(.secondary)
            } else {
                Button { go(to: step.previous) } label: {
                    Label("Back", systemImage: "chevron.left")
                }
                .buttonStyle(.pill(.secondary, large: true))
            }
            Spacer()
            HStack(spacing: 6) {
                ForEach(OnboardingStep.allCases) { item in
                    Capsule()
                        .fill(item == step ? Theme.Palette.accent : Theme.Palette.borderStrong)
                        .frame(width: item == step ? 16 : 6, height: 6)
                }
            }
            .animation(Theme.Motion.standard, value: step)
            .accessibilityElement()
            .accessibilityLabel("Step \(step.rawValue + 1) of \(OnboardingStep.allCases.count)")
            Spacer()
            Button {
                if step.isLast { finish(start: startMonitoring) } else { go(to: step.next) }
            } label: {
                HStack(spacing: 6) {
                    Text(primaryTitle)
                    Image(systemName: step.isLast ? "arrow.right" : "chevron.right")
                        .font(.system(size: 11, weight: .bold))
                }
            }
            .buttonStyle(.pill(.prominent, large: true))
            .keyboardShortcut(.defaultAction)
        }
        .padding(.horizontal, 24)
        .padding(.vertical, 14)
        .background(.bar)
        .overlay(alignment: .top) { Rectangle().fill(Theme.Palette.border).frame(height: 1) }
    }

    private var primaryTitle: String {
        switch step {
        case .welcome: "Get Started"
        case .permission where model.cameraPermission.permission != .authorized: "Skip for Now"
        case .cameraTest where model.cameraPermission.permission != .authorized: "Skip"
        case .finish: "Open Presence"
        default: "Continue"
        }
    }

    private func go(to target: OnboardingStep?) {
        guard let target else { return }
        withAnimation(Theme.Motion.standard) { step = target }
    }

    private func finish(start: Bool) {
        Task {
            await cameraTest.stop()
            model.settings.value.hasCompletedOnboarding = true
            if start, model.cameraPermission.permission == .authorized {
                await model.startMonitoring()
            }
        }
    }
}

// MARK: - Shared step layout

private struct StepLayout<Content: View>: View {
    /// A symbol for the icon chip, or nil to show the Presence logo and tagline.
    let symbol: String?
    let title: String
    let subtitle: String
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.xl) {
            VStack(alignment: .leading, spacing: Theme.Spacing.s) {
                if let symbol {
                    IconChip(symbol: symbol, size: 48)
                        .shadow(color: Theme.Palette.accent.opacity(0.25), radius: 12)
                        .padding(.bottom, Theme.Spacing.s)
                } else {
                    HStack(spacing: Theme.Spacing.m) {
                        LogoMark(size: 52)
                        Text("YOUR SPACE. YOUR PRIVACY.")
                            .font(Theme.Typography.eyebrow)
                            .tracking(1.2)
                            .foregroundStyle(Theme.Palette.accent)
                    }
                    .padding(.bottom, Theme.Spacing.s)
                }
                Text(title)
                    .font(.system(size: 28, weight: .bold))
                Text(subtitle)
                    .font(.system(size: 14))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            content
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

private struct Point: View {
    let symbol: String
    let title: String
    let detail: String
    var tone: StatusTone = .neutral

    var body: some View {
        HStack(alignment: .center, spacing: Theme.Spacing.m) {
            IconChip(symbol: symbol, color: tone.emphasis, size: 32)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.system(size: 13, weight: .semibold))
                Text(detail)
                    .font(Theme.Typography.body)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

// MARK: - Steps

private struct WelcomeStep: View {
    var body: some View {
        StepLayout(
            symbol: nil,
            title: "Welcome to Presence",
            subtitle: "Presence uses your Mac's camera to notice simple changes around your desk, and responds the way you choose."
        ) {
            VStack(alignment: .leading, spacing: Theme.Spacing.l) {
                Point(symbol: "person.slash", title: "Hides your screen when you step away",
                      detail: "Only Touch ID or your Mac password shows it again.", tone: .positive)
                Point(symbol: "person.2", title: "Notices when someone else is in view",
                      detail: "Get a notification, or hide your screen too.", tone: .positive)
                Point(symbol: "lock", title: "Everything stays on this Mac",
                      detail: "Detection runs locally. Nothing is uploaded.", tone: .positive)
            }
        }
    }
}

private struct HowItWorksStep: View {
    var body: some View {
        StepLayout(
            symbol: "camera.viewfinder",
            title: "How Presence uses the camera",
            subtitle: "The camera runs only while monitoring is on, and macOS shows its green camera light whenever it does."
        ) {
            VStack(alignment: .leading, spacing: Theme.Spacing.l) {
                Point(symbol: "checkmark.circle", title: "Processed",
                      detail: "A few low-resolution frames per second are analysed in memory to count the faces in view.",
                      tone: .positive)
                Point(symbol: "xmark.circle", title: "Never stored or sent",
                      detail: "No video, no images, no uploads. Only the time and type of each event, like “User left”, is kept on this Mac.",
                      tone: .alert)
                Point(symbol: "person.crop.circle.badge.questionmark", title: "No recognition",
                      detail: "Presence counts faces. It can't tell who someone is, or whether they're looking at your screen.")
            }
        }
    }
}

private struct PermissionStep: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let permission = model.cameraPermission.permission
        StepLayout(
            symbol: "hand.raised",
            title: "Allow camera access",
            subtitle: "macOS will ask whether Presence may use the camera. Allowing it doesn't turn the camera on: that only happens when you turn on protection or run the test."
        ) {
            Card(showsWave: false) {
                HStack(spacing: Theme.Spacing.m) {
                    StatusCapsule(tone: permission.tone, text: "Camera: \(permission.title)")
                    Spacer()
                    switch permission {
                    case .notDetermined:
                        Button("Allow Camera Access…") {
                            Task { await model.cameraPermission.requestAccess() }
                        }
                        .buttonStyle(.pill(.prominent))
                    case .denied, .restricted:
                        Button("Open System Settings") { model.cameraPermission.openSystemSettings() }
                            .buttonStyle(.pill)
                    case .authorized:
                        Label("Ready", systemImage: "checkmark.circle.fill")
                            .foregroundStyle(Theme.Palette.accent)
                    }
                }
            }
            if permission == .denied {
                Text("Turn on Presence in System Settings > Privacy & Security > Camera, then come back. You can also skip this and allow it later.")
                    .font(Theme.Typography.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }
}

private struct CameraTestStep: View {
    @Environment(AppModel.self) private var model
    let session: CameraTestSession

    var body: some View {
        StepLayout(
            symbol: "face.dashed",
            title: "Try it out",
            subtitle: "Run a short test to see what Presence detects. The live preview is optional and appears only in this window."
        ) {
            if model.cameraPermission.permission != .authorized {
                Text("Camera access is needed to run the test. You can skip it and allow access later in Settings.")
                    .foregroundStyle(.secondary)
            } else {
                testArea
            }
        }
    }

    @ViewBuilder
    private var testArea: some View {
        switch session.state {
        case .idle:
            HStack(spacing: Theme.Spacing.s) {
                Button { start(showVideo: false) } label: {
                    Label("Count Faces Without Video", systemImage: "person.2")
                }
                .buttonStyle(.pill(.secondary, large: true))
                Button { start(showVideo: true) } label: {
                    Label("Show Live Preview", systemImage: "video")
                }
                .buttonStyle(.pill(.prominent, large: true))
            }
        case .starting:
            ProgressView("Starting camera…")
                .controlSize(.small)
        case .failed(let message):
            Label(message, systemImage: "exclamationmark.triangle")
                .foregroundStyle(Theme.Palette.alert)
            Button("Try Again") { Task { await session.stop() } }
                .buttonStyle(.pill)
        case .running:
            VStack(alignment: .leading, spacing: Theme.Spacing.m) {
                if session.showsVideo {
                    CameraPreviewView(session: session.captureSession, faceBounds: session.faceBounds)
                        .frame(height: 210)
                        .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.medium, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: Theme.Radius.medium, style: .continuous).strokeBorder(Theme.Palette.border))
                        .accessibilityLabel("Live camera preview")
                }
                HStack {
                    StatusDot(tone: tone, pulsing: true, size: 7)
                    Text(resultText)
                        .font(.system(size: 14, weight: .medium))
                        .contentTransition(.numericText())
                        .animation(Theme.Motion.quick, value: session.faceCount)
                    Spacer()
                    Button(session.showsVideo ? "Hide Video" : "Show Video") {
                        session.setShowsVideo(!session.showsVideo)
                    }
                    .buttonStyle(.pill)
                    Button("Stop Test") { Task { await session.stop() } }
                        .buttonStyle(.pill)
                }
            }
        }
    }

    private var tone: StatusTone {
        switch session.faceCount {
        case 0: .attention
        case 1: .positive
        default: .alert
        }
    }

    private var resultText: String {
        switch session.faceCount {
        case 0: "No face detected. Sit in front of the camera in good light."
        case 1: "1 face detected. That's you."
        default: "\(session.faceCount) faces detected."
        }
    }

    private func start(showVideo: Bool) {
        let settings = model.settings.value
        Task { await session.start(cameraID: settings.selectedCameraID, sensitivity: settings.sensitivity, showVideo: showVideo) }
    }
}

private struct RulesStep: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var store = model.rules
        @Bindable var settings = model.settings
        StepLayout(
            symbol: "list.bullet.rectangle",
            title: "Choose your responses",
            subtitle: "Start with these. You can change them, or add your own, in Privacy Rules."
        ) {
            Card(padding: Theme.Spacing.m, showsWave: false) {
            VStack(alignment: .leading, spacing: 0) {
                ForEach($store.rules) { $rule in
                    Toggle(isOn: $rule.isEnabled) {
                        VStack(alignment: .leading, spacing: 1) {
                            Text(rule.name).font(.system(size: 13, weight: .medium))
                            Text(Self.actionSummary(rule.actions))
                                .font(Theme.Typography.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                    .toggleStyle(.row)
                    .controlSize(.small)
                    .padding(.vertical, Theme.Spacing.s)
                    Divider()
                }
                Toggle(isOn: $settings.value.coverScreenWhenAway) {
                    VStack(alignment: .leading, spacing: 1) {
                        Text("Hide the screen when I step away").font(.system(size: 13, weight: .medium))
                        Text("Every time you leave. Touch ID or your Mac password shows it again.")
                            .font(Theme.Typography.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                .toggleStyle(.row)
                .controlSize(.small)
                .padding(.vertical, Theme.Spacing.s)
            }
            }
            .frame(maxWidth: 540)
            if model.rules.usesNotifications && model.notifications.permission == .notDetermined {
                Button("Allow Notifications…") { Task { await model.notifications.requestAuthorization() } }
            }
        }
    }

    static func actionSummary(_ actions: RuleActions) -> String {
        var parts: [String] = []
        if actions.notify { parts.append("notify") }
        if actions.activatePrivacyMode { parts.append("hide the screen") }
        if actions.deactivatePrivacyMode { parts.append("ask to show the screen") }
        if actions.startScreenSaver { parts.append("start the screen saver") }
        guard let first = parts.first else { return "No actions" }
        return ([first.prefix(1).uppercased() + first.dropFirst()] + parts.dropFirst()).joined(separator: ", ")
    }
}

private struct FinishStep: View {
    @Environment(AppModel.self) private var model
    @Binding var startMonitoring: Bool

    var body: some View {
        let launch = model.launchAtLogin
        StepLayout(
            symbol: "checkmark.seal",
            title: "You're all set",
            subtitle: "Presence lives in your menu bar. Turn protection on or off there at any time."
        ) {
            Card(showsWave: false) {
            VStack(alignment: .leading, spacing: Theme.Spacing.m) {
                Toggle("Turn on protection now", isOn: $startMonitoring)
                    .disabled(model.cameraPermission.permission != .authorized)
                Toggle("Open Presence when I log in", isOn: Binding(get: { launch.isEnabled }, set: { launch.setEnabled($0) }))
                if let error = launch.lastError {
                    Text(error).font(Theme.Typography.caption).foregroundStyle(Theme.Palette.alert)
                }
            }
            .toggleStyle(.row)
            }
            .frame(maxWidth: 540)
            if model.cameraPermission.permission != .authorized {
                Text("Monitoring needs camera access. Allow it in Settings > Camera when you're ready.")
                    .font(Theme.Typography.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }
}
