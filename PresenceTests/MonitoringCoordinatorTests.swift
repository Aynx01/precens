import AVFoundation
import Foundation
import Testing

/// Stands in for the camera so the coordinator can be tested without hardware.
@MainActor
final class MockFaceDetector: FaceDetectionProvider {
    var startFailure: DetectorFailure?
    private(set) var startCount = 0
    private(set) var stopCount = 0
    private(set) var configurations: [DetectorConfiguration] = []
    private var continuation: AsyncStream<DetectorOutput>.Continuation?

    /// True while the "camera" is on.
    var isRunning: Bool { continuation != nil }

    func start(configuration: DetectorConfiguration) async throws -> AsyncStream<DetectorOutput> {
        startCount += 1
        configurations.append(configuration)
        if let startFailure { throw startFailure }
        let (stream, continuation) = AsyncStream.makeStream(of: DetectorOutput.self)
        self.continuation = continuation
        return stream
    }

    func update(configuration: DetectorConfiguration) {
        configurations.append(configuration)
    }

    func stop() async {
        stopCount += 1
        continuation?.finish()
        continuation = nil
    }

    func emit(faces: Int, at time: TimeInterval) {
        continuation?.yield(.sample(DetectionSample(faceCount: faces, timestamp: time)))
    }

    func emit(faces: Int, from start: TimeInterval, to end: TimeInterval, every interval: TimeInterval = 0.25) {
        var time = start
        while time < end {
            emit(faces: faces, at: time)
            time += interval
        }
    }

    func fail(_ failure: DetectorFailure) {
        continuation?.yield(.failure(failure))
    }
}

@MainActor
final class PermissionBox {
    var status: AVAuthorizationStatus
    init(_ status: AVAuthorizationStatus) { self.status = status }
}

@MainActor
struct MonitoringCoordinatorTests {
    let detector = MockFaceDetector()
    let permissionStatus = PermissionBox(.authorized)
    let settings: SettingsStore
    let permission: CameraPermissionManager
    var power = PowerState()
    let coordinator: MonitoringCoordinator

    init() {
        let suite = "PresenceTests.\(UUID().uuidString)"
        settings = SettingsStore(defaults: UserDefaults(suiteName: suite)!)
        settings.value.absenceTimeout = 10
        settings.value.confirmationDuration = 2
        let box = permissionStatus
        permission = CameraPermissionManager(statusProvider: { box.status })
        coordinator = MonitoringCoordinator(provider: detector, settings: settings, permission: permission)
    }

    /// Lets the coordinator's stream-consuming task catch up.
    private func settle() async {
        for _ in 0..<2000 { await Task.yield() }
    }

    // MARK: Starting

    @Test func cameraStaysOffUntilMonitoringStarts() {
        #expect(detector.startCount == 0)
        #expect(coordinator.phase == .idle)
    }

    @Test func startTurnsTheCameraOnAndRecordsAnEvent() async {
        await coordinator.start()
        #expect(detector.isRunning)
        #expect(coordinator.phase == .running)
        #expect(coordinator.isRequested)
        #expect(coordinator.lastEvent?.kind == .monitoringStarted)
    }

    @Test func startingTwiceDoesNotOpenTheCameraTwice() async {
        await coordinator.start()
        await coordinator.start()
        #expect(detector.startCount == 1)
    }

    @Test func deniedPermissionNeverStartsTheCamera() async {
        permissionStatus.status = .denied
        permission.refresh()
        await coordinator.start()
        #expect(detector.startCount == 0)
        #expect(coordinator.phase == .failed(.permissionDenied))
    }

    @Test func restrictedPermissionIsReportedAsRestricted() async {
        permissionStatus.status = .restricted
        permission.refresh()
        await coordinator.start()
        #expect(coordinator.phase == .failed(.restricted))
    }

    @Test func missingCameraIsReported() async {
        detector.startFailure = .noCamera
        await coordinator.start()
        #expect(coordinator.phase == .failed(.noCamera))
    }

