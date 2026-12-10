import Foundation
import Observation
import os

/// Owns a monitoring session: starts and stops the detector, feeds samples into the
/// state machine, records events, and recovers from camera problems.
///
/// The camera is only ever turned on by `start()`. `stop()` always releases it.
@MainActor
@Observable
final class MonitoringCoordinator {
    enum Phase: Equatable {
        case idle
        case starting
        case running
        /// The Mac is asleep. Monitoring resumes on wake.
        case paused
        /// The camera can't be used. Monitoring resumes automatically if the cause goes away.
        case failed(CameraUnavailableReason)
    }

    private(set) var phase: Phase = .idle
    private(set) var condition: DetectedCondition = .searching
    /// Faces in the most recently analysed frame (unconfirmed).
    private(set) var latestFaceCount: Int?
    var lastEvent: PresenceEvent? { eventLog.last }
    var recentEvents: [PresenceEvent] { eventLog.events }
    /// Frames analysed per second in the current session, after power adjustments.
    private(set) var analysisRate: Double?
    /// Whether the user has asked for monitoring to run. Stays true through failures and sleep.
    private(set) var isRequested = false

    /// Called for every recorded event. The rule engine and history store hook in here.
    @ObservationIgnored var eventHandler: (@MainActor (PresenceEvent) -> Void)?
    /// Called whenever the confirmed condition changes, including the reset to
    /// `.searching` when monitoring stops. The privacy rules hook in here.
    @ObservationIgnored var conditionHandler: (@MainActor (DetectedCondition, DetectedCondition) -> Void)?

    @ObservationIgnored private let provider: FaceDetectionProvider
    @ObservationIgnored private let settings: SettingsStore
    @ObservationIgnored private let permission: CameraPermissionManager
    @ObservationIgnored private let powerState: @MainActor () -> PowerState
    /// The owner's enrolled face, or nil when none is set up.
    @ObservationIgnored private let ownerTemplates: @MainActor () -> [FaceEmbedding]?
    @ObservationIgnored private let eventLog: EventLog
    @ObservationIgnored private var machine = DetectionStateMachine(configuration: DetectionConfiguration())
    @ObservationIgnored private var consumeTask: Task<Void, Never>?
    @ObservationIgnored private var activeConfiguration: DetectorConfiguration?
    /// Incremented on every start/stop so outputs from an old session are ignored.
    @ObservationIgnored private var generation = 0

    private static let log = Logger(subsystem: "com.yourcompany.presence", category: "monitoring")
    init(
        provider: FaceDetectionProvider,
        settings: SettingsStore,
        permission: CameraPermissionManager,
        eventLog: EventLog = EventLog(),
        powerState: @escaping @MainActor () -> PowerState = { PowerState() },
        ownerTemplates: @escaping @MainActor () -> [FaceEmbedding]? = { nil }
    ) {
        self.ownerTemplates = ownerTemplates
        self.eventLog = eventLog
        self.provider = provider
        self.settings = settings
        self.permission = permission
        self.powerState = powerState
    }

    var isCameraActive: Bool { phase == .running || phase == .starting }

    #if DEBUG
    var debugProvider: FaceDetectionProvider { provider }
    #endif

    /// Monitoring needs at least one detection type turned on.
    var canStart: Bool {
        settings.value.presenceDetectionEnabled || settings.value.additionalPersonDetectionEnabled
    }

    // MARK: - User intents

    func start() async {
        guard canStart else { return }
        switch phase {
        case .running, .starting: return
        case .idle, .paused, .failed: break
        }
        isRequested = true
        await launch()
    }

    func stop() async {
        let wasActive = phase != .idle
        isRequested = false
        await shutDownCamera()
        phase = .idle
        if wasActive { record(.monitoringStopped) }
    }

    // MARK: - System events

    /// Retries after a failure, e.g. when a camera is reconnected or permission is granted.
    func recoverIfNeeded() async {
        guard isRequested, case .failed = phase else { return }
        await launch()
    }

    func cameraPermissionChanged() async {
        switch permission.permission {
        case .authorized:
            await recoverIfNeeded()
        case .denied, .restricted, .notDetermined:
            guard isCameraActive else { return }
            await fail(with: .permissionDenied)
        }
    }

    func systemWillSleep() async {
        guard isCameraActive else { return }
        await shutDownCamera()
        phase = .paused
    }

    func systemDidWake() async {
        guard isRequested, phase == .paused else { return }
        await launch()
    }

    /// Applies new settings to a running session.
    func settingsChanged(from old: PresenceSettings, to new: PresenceSettings) async {
        guard isRequested else { return }
        guard canStart else {
            await stop()
            return
        }
        machine.configuration = machineConfiguration(for: detectorConfiguration())
        guard phase == .running else { return }
        if old.selectedCameraID != new.selectedCameraID {
            await shutDownCamera()
            await launch()
        } else {
            applyDetectorConfiguration()
        }
    }

