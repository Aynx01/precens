import AVFoundation
import Observation

struct CameraDevice: Identifiable, Hashable, Sendable {
    let id: String
    let name: String
    let isBuiltIn: Bool
}

/// Lists the video cameras attached to this Mac and keeps the list current as
/// cameras connect and disconnect. Listing devices does not turn any camera on.
@MainActor
@Observable
final class CameraCatalog {
    private(set) var devices: [CameraDevice] = []

    /// Called when a camera is connected or disconnected.
    @ObservationIgnored var onDevicesChanged: (@MainActor () -> Void)?
    @ObservationIgnored private var observers: [NSObjectProtocol] = []

    init() {
        refresh()
        let center = NotificationCenter.default
        for name in [AVCaptureDevice.wasConnectedNotification, AVCaptureDevice.wasDisconnectedNotification] {
            let token = center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.refresh() }
            }
            observers.append(token)
        }
    }

    func refresh() {
        let discovery = AVCaptureDevice.DiscoverySession(
            deviceTypes: [.builtInWideAngleCamera, .external, .continuityCamera],
            mediaType: .video,
            position: .unspecified
        )
        let found = discovery.devices.map {
            CameraDevice(id: $0.uniqueID, name: $0.localizedName, isBuiltIn: $0.deviceType == .builtInWideAngleCamera)
        }
        guard found != devices else { return }
        devices = found
        onDevicesChanged?()
    }

    /// The camera used when the user hasn't picked one: the built-in camera, else the first found.
    var automaticDevice: CameraDevice? {
        devices.first(where: \.isBuiltIn) ?? devices.first
    }

    /// The camera that monitoring would use for a given selection, if it is connected.
    func resolvedDevice(for selectedID: String?) -> CameraDevice? {
        guard let selectedID else { return automaticDevice }
        return devices.first { $0.id == selectedID }
    }
}
