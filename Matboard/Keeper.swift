import CoreGraphics
import Foundation
import os
import Photos

/// Keeper makes the copies a Kept set holds, so its photos stay after they are deleted from the
/// library. It runs only in the app, since a photo may have to come from iCloud. Every copy
/// starts provisional, and only a saved Kept set confirms it.
struct Keeper {
    /// LongEdge is the longest side of a kept copy in pixels.
    static let longEdge: CGFloat = 2048
    /// HEICQuality is the compression quality for kept copies.
    static let heicQuality = 0.8

    /// Original is a photo as read from the library.
    struct Original {
        /// Image is the upright photo, at least as large as the copy when the library has it.
        var image: CGImage
        /// Date is when the photo was taken.
        var date: Date?
        /// Latitude is where the photo was taken, when known.
        var latitude: Double?
        /// Longitude is where the photo was taken, when known.
        var longitude: Double?
    }

    /// Outcome is what one run did.
    struct Outcome: Equatable {
        /// Made holds the photos copied in this run, which a canceled editor deletes again.
        var made: Set<String> = []
        /// Failed holds the photos that could not be copied and are tried again later.
        var failed: Set<String> = []
    }

    /// Run is one entry in the kept log, for measurement.
    struct Run: Codable {
        /// Date is when the run ended.
        var date: Date
        /// Made counts copies made.
        var made: Int
        /// Failed counts photos that could not be copied.
        var failed: Int
        /// Copies counts every copy held.
        var copies: Int
        /// MedianBytes is the middle size of every copy held.
        var medianBytes: Int
    }

    /// Store is where copies are written.
    let store: Store
    /// Load reads a photo, or returns nil when it cannot be fetched now.
    let load: (String) async -> Original?

    /// Log records failures without photo contents.
    private static let log = Logger(subsystem: "com.dcadolph.matboard", category: "keep")

    /// Init makes a keeper that reads from the photo library unless load says otherwise.
    init(store: Store, load: @escaping (String) async -> Original? = Keeper.original) {
        self.store = store
        self.load = load
    }

    /// Keep copies each photo in ids that has no copy yet. Progress gets how many of ids are kept
    /// and how many there are. It stops early when its task is canceled, and the outcome still
    /// lists what was made.
    func keep(_ ids: [String], progress: (Int, Int) -> Void = { _, _ in }) async -> Outcome {
        var outcome = Outcome()
        do {
            let have = try store.kept()
            let places = (try? store.places()) ?? [:]
            var seen = Set<String>()
            let wanted = ids.filter { seen.insert($0).inserted }
            var kept = wanted.filter { have[$0] != nil }.count
            progress(kept, wanted.count)
            for id in wanted where have[id] == nil {
                if Task.isCancelled { break }
                let original = await load(id)
                if Task.isCancelled { break }
                guard let original, let copy = Self.copy(original, id: id, places: places) else {
                    outcome.failed.insert(id)
                    continue
                }
                do {
                    if try store.addKept(copy.photo, data: copy.data) { outcome.made.insert(id) }
                } catch {
                    outcome.failed.formUnion(wanted.filter { have[$0] == nil && !outcome.made.contains($0) })
                    throw error
                }
                kept += 1
                progress(kept, wanted.count)
            }
        } catch {
            if outcome == Outcome() { outcome.failed = Set(ids) }
            Self.log.error("keep failed: \(String(describing: error), privacy: .public)")
        }
        record(outcome)
        return outcome
    }

    /// KeepMissing copies every photo a saved Kept set still lacks, trying each one once, and
    /// confirms the copies. Sets saved while it runs are picked up too. Limit caps the photos
    /// tried, for background refresh, and a random order keeps failures from blocking the rest.
    @discardableResult
    func keepMissing(limit: Int? = nil) async -> Outcome {
        var total = Outcome()
        var tried = Set<String>()
        do {
            try store.confirmKept()
            while !Task.isCancelled {
                let have = Set(try store.kept().keys)
                let missing = PhotoSet.keptIDs(try store.sets()).subtracting(have).subtracting(tried)
                let batch = Array(missing.shuffled().prefix((limit ?? Int.max) - tried.count))
                guard !batch.isEmpty else { break }
                tried.formUnion(batch)
                let outcome = await keep(batch)
                total.made.formUnion(outcome.made)
                total.failed.formUnion(outcome.failed)
                try store.confirmKept()
            }
        } catch {
            Self.log.error("keep missing failed: \(String(describing: error), privacy: .public)")
        }
        return total
    }

