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

    /// OpenPhoto opens a photo full screen as if tapped on a widget, from a pool made for it.
    static let openPhoto = "--open-photo"
    /// FailPhotos makes every full-size photo fail to load, as when iCloud cannot be reached.
    static let failPhotos = "--fail-photos"
    /// SlowPhotos makes every full-size photo take 12 seconds longer.
    static let slowPhotos = "--slow-photos"

    /// On reports whether the app was launched with a switch.
    static func on(_ name: String) -> Bool {
        #if DEBUG
        return ProcessInfo.processInfo.arguments.contains(name)
        #else
        return false
        #endif
    }

    /// ViewerStore returns the store the full-screen photo reads: the app's, or the openPhoto switch's own.
    static func viewerStore(_ store: Store) -> Store {
        #if DEBUG
        return on(openPhoto) ? poolStore : store
        #else
        return store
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

    /// PoolStore is a store apart from the app's, for the pool the openPhoto switch makes.
    private static let poolStore = Store(
        root: FileManager.default.temporaryDirectory.appendingPathComponent("open-photo", isDirectory: true)
    )

    /// MakePool draws up to four photos of the library as a widget would, with a photo only Matboard has in
    /// second place, and returns the link that opens the first one. It returns nil without the openPhoto
    /// switch or a library to draw from.
    static func makePool() async -> URL? {
        guard on(openPhoto) else { return nil }
        let look = Look.standard, size = CGSize(width: 600, height: 600)
        var spec = PoolSpec(
            source: Source(kind: .library, collectionID: ""),
            filter: SourceFilter(includeLivePhotos: true, skipScreenshots: false, orientation: .all),
            order: .newestFirst, rotation: .manual, look: look, shape: .square
        )
        guard let photos = try? Library.fetch(spec, store: poolStore),
              let id = UUID(uuidString: "00000000-0000-0000-0000-000000000001")
        else { return nil }
        spec.source = Source(kind: .handPicked, collectionID: id.uuidString)
        var items: [PoolItem] = []
        for photo in (0..<min(4, photos.count)).map(photos.photo) {
            guard let asset = Library.asset(photo.id),
                  let image = await Library.loadImage(asset, target: size, network: false),
                  let drawn = Library.draw(image, target: size, look: look, focusPoint: nil),
                  let file = try? Library.write(drawn, key: spec.key, store: poolStore)
            else { continue }
            items.append(PoolItem(
                assetID: photo.id, file: file, date: photo.date, place: nil, dayKey: nil, stamp: "", bytes: drawn.data.count
            ))
        }
        guard let first = items.first, let light = lightPhoto(spec, size: size) else { return nil }
        items.insert(light, at: 1)
        let members = items.map { SetItem(assetID: $0.assetID, focus: nil) }
        try? poolStore.saveSets([PhotoSet(id: id, name: "Test", items: members, keep: true)])
        try? poolStore.saveManifest(
            PoolManifest(key: spec.key, spec: spec, createdAt: Date(), startSlot: 0, items: items)
        )
        try? FileManager.default.removeItem(at: poolStore.root.appendingPathComponent("state"))
        return Links.photo(poolKey: spec.key, assetID: first.assetID, start: 0)
    }

    /// LightPhoto keeps a mostly white picture that Photos does not have, and prepares it for a pool.
    private static func lightPhoto(_ spec: PoolSpec, size: CGSize) -> PoolItem? {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let whole = CGSize(width: 900, height: 1600)
        let image = UIGraphicsImageRenderer(size: whole, format: format).image { context in
            UIColor(white: 0.97, alpha: 1).setFill()
            context.fill(CGRect(origin: .zero, size: whole))
            UIColor.systemOrange.setFill()
            context.cgContext.fillEllipse(in: CGRect(x: 300, y: 650, width: 300, height: 300))
        }
        guard let data = image.pngData(), let pixels = image.cgImage,
              let drawn = Library.draw(pixels, target: size, look: spec.look, focusPoint: nil),
              let file = try? Library.write(drawn, key: spec.key, store: poolStore)
        else { return nil }
        let copy = KeptPhoto(
            assetID: "light", file: "light.png", date: nil, latitude: nil, longitude: nil, place: nil,
            width: Int(whole.width), height: Int(whole.height), provisional: false
        )
        guard (try? poolStore.addKept(copy, data: data)) != nil else { return nil }
        return PoolItem(
            assetID: copy.assetID, file: file, date: nil, place: nil, dayKey: nil, stamp: "", bytes: drawn.data.count
        )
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
