import Photos
import UIKit

/// TestSwitches are launch arguments that UI tests use to reach states that are slow or impossible
/// to reach by hand. Released builds ignore all of them.
enum TestSwitches {
    /// ResetSets removes every set and kept copy, so each test starts clean.
    static let resetSets = "--reset-sets"
    /// AddPhoto saves one plain orange photo, taken now, that a test may delete.
    static let addPhoto = "--add-photo"
    /// FailCopies makes every copy fail, as when a photo in iCloud cannot be fetched.
    static let failCopies = "--fail-copies"
    /// AskEarly asks about space as soon as anything is kept, instead of past 1 GB.
    static let askEarly = "--ask-early"

    /// On reports whether the app was launched with a switch.
    static func on(_ name: String) -> Bool {
        #if DEBUG
        return ProcessInfo.processInfo.arguments.contains(name)
        #else
        return false
        #endif
    }

    #if DEBUG
    /// Apply does what the launch switches ask for before the app starts.
    static func apply(_ store: Store) {
        if on(resetSets) {
            try? store.saveSets([])
            try? store.removeKept(Set(((try? store.kept()) ?? [:]).keys))
        }
        if on(addPhoto) {
            Task { await savePhoto() }
        }
    }

    /// SavePhoto saves the orange photo once photo access is granted.
    private static func savePhoto() async {
        while PHPhotoLibrary.authorizationStatus(for: .readWrite) != .authorized {
            try? await Task.sleep(for: .milliseconds(200))
        }
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let size = CGSize(width: 3000, height: 3000)
        let image = UIGraphicsImageRenderer(size: size, format: format).image { context in
            UIColor(red: 1, green: 0.5, blue: 0, alpha: 1).setFill()
            context.fill(CGRect(origin: .zero, size: size))
        }
        try? await PHPhotoLibrary.shared().performChanges {
            PHAssetChangeRequest.creationRequestForAsset(from: image).creationDate = Date()
        }
    }
    #endif
}