    /// CleanUp treats an editor that was open when the app ended as canceled: it confirms copies
    /// saved sets use, then deletes the provisional ones left. Run it once at launch.
    func cleanUp() {
        do {
            try store.confirmKept()
            try store.dropProvisional()
        } catch {
            Self.log.error("kept cleanup failed: \(String(describing: error), privacy: .public)")
        }
    }

    /// Original reads a photo from the library, from iCloud when needed.
    static func original(_ id: String) async -> Original? {
        guard !TestSwitches.on(TestSwitches.failCopies), let asset = Library.asset(id) else { return nil }
        let target = size(width: asset.pixelWidth, height: asset.pixelHeight)
        guard let image = await Library.loadImage(asset, target: target, network: true) else { return nil }
        let coordinate = asset.location?.coordinate
        return Original(
            image: image, date: asset.creationDate, latitude: coordinate?.latitude, longitude: coordinate?.longitude
        )
    }

    /// Size fits a photo's pixels within LongEdge, never enlarging it.
    static func size(width: Int, height: Int) -> CGSize {
        let scale = min(1, longEdge / CGFloat(max(width, height, 1)))
        return CGSize(
            width: max(1, (CGFloat(width) * scale).rounded()), height: max(1, (CGFloat(height) * scale).rounded())
        )
    }

    /// Copy shrinks and encodes a photo. The place name comes only from names already looked up,
    /// so keeping a photo never sends its location anywhere.
    private static func copy(
        _ original: Original, id: String, places: [String: String]
    ) -> (photo: KeptPhoto, data: Data)? {
        guard let image = shrink(original.image), let encoded = ImageFile.encode(image, heicQuality: heicQuality)
        else { return nil }
        var place: String?
        if let latitude = original.latitude, let longitude = original.longitude {
            place = places[Library.placeKey(latitude: latitude, longitude: longitude)]
        }
        let photo = KeptPhoto(
            assetID: id, file: "\(UUID().uuidString.lowercased()).\(encoded.fileExtension)", date: original.date,
            latitude: original.latitude, longitude: original.longitude, place: place, width: image.width,
            height: image.height, provisional: true
        )
        return (photo, encoded.data)
    }

    /// Shrink returns the image within LongEdge, in its own colors where they can be drawn.
    private static func shrink(_ image: CGImage) -> CGImage? {
        let size = size(width: image.width, height: image.height)
        guard Int(size.width) < image.width || Int(size.height) < image.height else { return image }
        var space = CGColorSpace(name: CGColorSpace.sRGB)
        if let own = image.colorSpace, own.model == .rgb, own.supportsOutput { space = own }
        let opaque = [.none, .noneSkipFirst, .noneSkipLast].contains(image.alphaInfo)
        let alpha: CGImageAlphaInfo = opaque ? .noneSkipLast : .premultipliedLast
        guard let space, let context = CGContext(
            data: nil, width: Int(size.width), height: Int(size.height), bitsPerComponent: 8, bytesPerRow: 0,
            space: space, bitmapInfo: alpha.rawValue
        ) else { return nil }
        context.interpolationQuality = .high
        context.draw(image, in: CGRect(origin: .zero, size: size))
        return context.makeImage()
    }

    /// Record writes a run that did something to the kept log.
    private func record(_ outcome: Outcome) {
        guard outcome != Outcome(), let kept = try? store.kept() else { return }
        let sizes = kept.values.compactMap {
            try? store.keptURL($0).resourceValues(forKeys: [.fileSizeKey]).fileSize
        }.sorted()
        store.appendDiagnostic(
            Run(
                date: Date(), made: outcome.made.count, failed: outcome.failed.count, copies: kept.count,
                medianBytes: sizes.isEmpty ? 0 : sizes[sizes.count / 2]
            ),
            log: "kept"
        )
    }
}
