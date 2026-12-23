import Darwin
import Foundation
import os
import Photos
import UIKit

/// PrepareError lists why a pool could not be prepared.
enum PrepareError: Error, Equatable {
    case missingAlbum
    case missingSet
    case noPhotos
}

/// Library reads photos for pools. The app and the widget both use it, the widget only for a
/// few small photos at a time.
enum Library {
    /// Log records failures without photo contents.
    private static let log = Logger(subsystem: "com.dcadolph.matboard", category: "library")

    /// Choose picks up to count new photos for a pool and updates its history. Day limits the
    /// pick to one On This Day day. Exclude holds photos the pool already has.
    static func choose(
        _ spec: PoolSpec, count: Int, day: Date?, history: inout History, exclude: Set<String>, store: Store,
        calendar: Calendar
    ) throws -> [PHAsset] {
        guard count > 0 else { return [] }
        let assets: PHFetchResult<PHAsset>
        if let day {
            let intervals = OnThisDay.intervals(for: day, yearsBack: OnThisDay.yearsBack, calendar: calendar)
            guard !intervals.isEmpty else { return [] }
            let options = fetchOptions(spec.filter)
            let range = NSCompoundPredicate(orPredicateWithSubpredicates: intervals.map {
                NSPredicate(format: "creationDate >= %@ AND creationDate < %@", $0.start as NSDate, $0.end as NSDate)
            })
            options.predicate = NSCompoundPredicate(
                andPredicateWithSubpredicates: [options.predicate, range].compactMap { $0 }
            )
            assets = PHAsset.fetchAssets(with: options)
        } else {
            assets = try fetch(spec, store: store)
        }
        let orientation = spec.source.kind == .handPicked ? .all : spec.filter.orientation
        var rng = SystemRandomNumberGenerator()
        let result = Selection.pick(
            count: assets.count,
            limit: count,
            order: spec.order,
            history: history,
            id: { assets.object(at: $0).localIdentifier },
            eligible: { position in
                let asset = assets.object(at: position)
                guard !exclude.contains(asset.localIdentifier) else { return false }
                switch orientation {
                case .all: return true
                case .landscape: return asset.pixelWidth > asset.pixelHeight
                case .portrait: return asset.pixelHeight > asset.pixelWidth
                }
            },
            rng: &rng
        )
        history = result.history
        return result.positions.map { assets.object(at: $0) }
    }

    /// Fetch returns the source's photos, newest first.
    static func fetch(_ spec: PoolSpec, store: Store) throws -> PHFetchResult<PHAsset> {
        switch spec.source.kind {
        case .library, .onThisDay:
            return PHAsset.fetchAssets(with: fetchOptions(spec.filter))
        case .album:
            let albums = PHAssetCollection.fetchAssetCollections(
                withLocalIdentifiers: [spec.source.collectionID], options: nil
            )
            guard let album = albums.firstObject else { throw PrepareError.missingAlbum }
            return PHAsset.fetchAssets(in: album, options: fetchOptions(spec.filter))
        case .handPicked:
            guard let set = try store.sets().first(where: { $0.id.uuidString == spec.source.collectionID }) else {
                throw PrepareError.missingSet
            }
            let options = PHFetchOptions()
            options.sortDescriptors = [NSSortDescriptor(key: "creationDate", ascending: false)]
            return PHAsset.fetchAssets(withLocalIdentifiers: set.items.map(\.assetID), options: options)
        }
    }

    /// FetchOptions builds the image-only, newest-first fetch for a filter. Hand-picked sets skip
    /// these filters, since the owner chose each photo.
    static func fetchOptions(_ filter: SourceFilter) -> PHFetchOptions {
        var parts = [NSPredicate(format: "mediaType == %d", PHAssetMediaType.image.rawValue)]
        if filter.skipScreenshots {
            parts.append(NSPredicate(
                format: "(mediaSubtypes & %d) == 0", PHAssetMediaSubtype.photoScreenshot.rawValue
            ))
        }
        if !filter.includeLivePhotos {
            parts.append(NSPredicate(format: "(mediaSubtypes & %d) == 0", PHAssetMediaSubtype.photoLive.rawValue))
        }
        let options = PHFetchOptions()
        options.predicate = NSCompoundPredicate(andPredicateWithSubpredicates: parts)
        options.sortDescriptors = [NSSortDescriptor(key: "creationDate", ascending: false)]
        return options
    }

