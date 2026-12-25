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
    /// AskEarly asks about space as soon as anything is kept, instead of past 1 GB.
    static let askEarly = "--ask-early"

    /// FailSaves makes every save of a set or preset fail as on a full disk.
    static let failSaves = "--fail-saves"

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
        }
        if on(addPhoto) {
            Task { await savePhoto(CGSize(width: 4032, height: 3024)) }
        }
        if on(addLargePhoto) {
            Task { await savePhoto(CGSize(width: 8064, height: 6048)) }
        }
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
