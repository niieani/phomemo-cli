import CoreBluetooth
import PhomemoCore

/// The TCC Bluetooth decision for the process that macOS holds responsible for this one:
/// the app bundle when running inside `Phomemo Printer.app`, otherwise whatever app
/// launched the command (Terminal, T3 Code, bun, …). Reading it never prompts.
public enum BluetoothAuthorization: String, Codable, Sendable {
    case allowed
    case denied
    case restricted
    case notDetermined = "not_determined"

    public static var current: BluetoothAuthorization {
        switch CBManager.authorization {
        case .allowedAlways: return .allowed
        case .denied: return .denied
        case .restricted: return .restricted
        case .notDetermined: return .notDetermined
        @unknown default: return .notDetermined
        }
    }

    /// Fails fast when macOS has already refused access.
    /// `subject` names who needs the grant, e.g. "Phomemo Printer".
    public static func requireNotDenied(subject: String) throws(PrintFailure) {
        switch current {
        case .allowed, .notDetermined:
            return
        case .denied:
            throw PrintFailure(
                .bluetoothPermissionDenied,
                "macOS denied Bluetooth access to \(subject). Allow it in System Settings → Privacy & Security → Bluetooth."
            )
        case .restricted:
            throw PrintFailure(.bluetoothPermissionDenied, "Bluetooth access is restricted on this Mac (device management policy).")
        }
    }
}
