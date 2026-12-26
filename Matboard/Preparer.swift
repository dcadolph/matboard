import CoreLocation
import Foundation
import os
import Photos

/// PoolJob is one pool and the widgets that read it.
struct PoolJob: Equatable {
    /// Spec decides what the pool holds.
    var spec: PoolSpec
    /// Families are the sizes of the widgets reading the pool.
    var families: Set<Family>
    /// Starts are the hidden starts of the widgets reading the pool.
    var starts: [Int]
}

/// Preparer fills pools a few photos at a time: it reads the photo library, draws each chosen
/// photo at the pool's size, and adds it to the pool at once, so widgets keep showing what they
/// have while work goes on. It runs in the app, in front or in the background.
final class Preparer {
    /// Store is where pools are written.
    let store: Store
    /// Calendar decides days and rotation slots.
    let calendar: Calendar
    /// Metrics sizes prepared photos.
    let metrics: DeviceMetrics

    /// Log records preparation failures without photo contents.
    private static let log = Logger(subsystem: "com.dcadolph.matboard", category: "prepare")
    /// Geocoder turns photo locations into place names. It sends the location, never the photo, to Apple.
    private let geocoder = CLGeocoder()
    /// GeocodingStopped is set once the geocoder refuses, so one run stops asking.
    private var geocodingStopped = false

    /// Init makes a preparer for the given screen.
    init(store: Store, calendar: Calendar, metrics: DeviceMetrics) {
        self.store = store
        self.calendar = calendar
        self.metrics = metrics
    }

    /// Target returns the pixel size a job's pool is drawn at.
    func target(_ job: PoolJob) -> CGSize { PoolPlan.target(families: job.families, metrics: metrics) }

    /// Plan returns the work that takes a job's pool to goal, at most limit tasks.
    func plan(_ job: PoolJob, goal: PoolPlan.Goal, limit: Int, freeTotal: Int, now: Date) -> [PoolPlan.Task] {
        let key = job.spec.key
        let manifest = try? store.manifest(key)
        let items = manifest?.items ?? []
        return PoolPlan.tasks(
            items: items, goal: goal, stamp: PoolPlan.stamp(target: target(job)), shown: shown(job, manifest, now: now),
            days: days(job.spec, now: now), room: PoolPlan.room(items: items, freeTotal: freeTotal), limit: limit
        )
    }

    /// Shown works out what a job's widgets have shown from its pool.
    func shown(_ job: PoolJob, _ manifest: PoolManifest?, now: Date) -> PoolPlan.Shown {
        guard let manifest, job.spec.source.kind != .onThisDay else { return .none }
        let offset = (try? store.state(job.spec.key))?.offset ?? 0
        let starts = job.starts.isEmpty ? [0] : job.starts
        return PoolPlan.lastShown(
            added: manifest.items.map(\.added), rotation: job.spec.rotation, startSlot: manifest.startSlot,
            offset: offset, starts: starts, reshuffle: job.spec.order == .shuffle, now: now, calendar: calendar
        )
    }

    /// Days returns the On This Day window, today first, or nothing for other sources.
    func days(_ spec: PoolSpec, now: Date) -> [String] {
        guard spec.source.kind == .onThisDay else { return [] }
        return (0..<OnThisDay.daysAhead).compactMap {
            calendar.date(byAdding: .day, value: $0, to: now).map { OnThisDay.dayKey($0, calendar: calendar) }
        }
    }

    /// Work carries out tasks on a job's pool, reporting progress after each photo. It stops
    /// early when its task is canceled and returns how many tasks it finished.
    func work(
        _ job: PoolJob, tasks: [PoolPlan.Task], now: Date, progress: @escaping (Int, Int) -> Void
    ) async throws -> Int {
        guard !tasks.isEmpty else { return 0 }
        let spec = job.spec
        let key = spec.key
        let target = target(job)
        let stamp = PoolPlan.stamp(target: target)
        var fresh = try chooseNew(for: tasks, spec: spec, now: now)
        let hadPhotos = (try? store.manifest(key))?.items.isEmpty == false
        if fresh.values.allSatisfy(\.isEmpty), !tasks.contains(where: { !$0.needsNewPhoto }), !hadPhotos {
            try saveEmpty(spec, now: now)
            throw PrepareError.noPhotos
        }
        let focus = Library.focusPoints(spec, store: store)
        var places = (try? store.places()) ?? [:]
        var done = 0
        for task in tasks {
            if Task.isCancelled { break }
            progress(done, tasks.count)
            done += 1
            if case .drop(let file) = task {
                try commit(task, item: nil, spec: spec, now: now)
                store.removeImage(file, key: key)
                continue
            }
            let photo: SourcePhoto?
            if case .redraw(let file) = task {
                let old = (try? store.manifest(key))?.items.first { $0.file == file }
                photo = old.flatMap { Library.photo($0.assetID, spec: spec, store: store) }
            } else {
                photo = fresh[task.day ?? ""]?.popLast()
            }
            guard let photo,
                  let source = await Library.load(photo, target: target, store: store),
                  let encoded = Library.draw(
                      source, target: target, look: spec.look, focusPoint: focus[photo.id]
                  )
            else { continue }
            let file = try Library.write(encoded, key: key, store: store)
            var place = photo.place
            if place == nil, spec.look.caption.showsPlace, let location = photo.location {
                place = await placeName(for: location, cache: &places)
            }
            let item = PoolItem(
                assetID: photo.id, file: file, date: photo.date, place: place,
                dayKey: task.day ?? (try? store.manifest(key))?.items.first { $0.assetID == photo.id }?.dayKey,
                stamp: stamp, bytes: encoded.data.count
            )
            try commit(task, item: item, spec: spec, now: now)
        }
        progress(done, tasks.count)
        if spec.look.caption.showsPlace {
            try? store.savePlaces(places)
        }
        try trim(job, now: now)
        return done
    }

