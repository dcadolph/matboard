import CoreLocation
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

/// Preparer fills pools: it reads the photo library, renders each chosen photo at the widget's
/// size, and writes the pool for the widget. It runs only while the app is open.
final class Preparer {
    /// Store is where pools are written.
    let store: Store
    /// Calendar decides days and rotation slots.
    let calendar: Calendar
    /// Screen is the screen size in points, used to size prepared photos.
    let screen: CGSize
    /// Scale is the screen's pixels per point.
    let scale: CGFloat
    /// IsPad selects iPad widget sizes.
    let isPad: Bool

    /// Log records preparation failures without photo contents.
    private static let log = Logger(subsystem: "com.dcadolph.matboard", category: "prepare")
    /// Geocoder turns photo locations into place names on the device.
    private let geocoder = CLGeocoder()
    /// GeocodingStopped is set once the geocoder refuses, so one run stops asking.
    private var geocodingStopped = false

    /// Init makes a preparer for the given screen.
    init(store: Store, calendar: Calendar, screen: CGSize, scale: CGFloat, isPad: Bool) {
        self.store = store
        self.calendar = calendar
        self.screen = screen
        self.scale = scale
        self.isPad = isPad
    }

    /// NeedsRefill reports whether a pool is missing, used up, or out of date.
    func needsRefill(_ spec: PoolSpec, now: Date) -> Bool {
        let key = spec.key
        guard let manifest = try? store.manifest(key), !manifest.items.isEmpty else { return true }
        if spec.source.kind == .onThisDay {
            let wanted = OnThisDay.dayKey(now, calendar: calendar)
            let covered = Set(manifest.items.compactMap(\.dayKey))
            let soon = calendar.date(byAdding: .day, value: 2, to: now).map { OnThisDay.dayKey($0, calendar: calendar) }
            return !covered.contains(wanted) || (soon.map { !covered.contains($0) } ?? false)
                || calendar.dateComponents([.day], from: manifest.createdAt, to: now).day ?? 0 >= 5
        }
        let offset = (try? store.state(key))?.offset ?? 0
        let used = Schedule.progress(
            now: now, rotation: spec.rotation, offset: offset, startSlot: manifest.startSlot, calendar: calendar
        )
        return used * 4 >= manifest.items.count * 3
    }

    /// Prepare fills one pool, reporting progress after each photo.
    func prepare(_ spec: PoolSpec, now: Date, progress: @escaping (Int, Int) -> Void) async throws {
        let key = spec.key
        let target = WidgetMetrics.pixelSize(for: spec.family, screen: screen, scale: scale, isPad: isPad)
        var history = (try? store.history(key)) ?? .empty
        let chosen = try choose(spec, now: now, history: &history)
        guard !chosen.isEmpty else { throw PrepareError.noPhotos }
        let focusPoints = handPickedFocus(spec)
        let generation = Int(now.timeIntervalSince1970)
        let directory = store.poolDirectory(key)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        var places = (try? store.places()) ?? [:]
        var items: [PoolItem] = []
        for (number, pick) in chosen.enumerated() {
            progress(number, chosen.count)
            guard let source = await loadImage(pick.asset, target: target) else { continue }
            var focus: FocusArea?
            if spec.look.fill == .fill, spec.look.mat != .blurred {
                if let point = focusPoints[pick.asset.localIdentifier] {
                    focus = FocusArea(subject: CGRect(x: point.x, y: point.y, width: 0, height: 0), keep: nil)
                } else {
                    focus = Renderer.focusRect(in: source)
                }
            }
            let image = Renderer.render(source, target: target, look: spec.look, focus: focus)
            guard let data = image.jpegData(compressionQuality: 0.85) else { continue }
            let file = "g\(generation)-\(number).jpg"
            try data.write(to: directory.appendingPathComponent(file), options: .atomic)
            var place: String?
            if spec.look.caption.showsPlace, let location = pick.asset.location {
                place = await placeName(for: location, cache: &places)
            }
            items.append(PoolItem(
                assetID: pick.asset.localIdentifier, file: file, date: pick.asset.creationDate,
                place: place, dayKey: pick.dayKey
            ))
        }
        progress(chosen.count, chosen.count)
        guard !items.isEmpty else { throw PrepareError.noPhotos }
        let offset = (try? store.state(key))?.offset ?? 0
        let startSlot = Schedule.slot(at: now, rotation: spec.rotation, calendar: calendar) + offset
        try store.saveManifest(PoolManifest(key: key, spec: spec, createdAt: now, startSlot: startSlot, items: items))
        try store.saveHistory(history, key)
        if spec.look.caption.showsPlace {
            try? store.savePlaces(places)
        }
    }

    /// Pick is one chosen photo and, for On This Day, the day it belongs to.
    struct Pick {
        /// Asset is the chosen photo.
        var asset: PHAsset
        /// DayKey is the month and day it was chosen for.
        var dayKey: String?
    }

