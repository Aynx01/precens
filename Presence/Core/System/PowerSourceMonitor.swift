import Foundation
import IOKit.ps
import Observation

struct PowerState: Sendable, Equatable {
    var isOnBattery = false
    var isLowPowerMode = false

    /// Whether monitoring should analyse fewer frames to save energy.
    func shouldReduceWork(reduceOnBattery: Bool) -> Bool {
        isLowPowerMode || (reduceOnBattery && isOnBattery)
    }
}

/// Watches the power source and Low Power Mode through system notifications (no polling).
@MainActor
@Observable
final class PowerSourceMonitor {
    private(set) var state = PowerState()

    @ObservationIgnored var onChange: (@MainActor () -> Void)?
    @ObservationIgnored private var runLoopSource: CFRunLoopSource?
    @ObservationIgnored private var lowPowerObserver: NSObjectProtocol?

    init() {
        refresh()
        let context = Unmanaged.passUnretained(self).toOpaque()
        if let source = IOPSNotificationCreateRunLoopSource({ context in
            guard let context else { return }
            let monitor = Unmanaged<PowerSourceMonitor>.fromOpaque(context).takeUnretainedValue()
            MainActor.assumeIsolated { monitor.refresh() }
        }, context)?.takeRetainedValue() {
            CFRunLoopAddSource(CFRunLoopGetMain(), source, .defaultMode)
            runLoopSource = source
        }
        lowPowerObserver = NotificationCenter.default.addObserver(
            forName: .NSProcessInfoPowerStateDidChange, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.refresh() }
        }
    }

    func refresh() {
        let snapshot = IOPSCopyPowerSourcesInfo()?.takeRetainedValue()
        let providing = snapshot.flatMap { IOPSGetProvidingPowerSourceType($0)?.takeUnretainedValue() } as String?
        let next = PowerState(
            isOnBattery: providing == "Battery Power",
            isLowPowerMode: ProcessInfo.processInfo.isLowPowerModeEnabled
        )
        guard next != state else { return }
        state = next
        onChange?()
    }
}
