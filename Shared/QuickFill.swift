import Foundation
import Photos

/// QuickFill lets a widget prepare a few photos itself when its pool is empty, so a new widget
/// shows a photo without the app being opened.
enum QuickFill {
    /// PerCall is the most photos one timeline call prepares.
    static let perCall = 3
    /// MemoryLimit stops preparing once the extension's footprint passes it.
    static let memoryLimit = 20_000_000

    /// Run is one quick fill, written to the extension log for measurement.
    struct Run: Codable {
        /// Date is when the run started.
        var date: Date
        /// Family is the widget size.
        var family: Family
        /// Readable is false when the extension could not read the photo library.
        var readable: Bool
        /// Photos counts photos prepared.
        var photos: Int
        /// StartBytes is the footprint before preparing.
        var startBytes: Int
        /// PeakBytes is the largest footprint seen after each photo.
        var peakBytes: Int
        /// Smaller counts photos drawn from the smaller browsing copy, for want of a full one.
        var smaller: Int
        /// SmallestSide is the shortest side in pixels of any source photo used, or zero.
        var smallestSide: Int
        /// Milliseconds is how long the run took.
        var milliseconds: Int
        /// Result says how the run ended.
        var result: String
    }

    /// Fill prepares up to PerCall photos into an empty pool and reports whether the pool now
    /// has photos. Place names are left out, so photos with a place caption are marked for the
    /// app to draw again, and so are photos drawn from the smaller browsing copy.
    static func fill(
        _ spec: PoolSpec, family: Family, target: CGSize, store: Store, now: Date, calendar: Calendar
    ) async -> Bool {
        let key = spec.key
        let started = Date()
        var run = Run(
            date: now, family: family, readable: true, photos: 0, startBytes: Memory.footprint(), peakBytes: 0,
            smaller: 0, smallestSide: 0, milliseconds: 0, result: "ok"
        )
        defer {
            run.milliseconds = Int(Date().timeIntervalSince(started) * 1000)
            store.appendDiagnostic(run, log: "extension")
        }
        run.peakBytes = run.startBytes
        let status = PHPhotoLibrary.authorizationStatus(for: .readWrite)
        guard status == .authorized || status == .limited else {
            run.readable = false
            run.result = "no library access in the widget: status \(status.rawValue)"
            return false
        }
        let day = spec.source.kind == .onThisDay ? now : nil
        let picks: [PHAsset]
        do {
            picks = try store.withLock(key) {
                guard (try? store.manifest(key))?.items.isEmpty ?? true else { return [] }
                var history = (try? store.history(key)) ?? .empty
                let chosen = try Library.choose(
                    spec, count: perCall, day: day, history: &history, exclude: [], store: store, calendar: calendar
                )
                try store.saveHistory(history, key)
                return chosen
            }
        } catch {
            run.result = "choose failed: \(error)"
            return false
        }
        guard !picks.isEmpty else {
            run.result = (try? store.manifest(key))?.items.isEmpty == false ? "filled elsewhere" : "no photos"
            return (try? store.manifest(key))?.items.isEmpty == false
        }
        let focus = Library.focusPoints(spec, store: store)
        let showsPlace = spec.look.caption.showsPlace
        let dayKey = day.map { OnThisDay.dayKey($0, calendar: calendar) }
        var items: [PoolItem] = []
        for asset in picks {
            guard let loaded = await Library.loadLocal(asset, target: target),
                  let encoded = Library.draw(
                      loaded.image, target: target, look: spec.look, focusPoint: focus[asset.localIdentifier]
                  ),
                  let file = try? Library.write(encoded, key: key, store: store)
            else { continue }
            items.append(PoolItem(
                assetID: asset.localIdentifier, file: file, date: asset.creationDate, place: nil, dayKey: dayKey,
                stamp: PoolPlan.stamp(target: target, quick: showsPlace || !loaded.full), bytes: encoded.data.count
            ))
            let side = min(loaded.image.width, loaded.image.height)
            run.smallestSide = run.smallestSide == 0 ? side : min(run.smallestSide, side)
            if !loaded.full {
                run.smaller += 1
            }
            run.peakBytes = max(run.peakBytes, Memory.footprint())
            if run.peakBytes > memoryLimit {
                run.result = "stopped at the memory limit"
                break
            }
        }
        run.photos = items.count
        guard !items.isEmpty else {
            run.result = "no photo on the device could be read"
            return false
        }
        let saved = (try? store.withLock(key) { () -> Bool in
            guard (try? store.manifest(key))?.items.isEmpty ?? true else { return false }
            let offset = (try? store.state(key))?.offset ?? 0
            let startSlot = Schedule.slot(at: now, rotation: spec.rotation, calendar: calendar) + offset
            try store.saveManifest(PoolManifest(key: key, spec: spec, createdAt: now, startSlot: startSlot, items: items))
            return true
        }) ?? false
        if !saved {
            items.forEach { store.removeImage($0.file, key: key) }
            run.result = "filled elsewhere"
        }
        return true
    }
}
