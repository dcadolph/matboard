import Photos
import UIKit

/// AccessCard is what the set editor says while Matboard cannot see any photos.
struct AccessCard: Equatable {
    /// Action is what the card's button does.
    enum Action: Equatable {
        /// OpenSettings opens Matboard's page in Settings.
        case openSettings
        /// Ask shows the system prompt.
        case ask

        /// Title is the button's label.
        var title: String {
            switch self {
            case .openSettings: return "Open Settings"
            case .ask: return "Allow Photos"
            }
        }
    }

    /// Text is the reason and what to do about it.
    var text: String
    /// Action is the button, or nil when the owner cannot change the access.
    var action: Action?

    /// Init words the card for a status, or returns nil when Matboard can read photos.
    init?(_ status: PHAuthorizationStatus, device: String = deviceName) {
        switch status {
        case .authorized, .limited:
            return nil
        case .notDetermined:
            text = "Matboard hasn't asked to see your photos yet. Allow access to show this set in your widgets."
            action = .ask
        case .restricted:
            text = "Photo access is turned off by a restriction on this \(device), so widgets can't show this set."
        default:
            text = "Matboard can't see your photos. Turn on access in Settings to show this set in your widgets."
            action = .openSettings
        }
    }

    /// Picked stands in for the photos Matboard cannot show.
    static func picked(_ count: Int) -> String {
        count == 1
            ? "1 photo picked. Matboard can't show it yet."
            : "\(count) photos picked. Matboard can't show them yet."
    }
}

/// KeepLine is the line under the Keep switch: how copying is going, or what is kept and why the
/// rest is not.
enum KeepLine {
    /// Text words the line. Failure is why photos are missing, when known.
    static func text(
        kept: Int, total: Int, bytes: Int, progress: (done: Int, total: Int)?, failure: KeepFailure?,
        device: String = deviceName
    ) -> String {
        if let progress { return "Keeping \(progress.done) of \(progress.total)" }
        if kept >= total { return "\(kept == 1 ? "1 photo" : "\(kept) photos") kept, \(byteText(bytes))" }
        let rest = kept > 0 ? "the rest" : total == 1 ? "this photo" : "them"
        let why = reason(failure ?? .other, rest: rest, device: device)
        return kept == 0 ? "No photos kept yet. \(why)" : "\(kept) of \(total) photos kept, \(byteText(bytes)). \(why)"
    }

    /// Reason says why photos are not kept. Rest names those photos.
    private static func reason(_ failure: KeepFailure, rest: String, device: String) -> String {
        switch failure {
        case .noAccess: return "Matboard needs photo access for \(rest)."
        case .noSpace: return "There isn't enough space on this \(device)."
        case .iCloud: return "Matboard will try \(rest) again when it can reach iCloud."
        case .other: return "Matboard will try \(rest) again the next time you open it."
        }
    }
}

/// DeviceName is what the owner calls this device.
var deviceName: String { UIDevice.current.userInterfaceIdiom == .pad ? "iPad" : "iPhone" }
