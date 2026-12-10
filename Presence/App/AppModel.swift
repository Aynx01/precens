import AppKit
import Observation

/// The composition root. Owns every service, connects them, exposes the state
/// the UI shows, and is injected into SwiftUI through the environment.
@MainActor
@Observable
final class AppModel {
    let settings: SettingsStore
    let cameraPermission: CameraPermissionManager
    let cameras: CameraCatalog
    let notifications: NotificationPermissionManager
    let launchAtLogin: LaunchAtLoginController
    let power: PowerSourceMonitor
    let eventLog: EventLog
    let monitor: MonitoringCoordinator
    let rules: RuleStore
    let privacyMode: PrivacyModeController
    let notifier: NotificationManager
    let automation: AutomationController
    let beta: BetaPolicy
    let ownerFace: OwnerFace
    /// The beta's end date has passed: monitoring is off and can't be turned on.
    private(set) var betaExpired = false

    var selection: SidebarItem? = .dashboard

    var privacyModeActive: Bool { privacyMode.isActive }

    @ObservationIgnored private var observers: [NSObjectProtocol] = []
    @ObservationIgnored private var betaTimer: Timer?
    @ObservationIgnored private let now: @MainActor () -> Date

    init(
        settings: SettingsStore = SettingsStore(),
        cameraPermission: CameraPermissionManager = CameraPermissionManager(),
        cameras: CameraCatalog = CameraCatalog(),
        notifications: NotificationPermissionManager = NotificationPermissionManager(),
        launchAtLogin: LaunchAtLoginController = LaunchAtLoginController(),
        power: PowerSourceMonitor = PowerSourceMonitor(),
        rules: RuleStore = RuleStore(),
        eventStore: EventPersisting? = nil,
        detector: FaceDetectionProvider? = nil,
        overlayPresenter: PrivacyOverlayPresenting? = nil,
        authenticator: UserAuthenticating? = nil,
        beta: BetaPolicy = BetaPolicy(),
        ownerFace: OwnerFace? = nil,
        now: @escaping @MainActor () -> Date = { .now }
    ) {
        self.beta = beta
        self.now = now
        let ownerFace = ownerFace ?? OwnerFace()
        self.ownerFace = ownerFace
        self.settings = settings
        self.cameraPermission = cameraPermission
        self.cameras = cameras
        self.notifications = notifications
        self.launchAtLogin = launchAtLogin
        self.power = power
        self.rules = rules
        let eventLog = EventLog(store: eventStore)
        eventLog.applyRetention(settings.value.historyRetention)
        self.eventLog = eventLog
        self.monitor = MonitoringCoordinator(
            provider: detector ?? CameraFaceDetector(),
            settings: settings,
            permission: cameraPermission,
            eventLog: eventLog,
            powerState: { [power] in power.state },
            ownerTemplates: { [ownerFace] in ownerFace.templates }
        )
        let privacyMode = PrivacyModeController(
            settings: settings,
            eventLog: eventLog,
            presenter: overlayPresenter ?? PrivacyOverlayController(),
            authenticator: authenticator ?? SystemAuthenticator()
        )
        self.privacyMode = privacyMode
        let notifier = NotificationManager(settings: settings, permission: notifications)
        self.notifier = notifier
        self.automation = AutomationController(rules: rules, privacyMode: privacyMode, notifier: notifier)
        connectServices()
        checkBeta()
        if beta.isBeta {
            betaTimer = Timer.scheduledTimer(withTimeInterval: 600, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated { self?.checkBeta() }
            }
        }
        Task { await notifications.refresh() }
    }

    /// Ends the beta once its date has passed: turns monitoring off for good.
    func checkBeta() {
        guard !betaExpired, beta.isExpired(at: now()) else { return }
        betaExpired = true
        if monitor.isRequested {
            Task { await monitor.stop() }
        }
    }

