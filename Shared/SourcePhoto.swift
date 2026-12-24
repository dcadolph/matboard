import CoreGraphics
import CoreLocation
import Foundation
import ImageIO
import Photos

/// SourcePhoto is a photo a pool can be drawn from: one in the photo library, or Matboard's own
/// copy of a photo in a Kept set.
enum SourcePhoto {
    /// Asset is a photo in the library.
    case asset(PHAsset)
    /// Kept is a copy Matboard holds, which never needs the library.
    case kept(KeptPhoto)

    /// ID is the photo's local identifier, whether or not the library still has it.
    var id: String {
        switch self {
        case .asset(let asset): return asset.localIdentifier
        case .kept(let photo): return photo.assetID
        }
    }

    /// Date is when the photo was taken.
    var date: Date? {
        switch self {
        case .asset(let asset): return asset.creationDate
        case .kept(let photo): return photo.date
        }
    }

    /// Location is where the photo was taken, when known.
    var location: CLLocation? {
        switch self {
        case .asset(let asset): return asset.location
        case .kept(let photo):
            guard let latitude = photo.latitude, let longitude = photo.longitude else { return nil }
            return CLLocation(latitude: latitude, longitude: longitude)
        }
    }

    /// Place is the place name saved with a kept copy.
    var place: String? {
        guard case .kept(let photo) = self else { return nil }
        return photo.place
    }

    /// Width is the photo's width in pixels.
    var width: Int {
        switch self {
        case .asset(let asset): return asset.pixelWidth
        case .kept(let photo): return photo.width
        }
    }

    /// Height is the photo's height in pixels.
    var height: Int {
        switch self {
        case .asset(let asset): return asset.pixelHeight
        case .kept(let photo): return photo.height
        }
    }
}

/// Candidates are the photos of a source, newest first, read one at a time so a whole library is
/// never loaded at once.
struct Candidates {
    /// Count is how many photos there are.
    var count: Int
    /// Photo returns the photo at a position.
    var photo: (Int) -> SourcePhoto

    /// Init wraps photos fetched from the library.
    init(_ assets: PHFetchResult<PHAsset>) {
        count = assets.count
        photo = { .asset(assets.object(at: $0)) }
    }

    /// Init sorts photos newest first, with undated ones last.
    init(_ photos: [SourcePhoto]) {
        let sorted = photos.sorted {
            let (left, right) = ($0.date ?? .distantPast, $1.date ?? .distantPast)
            return left == right ? $0.id < $1.id : left > right
        }
        count = sorted.count
        photo = { sorted[$0] }
    }
}

extension Library {
    /// Readable reports whether Matboard may read any photos from the library.
    static var readable: Bool {
        let status = PHPhotoLibrary.authorizationStatus(for: .readWrite)
        return status == .authorized || status == .limited
    }

    /// Whole reports whether Matboard sees the whole library, so a photo it cannot find is deleted.
    static var whole: Bool { PHPhotoLibrary.authorizationStatus(for: .readWrite) == .authorized }

    /// Copies returns the kept copies a pool draws from, by asset identifier. It is empty for
    /// anything but a Kept set, and throws when the copies cannot be listed.
    static func copies(_ spec: PoolSpec, store: Store) throws -> [String: KeptPhoto] {
        guard spec.source.kind == .handPicked,
              let set = try store.sets().first(where: { $0.id.uuidString == spec.source.collectionID })
        else { return [:] }
        return try copies(set, store: store)
    }

    /// Copies returns the kept copies of a Kept set's photos, and none for a Live set.
    static func copies(_ set: PhotoSet, store: Store) throws -> [String: KeptPhoto] {
        guard set.isKept else { return [:] }
        let members = Set(set.items.map(\.assetID))
        return try store.kept().filter { members.contains($0.key) }
    }

    /// Available returns the photos of a set Matboard can still show, from its own copies or the
    /// library. It is nil when a Kept set's copies cannot be listed, so no photo is taken for gone.
    static func available(_ set: PhotoSet, keepHidden: Bool = false, store: Store) -> Set<String>? {
        guard let copies = try? copies(set, store: store) else { return nil }
        let rest = set.items.map(\.assetID).filter { copies[$0] == nil }
        return Set(copies.keys).union(readable ? present(rest, keepHidden: keepHidden) : [])
    }

    /// Photos returns a set's photos: the kept copy where there is one, and the library's photo
    /// otherwise.
    static func photos(_ set: PhotoSet, store: Store) throws -> [SourcePhoto] {
        let copies = try copies(set, store: store)
        var photos = copies.values.map { SourcePhoto.kept($0) }
        let rest = set.items.map(\.assetID).filter { copies[$0] == nil }
        if !rest.isEmpty, readable {
            PHAsset.fetchAssets(withLocalIdentifiers: rest, options: nil).enumerateObjects { asset, _, _ in
                photos.append(.asset(asset))
            }
        }
        return photos
    }

    /// Photo returns one photo of a pool again, to draw it once more, or nil when it is gone.
    static func photo(_ id: String, spec: PoolSpec, store: Store) -> SourcePhoto? {
        guard let copies = try? copies(spec, store: store) else { return nil }
        if let copy = copies[id] { return .kept(copy) }
        return readable ? asset(id).map { .asset($0) } : nil
    }

    /// Load reads a photo at a size that covers target, from iCloud when needed.
    static func load(_ photo: SourcePhoto, target: CGSize, store: Store) async -> CGImage? {
        switch photo {
        case .asset(let asset): return await loadImage(asset, target: target, network: true)
        case .kept(let copy): return loadKept(copy, target: target, store: store)
        }
    }

    /// LoadLocal reads a photo using only what is on the device. Full is false for the smaller
    /// copy Photos keeps for browsing.
    static func loadLocal(
        _ photo: SourcePhoto, target: CGSize, store: Store
    ) async -> (image: CGImage, full: Bool)? {
        switch photo {
        case .asset(let asset): return await loadLocal(asset, target: target)
        case .kept(let copy): return loadKept(copy, target: target, store: store).map { ($0, true) }
        }
    }

    /// LoadKept reads a kept copy no larger than it takes to cover target, which holds down the
    /// widget's memory.
    static func loadKept(_ photo: KeptPhoto, target: CGSize, store: Store) -> CGImage? {
        guard let source = CGImageSourceCreateWithURL(store.keptURL(photo) as CFURL, nil) else { return nil }
        let (width, height) = (CGFloat(max(photo.width, 1)), CGFloat(max(photo.height, 1)))
        let scale = min(1, max(target.width / width, target.height / height))
        let options = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: Int((max(width, height) * scale).rounded(.up)),
        ] as [CFString: Any] as CFDictionary
        guard let small = CGImageSourceCreateThumbnailAtIndex(source, 0, options) else { return nil }
        // Cropping the image as ImageIO returns it cuts from the full-size copy behind it.
        return ImageFile.redraw(small, size: CGSize(width: small.width, height: small.height))
    }
}
