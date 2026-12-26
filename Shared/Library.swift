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

    /// Choose picks up to count photos for a pool, best first, and the used photos to forget if one that
    /// was used before is taken. Day limits the pick to one On This Day day. Exclude holds photos the pool
    /// already has. A day's photos come one from each year before a second from any, counting the ones held,
    /// by year.
    static func choose(
        _ spec: PoolSpec, count: Int, day: Date?, history: History, exclude: Set<String>, held: [Int: Int] = [:],
        store: Store, calendar: Calendar
    ) throws -> (photos: [Chosen], forget: Set<String>) {
        guard count > 0 else { return ([], []) }
        let source: Candidates
        if let day {
            let intervals = OnThisDay.intervals(for: day, yearsBack: OnThisDay.yearsBack, calendar: calendar)
            guard !intervals.isEmpty else { return ([], []) }
            let options = fetchOptions(spec.filter)
            let range = NSCompoundPredicate(orPredicateWithSubpredicates: intervals.map {
                NSPredicate(format: "creationDate >= %@ AND creationDate < %@", $0.start as NSDate, $0.end as NSDate)
            })
            options.predicate = NSCompoundPredicate(
                andPredicateWithSubpredicates: [options.predicate, range].compactMap { $0 }
            )
            source = Candidates(PhotoAccess.assets(options))
        } else {
            source = try fetch(spec, store: store)
        }
        let orientation = spec.source.kind == .handPicked ? .all : spec.filter.orientation
        var rng = SystemRandomNumberGenerator()
        let result = Selection.pick(
            count: source.count,
            limit: day == nil ? count : source.count,
            order: spec.order,
            shown: history.shown,
            id: { source.photo($0).id },
            eligible: { position in
                let photo = source.photo(position)
                guard !exclude.contains(photo.id) else { return false }
                switch orientation {
                case .all: return true
                case .landscape: return photo.width > photo.height
                case .portrait: return photo.height > photo.width
                }
            },
            rng: &rng
        )
        let photos = result.positions.enumerated().map { index, position in
            let photo = source.photo(position)
            var fresh = false
            if spec.order == .newestFirst, day == nil, let date = photo.date, let newest = history.newest {
                fresh = date > newest
            }
            return Chosen(photo: photo, again: index >= result.renewed, fresh: fresh)
        }
        guard day != nil else { return (photos, result.forget) }
        var years = held
        let turns = [photos.prefix(result.renewed), photos.dropFirst(result.renewed)].flatMap { part -> [Chosen] in
            let part = Array(part)
            let taken = part.map { $0.photo.date.map { calendar.component(.year, from: $0) } ?? 0 }
            defer { for year in taken { years[year, default: 0] += 1 } }
            return OnThisDay.spread(taken, held: years).map { part[$0] }
        }
        return (Array(turns.prefix(count)), result.forget)
    }

    /// Fetch returns the source's photos, newest first.
    static func fetch(_ spec: PoolSpec, store: Store) throws -> Candidates {
        switch spec.source.kind {
        case .library, .onThisDay:
            return Candidates(PhotoAccess.assets(fetchOptions(spec.filter)))
        case .album:
            guard let album = PhotoAccess.album(spec.source.collectionID) else { throw PrepareError.missingAlbum }
            return Candidates(PhotoAccess.assets(in: album, fetchOptions(spec.filter)))
        case .handPicked:
            guard let set = try store.sets().first(where: { $0.id.uuidString == spec.source.collectionID }) else {
                throw PrepareError.missingSet
            }
            return Candidates(try photos(set, store: store))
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
        Set(found(ids).filter { keepHidden || !$0.value }.keys)
    }

    /// Found returns the photos among ids that the library holds, and whether each is hidden.
    static func found(_ ids: [String]) -> [String: Bool] {
        guard !ids.isEmpty else { return [:] }
        let options = PHFetchOptions()
        options.includeHiddenAssets = true
        var found: [String: Bool] = [:]
        PhotoAccess.assets(ids: ids, options).enumerateObjects { asset, _, _ in
            found[asset.localIdentifier] = isHidden(asset)
        }
        return found
    }

    #if DEBUG
    /// AlsoHidden holds photos that tests treat as hidden. A photo hidden for real cannot stand in: by
    /// default iOS locks the Hidden album and then tells apps nothing about the photos in it.
    nonisolated(unsafe) static var alsoHidden: Set<String> = []
    #endif

    /// IsHidden reports whether the owner hid a photo in Photos.
    static func isHidden(_ asset: PHAsset) -> Bool {
        #if DEBUG
        if alsoHidden.contains(asset.localIdentifier) { return true }
        #endif
        return asset.isHidden
    }

    /// Unhidden returns ids in order without the photos hidden in Photos, or last seen hidden there. It
    /// returns none when what was seen cannot be read.
    static func unhidden(_ ids: [String], store: Store) -> [String] {
        guard let hidden = try? look(ids, store: store).hidden else { return [] }
        return ids.filter { !hidden.contains($0) }
    }

    /// Outside returns the photos among ids that the library has and a pool's album does not. It is empty for
    /// other sources, and when the album itself is missing.
    private static func outside(_ spec: PoolSpec, among ids: [String]) -> Set<String> {
        guard spec.source.kind == .album, !ids.isEmpty, let album = PhotoAccess.album(spec.source.collectionID)
        else { return [] }
        let options = PHFetchOptions()
        options.predicate = NSPredicate(format: "localIdentifier IN %@", ids)
        var outside = Set(ids)
        PhotoAccess.assets(in: album, options).enumerateObjects { asset, _, _ in outside.remove(asset.localIdentifier) }
        return outside
    }

    /// PurgeGone removes from a pool every photo deleted from the library, hidden, or taken out of the pool's
    /// album, deletes its prepared file, and returns how many it removed. It takes no photo for deleted when the library
    /// cannot be read, or when no photo resolves and the library shows no photos at all, so a library
    /// that is briefly unavailable never empties a pool. Photos with a kept copy stay unless hidden.
    static func purgeGone(
        _ key: String, store: Store, now: Date = Date(), calendar: Calendar = .current
    ) -> Int {
        guard let manifest = try? store.manifest(key), !manifest.items.isEmpty,
              let copies = try? copies(manifest.spec, store: store)
        else { return 0 }
        let ids = manifest.items.map(\.assetID).filter { copies[$0] == nil }
        guard let (found, hidden) = try? look(ids, store: store) else { return 0 }
        var gone = hidden
        let absent = Set(ids).subtracting(found.keys)
        if PhotoAccess.readable, !absent.isEmpty {
            let probe = PHFetchOptions()
            probe.fetchLimit = 1
            if !found.isEmpty || PhotoAccess.assets(probe).count > 0 { gone.formUnion(absent) }
        }
        gone.formUnion(outside(manifest.spec, among: found.keys.filter { !hidden.contains($0) }))
        guard !gone.isEmpty else { return 0 }
        var removed = 0
        let saved = try? store.change(key, now: now, calendar: calendar) { pool in
            removed = pool.items.count
            pool.items.removeAll { gone.contains($0.assetID) }
            removed -= pool.items.count
        }
        return saved == nil ? 0 : removed
    }

    /// Asset returns the photo with a local identifier, or nil when it is gone or may not be read.
    static func asset(_ id: String) -> PHAsset? {
        PhotoAccess.assets(ids: [id]).firstObject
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
        await loadAnswer(asset, target: target, network: network).image
    }

    /// LoadAnswer is LoadImage that also reports whether iCloud was the reason for no image.
    static func loadAnswer(
        _ asset: PHAsset, target: CGSize, network: Bool
    ) async -> (image: CGImage?, cloud: Bool) {
        let options = PHImageRequestOptions()
        options.deliveryMode = .highQualityFormat
        options.isNetworkAccessAllowed = network
        options.resizeMode = .fast
        let answer = await request(asset, target: target, options: options)
        guard let image = answer.image else {
            log.notice("photo unavailable: skipping")
            return (nil, answer.cloud)
        }
        return (upright(image), false)
    }

    /// NeedsCloud reports whether Photos gave no image because the photo is in iCloud and could not
    /// be downloaded.
    static func needsCloud(_ info: [AnyHashable: Any]?) -> Bool {
        if info?[PHImageResultIsInCloudKey] as? Bool == true { return true }
        guard let error = info?[PHImageErrorKey] as? NSError, error.domain == PHPhotosErrorDomain else { return false }
        return [PHPhotosError.networkError, .networkAccessRequired].map(\.rawValue).contains(error.code)
    }

    /// Request asks Photos for one image, and gives up at once when its task is canceled.
    static func request(
        _ asset: PHAsset, target: CGSize, mode: PHImageContentMode = .aspectFill, options: PHImageRequestOptions
    ) async -> (image: UIImage?, cloud: Bool) {
        let pending = PendingImage()
        return await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                guard pending.start(continuation) else { return }
                pending.requested(PHImageManager.default().requestImage(
                    for: asset, targetSize: target, contentMode: mode, options: options
                ) { image, info in
                    pending.finish((image, image == nil && needsCloud(info)))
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
        let answer = await request(asset, target: target, options: options)
        guard let image = answer.image, let pixels = upright(image) else { return nil }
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

    /// Draw renders a photo with the look at target and encodes it for the pool. A photo whose filter fails
    /// is drawn without it and marked unfinished.
    static func draw(
        _ source: CGImage, target: CGSize, look: Look, focusPoint: FocusPoint?,
        filter: (PhotoFilter, CGImage) -> CGImage? = Renderer.applyFilter
    ) -> ImageFile.Encoded? {
        var focus: FocusArea?
        if look.crops {
            if let point = focusPoint {
                focus = FocusArea(subject: CGRect(x: point.x, y: point.y, width: 0, height: 0), keep: nil)
            } else {
                focus = Renderer.focusRect(in: source)
            }
        }
        let filtered = look.filter == .original ? source : filter(look.filter, source)
        var plain = look
        plain.filter = .original
        let image = Renderer.render(filtered ?? source, target: target, look: plain, focus: focus)
        guard let pixels = image.cgImage, var encoded = ImageFile.encode(pixels) else { return nil }
        encoded.finished = filtered != nil
        return encoded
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
    /// Answer is the image, or none and whether iCloud was the reason.
    typealias Answer = (image: UIImage?, cloud: Bool)

    /// Lock guards the fields below.
    private let lock = NSLock()
    /// Continuation waits for the image until the request ends.
    private var continuation: CheckedContinuation<Answer, Never>?
    /// RequestID is the request to cancel, once Photos has given one.
    private var requestID: PHImageRequestID?
    /// Canceled is true once the task was canceled.
    private var canceled = false

    /// Start takes the continuation, or ends it and returns false when already canceled.
    func start(_ continuation: CheckedContinuation<Answer, Never>) -> Bool {
        let begin = lock.withLock {
            if !canceled { self.continuation = continuation }
            return !canceled
        }
        if !begin { continuation.resume(returning: (nil, false)) }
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

    /// Finish ends the request with its answer. Only the first call counts.
    func finish(_ answer: Answer) {
        let waiting = lock.withLock {
            defer { continuation = nil }
            return continuation
        }
        waiting?.resume(returning: answer)
    }

    /// Cancel ends the request with no image and tells Photos to stop.
    func cancel() {
        let id = lock.withLock {
            canceled = true
            return requestID
        }
        if let id { PHImageManager.default().cancelImageRequest(id) }
        finish((nil, false))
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