    @Test func cannotStartWithBothDetectionTypesOff() async {
        settings.value.presenceDetectionEnabled = false
        settings.value.additionalPersonDetectionEnabled = false
        await coordinator.start()
        #expect(detector.startCount == 0)
        #expect(!coordinator.canStart)
    }

    // MARK: Detection flow

    @Test func samplesDriveConfirmedStatesAndEvents() async {
        await coordinator.start()
        detector.emit(faces: 1, from: 0, to: 2.5)
        await settle()
        #expect(coordinator.condition == .present)
        #expect(coordinator.latestFaceCount == 1)

        detector.emit(faces: 2, from: 2.5, to: 5)
        await settle()
        #expect(coordinator.condition == .additionalPeople(count: 2))
        #expect(coordinator.lastEvent?.kind == .additionalPersonDetected)
        #expect(coordinator.lastEvent?.faceCount == 2)
    }

    @Test func eventHandlerReceivesEachEventOnce() async {
        var received: [PresenceEvent.Kind] = []
        coordinator.eventHandler = { received.append($0.kind) }
        await coordinator.start()
        detector.emit(faces: 1, from: 0, to: 30)
        await settle()
        #expect(received == [.monitoringStarted, .userDetected])
    }

    @Test func absenceTimeoutComesFromSettings() async {
        settings.value.absenceTimeout = 20
        await coordinator.start()
        detector.emit(faces: 1, from: 0, to: 3)
        detector.emit(faces: 0, from: 3, to: 18)
        await settle()
        #expect(coordinator.condition == .present)
        detector.emit(faces: 0, from: 18, to: 24)
        await settle()
        #expect(coordinator.condition == .away)
    }

    // MARK: Stopping

    @Test func stopReleasesTheCameraAndClearsReadings() async {
        await coordinator.start()
        detector.emit(faces: 1, from: 0, to: 3)
        await settle()
        await coordinator.stop()
        #expect(!detector.isRunning)
        #expect(detector.stopCount >= 1)
        #expect(coordinator.phase == .idle)
        #expect(coordinator.condition == .searching)
        #expect(coordinator.latestFaceCount == nil)
        #expect(coordinator.analysisRate == nil)
        #expect(coordinator.lastEvent?.kind == .monitoringStopped)
    }

    @Test func samplesAfterStopAreIgnored() async {
        await coordinator.start()
        await coordinator.stop()
        detector.emit(faces: 2, from: 0, to: 10)
        await settle()
        #expect(coordinator.condition == .searching)
        #expect(coordinator.latestFaceCount == nil)
    }

    @Test func turningOffBothDetectionTypesStopsMonitoring() async {
        await coordinator.start()
        settings.value.presenceDetectionEnabled = false
        await coordinator.settingsChanged(from: settings.value, to: settings.value)
        settings.value.additionalPersonDetectionEnabled = false
        await coordinator.settingsChanged(from: settings.value, to: settings.value)
        #expect(coordinator.phase == .idle)
        #expect(!detector.isRunning)
    }

    // MARK: Failures and recovery

    @Test func disconnectionReleasesTheCameraAndRecovers() async {
        await coordinator.start()
        detector.fail(.deviceDisconnected)
        await settle()
        #expect(coordinator.phase == .failed(.disconnected))
        #expect(!detector.isRunning)
        #expect(coordinator.recentEvents.contains { $0.kind == .cameraDisconnected })
        #expect(coordinator.isRequested)

        await coordinator.recoverIfNeeded()
        #expect(coordinator.phase == .running)
        #expect(detector.startCount == 2)
    }

    @Test func noRecoveryAfterTheUserStops() async {
        await coordinator.start()
        detector.fail(.deviceDisconnected)
        await settle()
        await coordinator.stop()
        await coordinator.recoverIfNeeded()
        #expect(detector.startCount == 1)
        #expect(coordinator.phase == .idle)
    }