    private func connectServices() {
        settings.onChange = { [weak self] old, new in
            guard let self else { return }
            self.privacyMode.settingsChanged()
            if old.usesDockIcon != new.usesDockIcon {
                self.applyActivationPolicy()
            }
            if old.historyRetention != new.historyRetention {
                self.eventLog.applyRetention(new.historyRetention)
            }
            Task { await self.monitor.settingsChanged(from: old, to: new) }
        }
        ownerFace.onChange = { [weak self] in
            self?.monitor.ownerFaceChanged()
        }
        TerminationGuard.blocksQuit = { [weak self] in self?.privacyMode.isLocked ?? false }
        monitor.conditionHandler = { [weak self] old, new in
            // Privacy mode learns about absence first, so a "When I leave" rule
            // that turns it on covers the screen immediately.
            self?.privacyMode.presenceChanged(userAway: new == .away)
            self?.automation.conditionChanged(from: old, to: new)
            Self.announce(change: old, to: new)
        }
        cameras.onDevicesChanged = { [weak self] in
            guard let self else { return }
            Task { await self.monitor.recoverIfNeeded() }
        }
        power.onChange = { [weak self] in
            self?.monitor.powerStateChanged()
        }

        let center = NotificationCenter.default
        // Permissions can change in System Settings while Presence runs; re-read them on return.
        observers.append(center.addObserver(forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.checkBeta()
                self?.refreshSystemState()
            }
        })
        let workspace = NSWorkspace.shared.notificationCenter
        observers.append(workspace.addObserver(forName: NSWorkspace.willSleepNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                Task { await self.monitor.systemWillSleep() }
            }
        })
        observers.append(workspace.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                Task { await self.monitor.systemDidWake() }
            }
        })
    }

    func refreshSystemState() {
        let previous = cameraPermission.permission
        cameraPermission.refresh()
        cameras.refresh()
        launchAtLogin.refresh()
        power.refresh()
        if cameraPermission.permission != previous {
            // While the camera runs, the coordinator records the change itself.
            if !monitor.isCameraActive { eventLog.record(.cameraPermissionChanged) }
            Task { await monitor.cameraPermissionChanged() }
        }
        Task { await notifications.refresh() }
    }

    // MARK: - Monitoring

    /// True from the moment the user starts monitoring until they stop it,
    /// including while the camera is recovering from a problem.
    var isMonitoring: Bool { monitor.isRequested }

    var visibleFaceCount: Int? { monitor.latestFaceCount }
    var lastEvent: PresenceEvent? { monitor.lastEvent }

    func toggleMonitoring() async {
        if monitor.isRequested {
            await monitor.stop()
        } else {
            await startMonitoring()
        }
    }

    /// Turns protection on, unless the beta has ended.
    func startMonitoring() async {
        checkBeta()
        guard !betaExpired else { return }
        await monitor.start()
    }

    /// The single state the dashboard, menu bar and sidebar display.
    var presenceState: PresenceState {
        switch monitor.phase {
        case .running:
            switch monitor.condition {
            case .searching: return .monitoring
            case .present: return .userPresent
            case .away: return .userAway
            case .additionalPeople(let count): return .additionalPerson(count: count)
            }
        case .starting, .paused:
            return .starting
        case .failed(let reason):
            return .cameraUnavailable(reason)
        case .idle:
            break
        }

        switch cameraPermission.permission {
        case .denied: return .cameraUnavailable(.permissionDenied)
        case .restricted: return .cameraUnavailable(.restricted)
        case .notDetermined: return .notMonitoring
        case .authorized: break
        }
        if cameras.devices.isEmpty { return .cameraUnavailable(.noCamera) }
        if activeCamera == nil { return .cameraUnavailable(.selectedCameraDisconnected) }
        return .notMonitoring
    }

    /// The camera monitoring would use, if it is connected.
    var activeCamera: CameraDevice? {
        cameras.resolvedDevice(for: settings.value.selectedCameraID)
    }

    // MARK: - Windows and appearance

    func applyAppearance() {
        switch settings.value.appearance {
        case .system: NSApp.appearance = nil
        case .light: NSApp.appearance = NSAppearance(named: .aqua)
        case .dark: NSApp.appearance = NSAppearance(named: .darkAqua)
        }
    }

    /// Tells VoiceOver users about the change they can't see in the menu bar icon.
    /// Only another person appearing is announced: presence and absence would be noise.
    private static func announce(change old: DetectedCondition, to new: DetectedCondition) {
        guard case .additionalPeople(let count) = new, let app = NSApp as NSApplication? else { return }
        if case .additionalPeople = old { return }
        NSAccessibility.post(element: app, notification: .announcementRequested, userInfo: [
            .announcement: "Presence: \(count) people in view",
            .priority: NSAccessibilityPriorityLevel.high.rawValue,
        ])
    }

    /// Dock icon or menu bar–only, from settings. Safe to call repeatedly.
    func applyActivationPolicy() {
        guard let app = NSApp as NSApplication? else { return }  // nil in logic tests
        let policy: NSApplication.ActivationPolicy = settings.value.usesDockIcon ? .regular : .accessory
        guard app.activationPolicy() != policy else { return }
        app.setActivationPolicy(policy)
        // Changing policy can deactivate the app; keep an open window in front.
        if app.windows.contains(where: { $0.isVisible && $0.canBecomeMain }) { app.activate() }
    }

    func showMainWindow(using openWindow: (String) -> Void) {
        openWindow(WindowID.main)
        NSApp.activate()
    }
}
