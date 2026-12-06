import Foundation
import LocalAuthentication

/// Confirms that the Mac's owner is present using the system's own prompt
/// (Touch ID, Apple Watch, or the account password). Presence never sees the
/// password or fingerprint: macOS only reports success or failure.
@MainActor
protocol UserAuthenticating: AnyObject {
    /// False when the Mac has no password, Touch ID or Watch set up to check against.
    var isAvailable: Bool { get }
    func authenticate(reason: String) async -> Bool
}

@MainActor
final class SystemAuthenticator: UserAuthenticating {
    var isAvailable: Bool {
        var error: NSError?
        return LAContext().canEvaluatePolicy(.deviceOwnerAuthentication, error: &error)
    }

    func authenticate(reason: String) async -> Bool {
        let context = LAContext()
        do {
            return try await context.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: reason)
        } catch let error as LAError where error.code == .passcodeNotSet {
            // The Mac no longer has a password at all: nothing to check against, and
            // refusing would leave the owner stuck behind their own cover.
            return true
        } catch {
            return false
        }
    }
}
