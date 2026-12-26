import Photos
import SwiftUI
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

/// MissingWords is what the app says about photos in a set that it cannot find.
enum MissingWords {
    /// NoneFound stands in for the count of a set whose photos are all missing.
    static let noneFound = "No photos found"

    /// Some says how many photos are missing.
    static func some(_ count: Int) -> String {
        count == 1
            ? "1 photo in this set can't be found in Photos. It may have been deleted."
            : "\(count) photos in this set can't be found in Photos. They may have been deleted."
    }

    /// Remove is the button that takes the missing photos out of the set.
    static func remove(_ count: Int) -> String {
        count == 1 ? "Remove it from this set" : "Remove them from this set"
    }

    /// All says that every photo is missing, and what to do about it.
    static func all(device: String = deviceName) -> String {
        "Matboard can't find this set's photos in Photos. This can happen on a new \(device), or if the photos were"
            + " deleted. Pick the photos again to show this set in your widgets."
    }

    /// Count words how many photos a set has.
    static func count(_ count: Int) -> String { count == 1 ? "1 photo" : "\(count) photos" }
}

/// HiddenWords is what the editor says about photos in a set that are hidden in Photos.
enum HiddenWords {
    /// Some says how many photos are hidden, and that widgets leave them out.
    static func some(_ count: Int) -> String {
        count == 1
            ? "1 photo in this set is hidden in Photos, so widgets don't show it."
            : "\(count) photos in this set are hidden in Photos, so widgets don't show them."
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

/// Problem is an alert about something that did not work.
struct Problem: Equatable {
    /// Kind is what could not be saved or deleted.
    enum Kind: String {
        case set
        case preset

        /// File is the name of the settings file that holds them all.
        var file: String { return self == .set ? "sets" : "presets" }
    }

    /// Title says what did not happen.
    var title: String
    /// Message says why, when known, and what to do.
    var message: String

    /// Unreadable says the saved sets or presets could not be read at launch.
    static let unreadable = Problem(
        title: "Matboard couldn't read your sets and presets", message: "Close Matboard and open it again."
    )

    /// NotStartedOver says a damaged list could not be replaced.
    static let notStartedOver = Problem(
        title: "Matboard couldn't start over", message: "Something went wrong. Try again."
    )

    /// Damaged says a saved list cannot be opened, and what starting over does. Kept is true when
    /// kept copies would go into a new set.
    static func damaged(_ kind: Kind, kept: Bool) -> Problem {
        var message = "Matboard can't open it. You can start over with an empty list and make your \(kind.file) again."
        switch kind {
        case .set:
            message += " Your photos in Photos aren't affected. Widgets that show a set will need a new one."
            if kept { message += " Photos Matboard kept will be in a set called \(AppModel.keptPhotosName)." }
        case .preset:
            message += " Your sets and photos aren't affected."
                + " Widgets that use a preset will use their own settings until you choose a new one."
        }
        return Problem(title: "Matboard's list of \(kind.file) is damaged", message: message)
    }

    /// NotSaved words a failed Save.
    static func notSaved(_ kind: Kind, _ error: Error, device: String = deviceName) -> Problem {
        var message = "Something went wrong. Tap Save to try again."
        if case StoreError.full = error {
            message = "There isn't enough space on this \(device). Free up some space, then tap Save again."
        }
        return Problem(title: "This \(kind.rawValue) wasn't saved", message: message)
    }

    /// NotDeleted words a failed delete.
    static func notDeleted(_ kind: Kind) -> Problem {
        Problem(title: "This \(kind.rawValue) wasn't deleted", message: "Something went wrong. Try again.")
    }
}

extension View {
    /// ProblemAlert shows a problem with an OK button, which clears it.
    func problemAlert(_ problem: Binding<Problem?>) -> some View {
        alert(
            problem.wrappedValue?.title ?? "",
            isPresented: Binding(get: { problem.wrappedValue != nil }, set: { if !$0 { problem.wrappedValue = nil } }),
            presenting: problem.wrappedValue
        ) { _ in
            Button("OK", role: .cancel) {}
        } message: { Text($0.message) }
    }
}

/// DamagedList takes the place of a list that cannot be opened, with a way to start over.
struct DamagedList: View {
    @EnvironmentObject private var model: AppModel
    /// Kind is what the list holds.
    var kind: Problem.Kind

    var body: some View {
        Section {
            Text("Matboard's list of \(kind.file) is damaged.")
            Button("Start over") { model.askToStartOver(kind) }
        }
    }
}

/// DeviceName is what the owner calls this device.
var deviceName: String { UIDevice.current.userInterfaceIdiom == .pad ? "iPad" : "iPhone" }
