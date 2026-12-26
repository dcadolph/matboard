import Photos
import UIKit

/// TestSwitches are launch arguments that UI tests use to reach states that are slow or impossible
/// to reach by hand. Released builds ignore all of them.
enum TestSwitches {
    /// ResetSets removes every set and kept copy, so each test starts clean.
    static let resetSets = "--reset-sets"
    /// AddPhoto saves one detailed 12 megapixel photo with an orange band across its middle, taken
    /// now, that a test may delete.
    static let addPhoto = "--add-photo"
    /// AddLargePhoto saves the same photo at 48 megapixels.
    static let addLargePhoto = "--add-large-photo"
    /// FailCopies makes every copy fail for no known reason.
    static let failCopies = "--fail-copies"
    /// FailCloud makes every copy fail as when a photo in iCloud cannot be fetched.
    static let failCloud = "--fail-cloud"
    /// SlowCopies makes every copy take a minute and ignore being canceled, as a slow download does.
    static let slowCopies = "--slow-copies"
    /// AskEarly asks about space as soon as anything is kept, instead of past 1 GB.
    static let askEarly = "--ask-early"

    /// FailSaves makes every save of a set or preset fail as on a full disk.
    static let failSaves = "--fail-saves"
    /// MissSome adds two photos that do not exist to every set.
    static let missSome = "--miss-some"
    /// MissAll puts photos that do not exist in place of every set's own.
    static let missAll = "--miss-all"
    /// BreakSets damages the saved list of sets.
    static let breakSets = "--break-sets"
    /// BreakPresets damages the saved list of presets.
    static let breakPresets = "--break-presets"

    /// HideOne makes the first photo of the first set count as hidden in Photos.
    static let hideOne = "--hide-one"

    /// LockOne makes Photos stop returning the first photo of the first set, as when it is hidden and the
    /// Hidden album is locked.
    static let lockOne = "--lock-one"

    /// PlusSteps shows the steps for adding a widget on iOS 17.
    static let plusSteps = "--plus-steps"

    /// NoWidgets makes the Home Screen count as having no widgets.
    static let noWidgets = "--no-widgets"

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
            store.dropDraft()
            try? store.removeKept(Set(((try? store.kept()) ?? [:]).keys))
            try? store.forgetHidden()
        }
        if on(missSome) || on(missAll) { losePhotos(store, all: on(missAll)) }
        for (argument, kind) in [(breakSets, Problem.Kind.set), (breakPresets, .preset)] where on(argument) {
            try? store.save("broken", "config/\(kind.file).json")
        }
        if on(hideOne), let id = (try? store.sets())?.first?.items.first?.assetID { Library.alsoHidden = [id] }
        if on(lockOne), let id = (try? store.sets())?.first?.items.first?.assetID { PhotoAccess.alsoGone = [id] }
        if on(addPhoto) {
            Task { await savePhoto(CGSize(width: 4032, height: 3024)) }
        }
        if on(addLargePhoto) {
            Task { await savePhoto(CGSize(width: 8064, height: 6048)) }
        }
    }

    /// LosePhotos adds two photos that do not exist to every set, in place of all others or in front.
    private static func losePhotos(_ store: Store, all: Bool) {
        guard var sets = try? store.sets() else { return }
        for index in sets.indices {
            let gone = (1...2).map { SetItem(assetID: "gone-\($0)", focus: nil) }
            sets[index].items = gone + (all ? [] : sets[index].items)
        }
        try? store.saveSets(sets)
    }

    /// SavePhoto saves the test photo once photo access is granted.
    private static func savePhoto(_ size: CGSize) async {
        while !PhotoAccess.whole {
            try? await Task.sleep(for: .milliseconds(200))
        }
        guard let noise = noise(side: 512) else { return }
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let image = UIGraphicsImageRenderer(size: size, format: format).image { context in
            // Coarse shapes under fine grain are about as hard to compress as a busy photo.
            UIImage(cgImage: noise, scale: 1 / 16, orientation: .up).drawAsPattern(in: CGRect(origin: .zero, size: size))
            context.cgContext.setAlpha(0.25)
            UIImage(cgImage: noise).drawAsPattern(in: CGRect(origin: .zero, size: size))
            context.cgContext.setAlpha(1)
            UIColor(red: 1, green: 0.5, blue: 0, alpha: 1).setFill()
            context.fill(CGRect(x: 0, y: size.height * 0.375, width: size.width, height: size.height / 4))
        }
        try? await PHPhotoLibrary.shared().performChanges {
            PHAssetChangeRequest.creationRequestForAsset(from: image).creationDate = Date()
        }
    }

    /// Noise returns a square of random colors.
    private static func noise(side: Int) -> CGImage? {
        let bytes = Data((0..<side * side * 4).map { _ in UInt8.random(in: 0...255) })
        guard let provider = CGDataProvider(data: bytes as CFData) else { return nil }
        return CGImage(
            width: side, height: side, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: side * 4,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue), provider: provider,
            decode: nil, shouldInterpolate: true, intent: .defaultIntent
        )
    }
    #endif
}