    @Test func runtimeErrorsAreSurfaced() async {
        await coordinator.start()
        detector.fail(.runtimeError("Boom"))
        await settle()
        #expect(coordinator.phase == .failed(.failed("Boom")))
        #expect(!detector.isRunning)
    }

    @Test func permissionRevokedWhileRunningStopsTheCamera() async {
        await coordinator.start()
        permissionStatus.status = .denied
        permission.refresh()
        await coordinator.cameraPermissionChanged()
        #expect(!detector.isRunning)
        #expect(coordinator.phase == .failed(.permissionDenied))
        #expect(coordinator.recentEvents.contains { $0.kind == .cameraPermissionChanged })

        permissionStatus.status = .authorized
        permission.refresh()
        await coordinator.cameraPermissionChanged()
        #expect(coordinator.phase == .running)
    }

    @Test func sleepPausesAndWakeResumes() async {
        await coordinator.start()
        await coordinator.systemWillSleep()
        #expect(coordinator.phase == .paused)
        #expect(!detector.isRunning)
        await coordinator.systemDidWake()
        #expect(coordinator.phase == .running)
        #expect(detector.isRunning)
    }

    // MARK: Configuration

    @Test func analysisRateFollowsFrequencySetting() async {
        settings.value.frequency = .responsive
        await coordinator.start()
        #expect(detector.configurations.last?.analysisInterval == 1.0 / 6)
        #expect(coordinator.analysisRate == 6)
    }

    @Test func batteryHalvesTheRateWhenEnabled() {
        let onBattery = MonitoringCoordinator(
            provider: detector, settings: settings, permission: permission,
            powerState: { PowerState(isOnBattery: true) })
        settings.value.frequency = .balanced
        settings.value.reduceFrequencyOnBattery = true
        #expect(onBattery.detectorConfiguration().analysisInterval == 1.0 / 1.5)
        settings.value.reduceFrequencyOnBattery = false
        #expect(onBattery.detectorConfiguration().analysisInterval == 1.0 / 3)
    }

    @Test func lowPowerModeAlwaysHalvesTheRate() {
        let lowPower = MonitoringCoordinator(
            provider: detector, settings: settings, permission: permission,
            powerState: { PowerState(isLowPowerMode: true) })
        settings.value.reduceFrequencyOnBattery = false
        #expect(lowPower.detectorConfiguration().analysisInterval == 1.0 / 1.5)
    }

    @Test func changingSensitivityUpdatesTheRunningDetectorWithoutRestart() async {
        await coordinator.start()
        let old = settings.value
        settings.value.sensitivity = .high
        await coordinator.settingsChanged(from: old, to: settings.value)
        #expect(detector.startCount == 1)
        #expect(detector.configurations.last?.sensitivity == .high)
    }

    @Test func changingCameraRestartsCapture() async {
        await coordinator.start()
        let old = settings.value
        settings.value.selectedCameraID = "external-1"
        await coordinator.settingsChanged(from: old, to: settings.value)
        #expect(detector.startCount == 2)
        #expect(detector.configurations.last?.cameraID == "external-1")
        #expect(coordinator.phase == .running)
    }
}

@MainActor
struct AppModelPresenceStateTests {
    @Test func runningConditionsMapToDashboardStates() async {
        let detector = MockFaceDetector()
        let model = AppModel(
            settings: SettingsStore(defaults: UserDefaults(suiteName: "PresenceTests.\(UUID().uuidString)")!),
            cameraPermission: CameraPermissionManager(statusProvider: { .authorized }),
            notifications: NotificationPermissionManager(authorizer: .stub(.notDetermined)),
            detector: detector
        )
        await model.monitor.start()
        #expect(model.presenceState == .monitoring)
        #expect(model.isMonitoring)

        detector.emit(faces: 1, from: 0, to: 3)
        for _ in 0..<2000 { await Task.yield() }
        #expect(model.presenceState == .userPresent)

        await model.toggleMonitoring()
        #expect(!model.isMonitoring)
        #expect(model.presenceState != .userPresent)
    }
}