    /// Present returns the identifiers among ids that the library still holds. A hidden photo
    /// counts as present only when keepHidden is true.
    static func present(_ ids: [String], keepHidden: Bool = false) -> Set<String> {
        guard !ids.isEmpty else { return [] }
        let options = PHFetchOptions()
        options.includeHiddenAssets = true
        var found = Set<String>()
        PHAsset.fetchAssets(withLocalIdentifiers: ids, options: options).enumerateObjects { asset, _, _ in
            if keepHidden || !asset.isHidden {
                found.insert(asset.localIdentifier)
            }
        }
        return found
    }

    /// PurgeGone removes from a pool every photo deleted from the library or hidden, deletes its
    /// prepared file, and returns how many it removed. It does nothing when the library cannot
    /// be read, or when no photo resolves and the library shows no photos at all, so a library
    /// that is briefly unavailable never empties a pool.
    static func purgeGone(_ key: String, store: Store) -> Int {
        let status = PHPhotoLibrary.authorizationStatus(for: .readWrite)
        guard status == .authorized || status == .limited,
              let manifest = try? store.manifest(key), !manifest.items.isEmpty
        else { return 0 }
        let ids = manifest.items.map(\.assetID)
        let found = present(ids)
        let gone = Set(ids).subtracting(found)
        guard !gone.isEmpty else { return 0 }
        if found.isEmpty {
            let probe = PHFetchOptions()
            probe.fetchLimit = 1
            guard PHAsset.fetchAssets(with: probe).count > 0 else { return 0 }
        }
        var removed: [String] = []
        try? store.withLock(key) {
            guard var current = try store.manifest(key) else { return }
            removed = current.items.filter { gone.contains($0.assetID) }.map(\.file)
            guard !removed.isEmpty else { return }
            current.items.removeAll { gone.contains($0.assetID) }
            try store.saveManifest(current)
        }
        removed.forEach { store.removeImage($0, key: key) }
        return removed.count
    }

    /// Asset returns the photo with a local identifier, or nil when it is gone.
    static func asset(_ id: String) -> PHAsset? {
        PHAsset.fetchAssets(withLocalIdentifiers: [id], options: nil).firstObject
    }

    /// FocusPoints returns the focus points the owner set for a hand-picked pool.
    static func focusPoints(_ spec: PoolSpec, store: Store) -> [String: FocusPoint] {
        guard spec.source.kind == .handPicked,
              let set = (try? store.sets())?.first(where: { $0.id.uuidString == spec.source.collectionID })
        else { return [:] }
        var points: [String: FocusPoint] = [:]
        for item in set.items {
            if let focus = item.focus { points[item.assetID] = focus }
        }
        return points
    }

    /// LoadImage asks Photos for the photo at a size that covers target. Network allows iCloud
    /// downloads; the widget leaves it off and skips photos not on the device.
    static func loadImage(_ asset: PHAsset, target: CGSize, network: Bool) async -> CGImage? {
        let options = PHImageRequestOptions()
        options.deliveryMode = .highQualityFormat
        options.isNetworkAccessAllowed = network
        options.resizeMode = .fast
        let image = await request(asset, target: target, options: options)
        guard let image else {
            log.notice("photo unavailable: skipping")
            return nil
        }
        return upright(image)
    }

