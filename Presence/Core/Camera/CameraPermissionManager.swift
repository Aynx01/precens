import AppKit
import AVFoundation
import Observation

enum CameraPermission: Sendable, Equatable {
    case notDetermined, authorized, denied, restricted

    init(_ status: AVAuthorizationStatus) {
        switch status {
        case .authorized: self = .authorized
        case .notDetermined: self = .notDetermined
        case .restricted: self = .restricted
        case .denied: self = .denied
        @unknown default: self = .denied
        }
    }
}

/// Reads and requests camera authorisation through the system (TCC) flow.
/// Requesting permission never starts the camera.
@MainActor
@Observable
final class CameraPermissionManager {
    private(set) var permission: CameraPermission

    @ObservationIgnored private let statusProvider: @MainActor () -> AVAuthorizationStatus

    init(statusProvider: @escaping @MainActor () -> AVAuthorizationStatus = { AVCaptureDevice.authorizationStatus(for: .video) }) {
        self.statusProvider = statusProvider
        permission = CameraPermission(statusProvider())
    }

    func refresh() {
        let current = CameraPermission(statusProvider())
        if current != permission { permission = current }
    }

    /// Shows the system prompt if the user hasn't decided yet. Returns the resulting permission.
    @discardableResult
    func requestAccess() async -> CameraPermission {
        if permission == .notDetermined {
            _ = await AVCaptureDevice.requestAccess(for: .video)
        }
        refresh()
        return permission
    }

    func openSystemSettings() {
        guard let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Camera") else { return }
        NSWorkspace.shared.open(url)
    }
}