    /// ChooseNew picks the new photos tasks need, grouped by On This Day day, and saves the
    /// history so later work does not pick them again.
    private func chooseNew(for tasks: [PoolPlan.Task], spec: PoolSpec, now: Date) throws -> [String: [SourcePhoto]] {
        var wanted: [String: Int] = [:]
        for task in tasks where task.needsNewPhoto {
            wanted[task.day ?? "", default: 0] += 1
        }
        guard !wanted.isEmpty else { return [:] }
        let window = Dictionary(uniqueKeysWithValues: (0..<OnThisDay.daysAhead).compactMap { ahead -> (String, Date)? in
            guard let day = calendar.date(byAdding: .day, value: ahead, to: now) else { return nil }
            return (OnThisDay.dayKey(day, calendar: calendar), day)
        })
        return try store.withLock(spec.key) {
            var history = (try? store.history(spec.key)) ?? .empty
            let exclude = Set(((try? store.manifest(spec.key))?.items ?? []).map(\.assetID))
            var chosen: [String: [SourcePhoto]] = [:]
            for (day, count) in wanted {
                let date = day.isEmpty ? nil : window[day]
                if !day.isEmpty, date == nil { continue }
                chosen[day] = try Library.choose(
                    spec, count: count, day: date, history: &history, exclude: exclude, store: store, calendar: calendar
                ).reversed()
            }
            try store.saveHistory(history, spec.key)
            return chosen
        }
    }

    /// Commit applies one finished task to the manifest under the pool lock. A photo whose slot
    /// changed meanwhile is added at the end if there is room, and dropped otherwise. A new photo
    /// records the tick it took its place, and a photo drawn again keeps the one it had.
    private func commit(_ task: PoolPlan.Task, item: PoolItem?, spec: PoolSpec, now: Date) throws {
        let key = spec.key
        var discard: [String] = []
        try store.withLock(key) {
            var manifest = try store.manifest(key) ?? PoolManifest(
                key: key, spec: spec, createdAt: now,
                startSlot: Schedule.slot(at: now, rotation: spec.rotation, calendar: calendar)
                    + ((try? store.state(key))?.offset ?? 0),
                items: []
            )
            switch task {
            case .drop(let file):
                manifest.items.removeAll { $0.file == file }
            case .append, .redraw, .replace:
                guard var item else { return }
                item.added = Schedule.progress(
                    now: Date(), rotation: spec.rotation, offset: (try? store.state(key))?.offset ?? 0,
                    startSlot: manifest.startSlot, calendar: calendar
                )
                let replacing: String? = {
                    switch task {
                    case .redraw(let file), .replace(let file, _): return file
                    default: return nil
                    }
                }()
                if let replacing, let index = manifest.items.firstIndex(where: { $0.file == replacing }) {
                    let duplicate = manifest.items.enumerated().contains { $0.offset != index && $0.element.assetID == item.assetID }
                    if duplicate {
                        discard.append(item.file)
                    } else {
                        discard.append(manifest.items[index].file)
                        if case .redraw = task { item.added = manifest.items[index].added }
                        manifest.items[index] = item
                    }
                } else if manifest.items.contains(where: { $0.assetID == item.assetID }) || manifest.items.count >= PoolPlan.cap {
                    discard.append(item.file)
                } else {
                    manifest.items.append(item)
                }
            }
            try store.saveManifest(manifest)
        }
        discard.forEach { store.removeImage($0, key: key) }
    }

    /// SaveEmpty records that nothing matches a pool's settings, unless something already does.
    private func saveEmpty(_ spec: PoolSpec, now: Date) throws {
        try store.withLock(spec.key) {
            guard try store.manifest(spec.key) == nil else { return }
            try store.saveManifest(PoolManifest(key: spec.key, spec: spec, createdAt: now, startSlot: 0, items: []))
        }
    }

    /// Trim drops photos shown longest ago until the pool fits under its byte cap.
    func trim(_ job: PoolJob, byteCap: Int = PoolPlan.poolBytesCap, now: Date) throws {
        let key = job.spec.key
        var dropped: [String] = []
        try store.withLock(key) {
            guard var manifest = try store.manifest(key) else { return }
            dropped = PoolPlan.dropOrder(items: manifest.items, shown: shown(job, manifest, now: now), byteCap: byteCap)
            guard !dropped.isEmpty else { return }
            manifest.items.removeAll { dropped.contains($0.file) }
            try store.saveManifest(manifest)
        }
        dropped.forEach { store.removeImage($0, key: key) }
    }

    /// PlaceName returns a short place name for a location, from the cache when it can.
    private func placeName(for location: CLLocation, cache: inout [String: String]) async -> String? {
        let key = Library.placeKey(
            latitude: location.coordinate.latitude, longitude: location.coordinate.longitude
        )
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