    /// Request asks Photos for one image, and gives up at once when its task is canceled.
    private static func request(_ asset: PHAsset, target: CGSize, options: PHImageRequestOptions) async -> UIImage? {
        let pending = PendingImage()
        return await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                guard pending.start(continuation) else { return }
                pending.requested(PHImageManager.default().requestImage(
                    for: asset, targetSize: target, contentMode: .aspectFill, options: options
                ) { image, _ in
                    pending.finish(image)
                })
            }
        } onCancel: {
            pending.cancel()
        }
    }

    /// PlaceKey names a location in the place name cache, rounded to about a kilometer.
    static func placeKey(latitude: Double, longitude: Double) -> String {
        String(format: "%.2f,%.2f", latitude, longitude)
    }

    /// LoadLocal loads a photo using only what is on the device. When no full-quality copy is
    /// stored locally, as with iCloud's Optimize Storage, it falls back to the smaller copy Photos
    /// keeps for browsing. Full is false for that smaller copy.
    static func loadLocal(_ asset: PHAsset, target: CGSize) async -> (image: CGImage, full: Bool)? {
        if let image = await loadImage(asset, target: target, network: false) {
            return (image, true)
        }
        let options = PHImageRequestOptions()
        options.deliveryMode = .fastFormat
        options.isNetworkAccessAllowed = false
        options.resizeMode = .fast
        let image = await request(asset, target: target, options: options)
        guard let image, let pixels = upright(image) else { return nil }
        return (pixels, false)
    }

    /// Upright returns the image's pixels with its orientation applied.
    private static func upright(_ image: UIImage) -> CGImage? {
        if image.imageOrientation == .up, let pixels = image.cgImage { return pixels }
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let size = CGSize(width: image.size.width * image.scale, height: image.size.height * image.scale)
        return UIGraphicsImageRenderer(size: size, format: format).image { _ in
            image.draw(in: CGRect(origin: .zero, size: size))
        }.cgImage
    }

    /// Draw renders a photo with the look at target and encodes it for the pool.
    static func draw(_ source: CGImage, target: CGSize, look: Look, focusPoint: FocusPoint?) -> ImageFile.Encoded? {
        var focus: FocusArea?
        if look.fill == .fill, look.mat != .blurred {
            if let point = focusPoint {
                focus = FocusArea(subject: CGRect(x: point.x, y: point.y, width: 0, height: 0), keep: nil)
            } else {
                focus = Renderer.focusRect(in: source)
            }
        }
        let image = Renderer.render(source, target: target, look: look, focus: focus)
        guard let pixels = image.cgImage else { return nil }
        return ImageFile.encode(pixels)
    }

    /// Write saves an encoded image into a pool under a new name and returns the name.
    static func write(_ encoded: ImageFile.Encoded, key: String, store: Store) throws -> String {
        let directory = store.poolDirectory(key)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let file = "\(UUID().uuidString.prefix(12).lowercased()).\(encoded.fileExtension)"
        try encoded.data.write(to: directory.appendingPathComponent(file), options: .atomic)
        return file
    }
}

/// PendingImage is one image request that ends exactly once, with its image or by being canceled.
private final class PendingImage: @unchecked Sendable {
    /// Lock guards the fields below.
    private let lock = NSLock()
    /// Continuation waits for the image until the request ends.
    private var continuation: CheckedContinuation<UIImage?, Never>?
    /// RequestID is the request to cancel, once Photos has given one.
    private var requestID: PHImageRequestID?
    /// Canceled is true once the task was canceled.
    private var canceled = false

    /// Start takes the continuation, or ends it and returns false when already canceled.
    func start(_ continuation: CheckedContinuation<UIImage?, Never>) -> Bool {
        let begin = lock.withLock {
            if !canceled { self.continuation = continuation }
            return !canceled
        }
        if !begin { continuation.resume(returning: nil) }
        return begin
    }

    /// Requested records the request, canceling it when the task was canceled meanwhile.
    func requested(_ id: PHImageRequestID) {
        let stop = lock.withLock {
            requestID = id
            return canceled
        }
        if stop { PHImageManager.default().cancelImageRequest(id) }
    }

    /// Finish ends the request with its image. Only the first call counts.
    func finish(_ image: UIImage?) {
        let waiting = lock.withLock {
            defer { continuation = nil }
            return continuation
        }
        waiting?.resume(returning: image)
    }

    /// Cancel ends the request with no image and tells Photos to stop.
    func cancel() {
        let id = lock.withLock {
            canceled = true
            return requestID
        }
        if let id { PHImageManager.default().cancelImageRequest(id) }
        finish(nil)
    }
}

/// Memory reads this process's memory use, the number iOS holds a widget extension to.
enum Memory {
    /// Footprint returns the physical footprint in bytes, or zero when it cannot be read.
    static func footprint() -> Int {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<integer_t>.size)
        let result = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count)
            }
        }
        return result == KERN_SUCCESS ? Int(info.phys_footprint) : 0
    }
}