    func powerStateChanged() {
        guard phase == .running else { return }
        applyDetectorConfiguration()
    }

    /// The owner's face was set up, replaced or deleted.
    func ownerFaceChanged() {
        guard phase == .running else { return }
        applyDetectorConfiguration()
    }

    /// Whether the running detector recognises the owner.
    var recognizesOwner: Bool { detectorConfiguration().ownerTemplates != nil }

    // MARK: - Internals

    private func launch() async {
        if permission.permission == .notDetermined {
            await permission.requestAccess()
        }
        guard permission.permission == .authorized else {
            phase = .failed(permission.permission == .restricted ? .restricted : .permissionDenied)
            return
        }

        generation += 1
        let token = generation
        let configuration = detectorConfiguration()
        machine = DetectionStateMachine(configuration: machineConfiguration(for: configuration))
        condition = .searching
        latestFaceCount = nil
        phase = .starting

        let stream: AsyncStream<DetectorOutput>
        do {
            stream = try await provider.start(configuration: configuration)
        } catch {
            guard token == generation else { return }
            let failure = error as? DetectorFailure ?? .configurationFailed(error.localizedDescription)
            Self.log.error("Detector failed to start: \(String(describing: failure), privacy: .public)")
            phase = .failed(Self.reason(for: failure))
            return
        }

        // Stopped (or restarted) while the camera was starting.
        guard token == generation, isRequested else {
            if token == generation { await provider.stop() }
            return
        }

        activeConfiguration = configuration
        analysisRate = 1 / configuration.analysisInterval
        phase = .running
        record(.monitoringStarted)

        consumeTask = Task { [weak self] in
            for await output in stream {
                guard let self, self.generation == token else { return }
                await self.handle(output)
            }
        }
    }

    private func handle(_ output: DetectorOutput) async {
        switch output {
        case .sample(let sample):
            if latestFaceCount != sample.faceCount { latestFaceCount = sample.faceCount }
            guard let update = machine.process(sample) else { return }
            let previous = condition
            condition = update.condition
            for kind in update.events {
                record(kind, faceCount: sample.faceCount)
            }
            conditionHandler?(previous, update.condition)
        case .failure(let failure):
            await fail(with: failure)
        }
    }

    private func fail(with failure: DetectorFailure) async {
        Self.log.error("Monitoring failed: \(String(describing: failure), privacy: .public)")
        await shutDownCamera()
        switch failure {
        case .deviceDisconnected: record(.cameraDisconnected)
        case .permissionDenied: record(.cameraPermissionChanged)
        default: break
        }
        phase = .failed(Self.reason(for: failure))
    }

    /// Stops the detector and clears live readings. Leaves `phase` to the caller.
    private func shutDownCamera() async {
        generation += 1
        consumeTask?.cancel()
        consumeTask = nil
        activeConfiguration = nil
        analysisRate = nil
        await provider.stop()
        let previous = condition
        condition = .searching
        latestFaceCount = nil
        if previous != .searching { conditionHandler?(previous, .searching) }
    }

    private func applyDetectorConfiguration() {
        let configuration = detectorConfiguration()
        machine.configuration = machineConfiguration(for: configuration)
        guard configuration != activeConfiguration else { return }
        provider.update(configuration: configuration)
        activeConfiguration = configuration
        analysisRate = 1 / configuration.analysisInterval
    }

    func detectorConfiguration() -> DetectorConfiguration {
        let s = settings.value
        var rate = s.frequency.analysesPerSecond
        if powerState().shouldReduceWork(reduceOnBattery: s.reduceFrequencyOnBattery) {
            rate /= 2
        }
        var configuration = DetectorConfiguration(cameraID: s.selectedCameraID, analysisInterval: 1 / rate, sensitivity: s.sensitivity)
        if s.recognizeOwner, s.presenceDetectionEnabled, let templates = ownerTemplates(), !templates.isEmpty {
            configuration.ownerTemplates = templates
        }
        return configuration
    }

    private func machineConfiguration(for detector: DetectorConfiguration) -> DetectionConfiguration {
        let s = settings.value
        return DetectionConfiguration(
            presenceDetectionEnabled: s.presenceDetectionEnabled,
            additionalPersonDetectionEnabled: s.additionalPersonDetectionEnabled,
            absenceTimeout: s.absenceTimeout,
            confirmationDuration: s.confirmationDuration,
            sampleInterval: detector.analysisInterval
        )
    }

    private func record(_ kind: PresenceEvent.Kind, faceCount: Int? = nil) {
        let event = eventLog.record(kind, faceCount: faceCount)
        eventHandler?(event)
    }

    static func reason(for failure: DetectorFailure) -> CameraUnavailableReason {
        switch failure {
        case .permissionDenied: .permissionDenied
        case .noCamera: .noCamera
        case .selectedCameraNotFound: .selectedCameraDisconnected
        case .deviceDisconnected: .disconnected
        case .configurationFailed(let message), .runtimeError(let message): .failed(message)
        }
    }
}
