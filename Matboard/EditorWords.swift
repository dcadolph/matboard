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
            case .ask: return "Continue"
            }
        }
    }

    /// AskIdentifier marks each button that shows the system prompt, for UI tests.
    static let askIdentifier = "photo-access"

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
            text = "Matboard can't show this set in your widgets until it can see your photos. Tap Continue, and your"
                + " \(device) will ask."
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

/// PlaceWords is what the app says about looking up place names.
enum PlaceWords {
    /// Note says what is sent for a place caption, or is nil when the caption shows no place.
    static func note(_ caption: CaptionMode, device: String = deviceName) -> String? {
        guard caption.showsPlace else { return nil }
        return "To find a place name, Matboard sends the photo's location to Apple. The photo stays on this \(device)."
    }
}

/// MissingWords is what the app says about photos in a set that it cannot find.
enum MissingWords {
    /// NoneFound stands in for the count of a set whose photos are all missing.
    static let noneFound = "No photos found"

    /// Some says how many photos are missing.
    static func some(_ count: Int) -> String {
        count == 1
            ? "1 photo in this set can't be found in Photos. It may have been deleted or hidden."
            : "\(count) photos in this set can't be found in Photos. They may have been deleted or hidden."
    }

    /// Remove is the button that takes the missing photos out of the set.
    static func remove(_ count: Int) -> String {
        count == 1 ? "Remove it from this set" : "Remove them from this set"
    }

    /// All says that every photo is missing, and what to do about it.
    static func all(device: String = deviceName) -> String {
        "Matboard can't find this set's photos in Photos. This can happen on a new \(device), or if the photos were"
            + " deleted or hidden. Pick the photos again to show this set in your widgets."
    }

    /// Count words how many photos a set has.
    static func count(_ count: Int) -> String { count == 1 ? "1 photo" : "\(count) photos" }
}

/// KeptWords is what the app says about copies Matboard keeps. iOS does not tell a hidden photo from a
/// deleted one while the Hidden album is locked, which it is by default, so no sentence claims to know.
enum KeptWords {
    /// Promise says under the Keep switch what keeping copies of a set's photos means. Hidden counts the
    /// ones marked hidden in the editor.
    static func promise(_ count: Int, hidden: Int) -> String {
        if hidden > 0, hidden >= count {
            return count == 1
                ? "Matboard keeps a smaller copy, sized for widgets. It won't show in widgets unless you unhide the"
                    + " photo in Photos. The copy isn't a backup, and deleting Matboard deletes it."
                : "Matboard keeps smaller copies, sized for widgets. They won't show in widgets unless you unhide the"
                    + " photos in Photos. The copies aren't backups, and deleting Matboard deletes them."
        }
        let marked = switch hidden {
        case 0: ""
        case 1: " The photo marked hidden above won't show unless you unhide it."
        default: " The photos marked hidden above won't show unless you unhide them."
        }
        return "Matboard keeps smaller copies, sized for widgets. They can still show in widgets if you delete or hide"
            + " the photos in Photos.\(marked) To stop showing one, remove it from this set. The copies aren't backups,"
            + " and deleting Matboard deletes them."
    }
    /// Storage says the same on the Storage page.
    static let storage = "Smaller copies, sized for widgets, from sets you asked Matboard to keep. They stay, and can"
        + " show in widgets, even if you delete or hide the photos in Photos. They aren't backups, and deleting Matboard"
        + " deletes them."

    /// OnlyHere explains photos that only Matboard still has. Whole is true with full access.
    static func onlyHere(_ count: Int, whole: Bool) -> String {
        guard !whole else {
            return count == 1
                ? "It may have been deleted or hidden in Photos."
                : "They may have been deleted or hidden in Photos."
        }
        return count == 1
            ? "Matboard can't see this in Photos. It may be deleted, hidden, or not shared with Matboard."
            : "Matboard can't see these in Photos. They may be deleted, hidden, or not shared with Matboard."
    }

    /// OnlyCopy warns that the copies of count photos may be the only ones.
    static func onlyCopy(_ count: Int) -> String {
        count == 1
            ? "If it was deleted there, and not just hidden, this is the only copy."
            : "If they were deleted there, and not just hidden, these are the only copies."
    }
}

/// HiddenWords is what the editor says about photos in a set that are hidden in Photos.
enum HiddenWords {
    /// ShowKept is the button that brings back the copy of a photo last seen hidden.
    static let showKept = "Show the kept copy"

    /// Square is what VoiceOver says for a hidden photo. Was is true when Photos no longer returns it.
    static func square(was: Bool) -> String { was ? "Was hidden in Photos" : "Hidden in Photos" }

    /// Line says how many of a set's photos are hidden and what that means for widgets, or is nil when
    /// none are. Was is true when Photos no longer returns one of them, so only the past is known.
    static func line(_ hidden: Int, of count: Int, was: Bool) -> String? {
        guard hidden > 0 else { return nil }
        if was {
            return hidden == 1
                ? "1 photo in this set was hidden in Photos, so widgets don't show it."
                : "\(hidden) photos in this set were hidden in Photos, so widgets don't show them."
        }
        guard hidden < count else {
            return count == 1
                ? "The photo in this set is hidden in Photos, so widgets can't show it."
                : "Every photo in this set is hidden in Photos, so widgets can't show it."
        }
        return some(hidden)
    }

    /// Some says how many photos are hidden, and that widgets leave them out.
    private static func some(_ count: Int) -> String {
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
