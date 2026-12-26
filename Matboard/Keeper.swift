import CoreGraphics
import Foundation
import os
import Photos

/// KeepFailure is why a photo could not be copied. The first that applies is the one to explain.
enum KeepFailure: Int, Error, Comparable {
    /// NoAccess means Matboard may not see the photo.
    case noAccess
    /// NoSpace means the device is full.
    case noSpace
    /// ICloud means the photo is in iCloud and could not be downloaded.
    case iCloud
    /// Other is anything else.
    case other

    static func < (left: KeepFailure, right: KeepFailure) -> Bool { left.rawValue < right.rawValue }

    /// Init finds the reason behind an error from loading a photo or saving its copy.
    init(_ error: Error) {
        if let failure = error as? KeepFailure {
            self = failure
        } else if case StoreError.full = error {
            self = .noSpace
        } else {
            self = .other
        }
    }
}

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
        /// Failed holds the photos that could not be copied, and why. They are tried again later.
        var failed: [String: KeepFailure] = [:]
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
    /// Load reads a photo, or throws a KeepFailure when it cannot be fetched now.
    let load: (String) async throws -> Original
    /// Gone returns the photos known to be deleted, which no run tries or counts.
    let gone: ([String]) -> Set<String>

    /// Log records failures without photo contents.
    private static let log = Logger(subsystem: "com.dcadolph.matboard", category: "keep")

    /// Init makes a keeper that reads from the photo library.
    init(store: Store) {
        self.init(store: store, gone: Keeper.deleted, load: Keeper.original)
    }

    /// Init makes a keeper that reads photos with load.
    init(
        store: Store, gone: @escaping ([String]) -> Set<String> = { _ in [] },
        load: @escaping (String) async throws -> Original
    ) {
        self.store = store
        self.gone = gone
        self.load = load
    }

    /// Deleted returns the photos the library no longer has. Only full access can tell.
    static func deleted(_ ids: [String]) -> Set<String> {
        PhotoAccess.whole ? Set(ids).subtracting(Library.present(ids, keepHidden: true)) : []
    }

    /// Keep copies each photo in ids that has no copy yet. Copied gets each photo once its copy is
    /// listed. Progress gets how many of ids are kept and how many there are. It stops early when its
    /// task is canceled, and the outcome still lists what was made.
    func keep(
        _ ids: [String], copied: (String) -> Void = { _ in }, progress: (Int, Int) -> Void = { _, _ in }
    ) async -> Outcome {
        var outcome = Outcome()
        do {
            let have = try store.kept()
            let places = (try? store.places()) ?? [:]
            var seen = Set<String>()
            let gone = self.gone(ids.filter { have[$0] == nil })
            let wanted = ids.filter { !gone.contains($0) && seen.insert($0).inserted }
            var kept = wanted.filter { have[$0] != nil }.count
            progress(kept, wanted.count)
            for id in wanted where have[id] == nil {
                if Task.isCancelled { break }
                let made: Result<(photo: KeptPhoto, data: Data), KeepFailure>
                do {
                    made = .success(try Self.copy(try await load(id), id: id, places: places))
                } catch {
                    made = .failure(KeepFailure(error))
                }
                if Task.isCancelled { break }
                guard case .success(let copy) = made else {
                    if case .failure(let failure) = made { outcome.failed[id] = failure }
                    continue
                }
                do {
                    if try store.addKept(copy.photo, data: copy.data) {
                        outcome.made.insert(id)
                        copied(id)
                    }
                } catch {
                    for id in wanted where have[id] == nil && !outcome.made.contains(id) && outcome.failed[id] == nil {
                        outcome.failed[id] = KeepFailure(error)
                    }
                    throw error
                }
                kept += 1
                progress(kept, wanted.count)
            }
        } catch {
            if outcome == Outcome() {
                outcome.failed = Dictionary(ids.map { ($0, KeepFailure(error)) }) { first, _ in first }
            }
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
                total.failed.merge(outcome.failed) { $1 }
                try store.confirmKept()
            }
        } catch {
            Self.log.error("keep missing failed: \(String(describing: error), privacy: .public)")
        }
        return total
    }

    /// CleanUp treats an editor that was open when the app ended as canceled: it confirms copies
    /// saved sets use, then deletes the provisional ones left. It deletes nothing while the saved
    /// sets or presets cannot be read. Run it once at launch.
    func cleanUp() {
        do {
            _ = try store.presets()
            try store.confirmKept()
            try store.dropProvisional()
        } catch {
            Self.log.error("kept cleanup failed: \(String(describing: error), privacy: .public)")
        }
    }

    /// Original reads a photo from the library, from iCloud when needed.
    static func original(_ id: String) async throws -> Original {
        if TestSwitches.on(TestSwitches.failCopies) { throw KeepFailure.other }
        if TestSwitches.on(TestSwitches.failCloud) { throw KeepFailure.iCloud }
        if TestSwitches.on(TestSwitches.slowCopies) {
            await Task.detached { try? await Task.sleep(for: .seconds(60)) }.value
        }
        guard let asset = Library.asset(id) else {
            // With limited access a photo that is not shared looks the same as a deleted one.
            throw PhotoAccess.whole ? KeepFailure.other : .noAccess
        }
        let target = size(width: asset.pixelWidth, height: asset.pixelHeight)
        let answer = await Library.loadAnswer(asset, target: target, network: true)
        guard let image = answer.image else { throw answer.cloud ? KeepFailure.iCloud : .other }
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
    ) throws -> (photo: KeptPhoto, data: Data) {
        guard let image = shrink(original.image), let encoded = ImageFile.encode(image, heicQuality: heicQuality)
        else { throw KeepFailure.other }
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
        return ImageFile.redraw(image, size: size)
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
