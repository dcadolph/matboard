import Foundation
import Photos

/// QuickFill lets a widget prepare a few photos itself when its pool is empty, so a new widget
/// shows a photo without the app being opened.
enum QuickFill {
    /// PerCall is the most photos one timeline call prepares.
    static let perCall = 3
    /// MemoryLimit stops preparing once the extension's footprint passes it.
    static let memoryLimit = 20_000_000
    /// Candidates is how many photos one call may try, so photos below the floor can be passed over.
    static let candidates = 6
    /// FloorShare is the smallest browsing copy accepted, as a share of the widget's short side.
    static let floorShare = 0.6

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
        /// BelowFloor counts browsing copies passed over for being under the floor.
        var belowFloor: Int
        /// Milliseconds is how long the run took.
        var milliseconds: Int
        /// Result says how the run ended.
        var result: String
    }

    /// Outcome is how a quick fill ended.
    enum Outcome: Equatable {
        /// Filled means the pool has photos now.
        case filled
        /// NothingMatches means no photo the widget may show matches its settings, e.g. a set
        /// whose photos are all unshared or deleted.
        case nothingMatches
        /// NotReady means photos may match but none could be prepared here.
        case notReady
    }

    /// Fill prepares up to PerCall photos into an empty pool and reports how it ended. On This Day
    /// takes them from the first day of the window that has any. Place names are left out, so photos with a place caption are marked for the
    /// app to draw again, and so are photos drawn from the smaller browsing copy. A browsing
    /// copy under FloorShare of the widget's short side is passed over for the next photo, unless
    /// none clears the floor, when the largest one is shown rather than nothing.
    static func fill(
        _ spec: PoolSpec, family: Family, target: CGSize, store: Store, now: Date, calendar: Calendar,
        choose: ((Date?) throws -> (photos: [Chosen], forget: Set<String>))? = nil
    ) async -> Outcome {
        let key = spec.key
        let choose = choose ?? { day in
            try Library.choose(
                spec, count: candidates, day: day, history: (try? store.history(key)) ?? .empty, exclude: [],
                store: store, calendar: calendar
            )
        }
        /// Empty reports whether the pool has nothing to show now. One with only passed days has nothing.
        func empty() -> Bool {
            guard let pool = try? store.manifest(key) else { return true }
            return CurrentPhoto.positions(pool, on: now, calendar: calendar).isEmpty
        }
        let started = Date()
        var run = Run(
            date: now, family: family, readable: true, photos: 0, startBytes: Memory.footprint(), peakBytes: 0,
            smaller: 0, smallestSide: 0, belowFloor: 0, milliseconds: 0, result: "ok"
        )
        defer {
            run.milliseconds = Int(Date().timeIntervalSince(started) * 1000)
            store.appendDiagnostic(run, log: "extension")
        }
        run.peakBytes = run.startBytes
        let status = PhotoAccess.status
        let copies = (try? Library.copies(spec, store: store)) ?? [:]
        guard PhotoAccess.allowsReading(status) || !copies.isEmpty else {
            run.readable = false
            run.result = "no library access in the widget: status \(status.rawValue)"
            return .notReady
        }
        let days: [(key: String?, date: Date?)] = spec.source.kind == .onThisDay
            ? OnThisDay.window(from: now, calendar: calendar).map { ($0.key, $0.date) } : [(nil, nil)]
        var dayKey: String?
        var picks: [Chosen] = []
        var forget = Set<String>()
        do {
            if empty() {
                for day in days where picks.isEmpty {
                    dayKey = day.key
                    (picks, forget) = try choose(day.date)
                }
            }
        } catch {
            run.result = "choose failed: \(error)"
            return .notReady
        }
        guard !picks.isEmpty else {
            let filled = !empty()
            run.result = filled ? "filled elsewhere" : "no photos"
            return filled ? .filled : .nothingMatches
        }
        let focus = Library.focusPoints(spec, store: store)
        let showsPlace = spec.look.caption.showsPlace
        let floor = Int((Double(min(target.width, target.height)) * floorShare).rounded(.up))
        var items: [PoolItem] = []
        var best: (photo: SourcePhoto, loaded: (image: CGImage, full: Bool))?
        func add(_ photo: SourcePhoto, _ loaded: (image: CGImage, full: Bool)) -> Bool {
            guard let encoded = Library.draw(
                      loaded.image, target: target, look: spec.look, focusPoint: focus[photo.id]
                  ),
                  let file = try? Library.write(encoded, key: key, store: store)
            else { return true }
            items.append(PoolItem(
                assetID: photo.id, file: file, date: photo.date, place: photo.place, dayKey: dayKey,
                stamp: Library.stamp(
                    photo, look: spec.look, target: target, focus: focus,
                    quick: (showsPlace && photo.place == nil) || !loaded.full || !encoded.finished
                ),
                bytes: encoded.data.count
            ))
            let side = min(loaded.image.width, loaded.image.height)
            run.smallestSide = run.smallestSide == 0 ? side : min(run.smallestSide, side)
            if !loaded.full {
                run.smaller += 1
            }
            run.peakBytes = max(run.peakBytes, Memory.footprint())
            if run.peakBytes > memoryLimit {
                run.result = "stopped at the memory limit"
                return false
            }
            return true
        }
        for photo in picks.map(\.photo) where items.count < perCall {
            guard let loaded = await Library.loadLocal(photo, target: target, store: store) else { continue }
            let side = min(loaded.image.width, loaded.image.height)
            if !loaded.full, side < floor {
                run.belowFloor += 1
                if side > best.map({ min($0.loaded.image.width, $0.loaded.image.height) }) ?? 0 {
                    best = (photo, loaded)
                }
                continue
            }
            guard add(photo, loaded) else { break }
        }
        if items.isEmpty, let best {
            _ = add(best.photo, best.loaded)
        }
        run.photos = items.count
        guard !items.isEmpty else {
            run.result = "no photo on the device could be read"
            return .notReady
        }
        let saved = (try? store.withLock(key) { () -> Bool in
            guard empty() else { return false }
            let offset = (try? store.state(key))?.offset ?? 0
            let startSlot = Schedule.slot(at: now, rotation: spec.rotation, calendar: calendar) + offset
            var history = (try? store.history(key)) ?? .empty
            for pick in picks where items.contains(where: { $0.assetID == pick.photo.id }) {
                history.use(pick, forget: &forget, now: now)
            }
            try store.saveManifest(PoolManifest(key: key, spec: spec, createdAt: now, startSlot: startSlot, items: items))
            try store.saveHistory(history, key)
            return true
        }) ?? false
        if !saved {
            items.forEach { store.removeImage($0.file, key: key) }
            run.result = "filled elsewhere"
        }
        return .filled
    }
}