    /// Choose selects the photos for a pool and updates its history.
    func choose(_ spec: PoolSpec, now: Date, history: inout History) throws -> [Pick] {
        var rng = SystemRandomNumberGenerator()
        if spec.source.kind == .onThisDay {
            var picks: [Pick] = []
            let perDay = (Selection.cap + OnThisDay.daysAhead - 1) / OnThisDay.daysAhead
            for ahead in 0..<OnThisDay.daysAhead {
                guard let day = calendar.date(byAdding: .day, value: ahead, to: now) else { continue }
                let intervals = OnThisDay.intervals(for: day, yearsBack: OnThisDay.yearsBack, calendar: calendar)
                guard !intervals.isEmpty else { continue }
                let options = fetchOptions(spec.filter)
                let range = NSCompoundPredicate(orPredicateWithSubpredicates: intervals.map {
                    NSPredicate(format: "creationDate >= %@ AND creationDate < %@", $0.start as NSDate, $0.end as NSDate)
                })
                options.predicate = NSCompoundPredicate(andPredicateWithSubpredicates: [options.predicate, range].compactMap { $0 })
                let assets = PHAsset.fetchAssets(with: options)
                let result = pick(assets, spec: spec, limit: perDay, history: history, rng: &rng)
                history = result.history
                let key = OnThisDay.dayKey(day, calendar: calendar)
                picks += result.assets.map { Pick(asset: $0, dayKey: key) }
            }
            return picks
        }
        let assets = try fetch(spec)
        let result = pick(assets, spec: spec, limit: Selection.cap, history: history, rng: &rng)
        history = result.history
        return result.assets.map { Pick(asset: $0, dayKey: nil) }
    }

    /// Pick runs Selection over a fetch result.
    private func pick<R: RandomNumberGenerator>(
        _ assets: PHFetchResult<PHAsset>, spec: PoolSpec, limit: Int, history: History, rng: inout R
    ) -> (assets: [PHAsset], history: History) {
        let orientation = spec.source.kind == .handPicked ? .all : spec.filter.orientation
        let result = Selection.pick(
            count: assets.count,
            limit: limit,
            order: spec.order,
            history: history,
            id: { assets.object(at: $0).localIdentifier },
            eligible: { position in
                let asset = assets.object(at: position)
                switch orientation {
                case .all: return true
                case .landscape: return asset.pixelWidth > asset.pixelHeight
                case .portrait: return asset.pixelHeight > asset.pixelWidth
                }
            },
            rng: &rng
        )
        return (result.positions.map { assets.object(at: $0) }, result.history)
    }

    /// Fetch returns the source's photos, newest first.
    func fetch(_ spec: PoolSpec) throws -> PHFetchResult<PHAsset> {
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
    func fetchOptions(_ filter: SourceFilter) -> PHFetchOptions {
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

    /// HandPickedFocus returns the focus points the owner set for a hand-picked pool.
    private func handPickedFocus(_ spec: PoolSpec) -> [String: FocusPoint] {
        guard spec.source.kind == .handPicked,
              let set = (try? store.sets())?.first(where: { $0.id.uuidString == spec.source.collectionID })
        else { return [:] }
        var points: [String: FocusPoint] = [:]
        for item in set.items {
            if let focus = item.focus {
                points[item.assetID] = focus
            }
        }
        return points
    }

    /// LoadImage asks Photos for the photo at a size that covers target, iCloud included.
    private func loadImage(_ asset: PHAsset, target: CGSize) async -> CGImage? {
        let options = PHImageRequestOptions()
        options.deliveryMode = .highQualityFormat
        options.isNetworkAccessAllowed = true
        options.resizeMode = .fast
        let image: UIImage? = await withCheckedContinuation { continuation in
            PHImageManager.default().requestImage(
                for: asset, targetSize: target, contentMode: .aspectFill, options: options
            ) { image, _ in
                continuation.resume(returning: image)
            }
        }
        guard let image else {
            Self.log.notice("photo unavailable: skipping")
            return nil
        }
        return upright(image)
    }

    /// Upright returns the image's pixels with its orientation applied.
    private func upright(_ image: UIImage) -> CGImage? {
        if image.imageOrientation == .up, let pixels = image.cgImage { return pixels }
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let size = CGSize(width: image.size.width * image.scale, height: image.size.height * image.scale)
        return UIGraphicsImageRenderer(size: size, format: format).image { _ in
            image.draw(in: CGRect(origin: .zero, size: size))
        }.cgImage
    }

    /// PlaceName returns a short place name for a location, from the cache when it can.
    private func placeName(for location: CLLocation, cache: inout [String: String]) async -> String? {
        let key = String(format: "%.2f,%.2f", location.coordinate.latitude, location.coordinate.longitude)
        if let known = cache[key] { return known }
        guard !geocodingStopped else { return nil }
        do {
            let marks = try await geocoder.reverseGeocodeLocation(location)
            guard let mark = marks.first else { return nil }
            let name = [mark.locality ?? mark.name, mark.administrativeArea ?? mark.country]
                .compactMap { $0 }
                .joined(separator: ", ")
            cache[key] = name
            return name
        } catch {
            geocodingStopped = true
            Self.log.notice("geocoding stopped for this run: \(error.localizedDescription, privacy: .public)")
            return nil
        }
    }
}
