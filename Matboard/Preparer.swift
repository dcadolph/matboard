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
            items: items, goal: goal, stamp: PoolPlan.stamp(target: target(job)), shown: shown(manifest, now: now),
            days: days(job.spec, now: now), room: PoolPlan.room(items: items, freeTotal: freeTotal), limit: limit
        )
    }

    /// Shown works out what a pool's widgets have shown.
    func shown(_ manifest: PoolManifest?, now: Date) -> PoolPlan.Shown {
        guard let manifest else { return .none }
        let offset = (try? store.state(manifest.key))?.offset ?? 0
        return PoolPlan.lastShown(manifest, offset: offset, now: now, calendar: calendar)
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
            if case .drop = task {
                try commit(task, item: nil, job: job, now: now)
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
            try commit(task, item: item, job: job, now: now)
        }
        progress(done, tasks.count)
        if spec.look.caption.showsPlace {
            try? store.savePlaces(places)
        }
        try trim(job, now: Date())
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

    /// Commit applies one finished task to the pool, and gives the job's widgets their seats. A photo whose
    /// slot changed meanwhile is added at the end if there is room, and dropped otherwise. A photo on screen
    /// is never swapped for another.
    private func commit(_ task: PoolPlan.Task, item: PoolItem?, job: PoolJob, now: Date) throws {
        let key = job.spec.key
        // Work can run past the time a photo changes, so seats are worked out for this moment.
        let moment = Date()
        let saved = try store.change(
            key, seating: job.starts, now: moment, calendar: calendar, create: { self.empty(job.spec, now: now) }
        ) { pool in
            if case .drop(let file) = task { pool.items.removeAll { $0.file == file } }
            guard var item else { return }
            var old: Int?
            if case .redraw(let file) = task { old = pool.items.firstIndex { $0.file == file } }
            if case .replace(let file, _) = task { old = pool.items.firstIndex { $0.file == file } }
            let twin = pool.items.firstIndex { $0.assetID == item.assetID }
            if let old {
                guard twin == nil || twin == old else { return }
                if case .redraw = task {
                    item.shown = pool.items[old].shown
                } else if shown(pool, now: moment).current.contains(old) {
                    return
                }
                pool.items[old] = item
            } else if twin == nil, pool.items.count < PoolPlan.cap {
                pool.items.append(item)
            }
        }
        if let item, saved?.items.contains(where: { $0.file == item.file }) != true {
            store.removeImage(item.file, key: key)
        }
    }

    /// Empty returns a pool with no photos whose first photo comes up at now.
    private func empty(_ spec: PoolSpec, now: Date) -> PoolManifest {
        let offset = (try? store.state(spec.key))?.offset ?? 0
        let slot = Schedule.slot(at: now, rotation: spec.rotation, calendar: calendar)
        return PoolManifest(key: spec.key, spec: spec, createdAt: now, startSlot: slot + offset, items: [])
    }

    /// SaveEmpty records that nothing matches a pool's settings, unless something already does.
    private func saveEmpty(_ spec: PoolSpec, now: Date) throws {
        try store.withLock(spec.key) {
            guard try store.manifest(spec.key) == nil else { return }
            try store.saveManifest(empty(spec, now: now))
        }
    }

    /// Trim drops photos shown longest ago until the pool fits under its byte cap.
    func trim(_ job: PoolJob, byteCap: Int = PoolPlan.poolBytesCap, now: Date) throws {
        try store.change(job.spec.key, now: now, calendar: calendar) { pool in
            let dropped = PoolPlan.dropOrder(items: pool.items, shown: shown(pool, now: now), byteCap: byteCap)
            pool.items.removeAll { dropped.contains($0.file) }
        }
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
