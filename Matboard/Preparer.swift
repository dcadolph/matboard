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
    /// Clock gives the time, which moves on while photos are prepared.
    private let clock: () -> Date

    /// Log records preparation failures without photo contents.
    private static let log = Logger(subsystem: "com.dcadolph.matboard", category: "prepare")
    /// Lookup turns a photo's location into a place name, or nil when the place has none.
    private let lookup: (CLLocation) async throws -> String?
    /// Filter applies a look's filter to a photo.
    private let filter: (PhotoFilter, CGImage) -> CGImage?
    /// LookupsStopped is set once a lookup fails, so one run stops asking.
    private var lookupsStopped = false

    /// Init makes a preparer for the given screen.
    init(
        store: Store, calendar: Calendar, metrics: DeviceMetrics, clock: @escaping () -> Date = Date.init,
        lookup: @escaping (CLLocation) async throws -> String? = Preparer.askApple,
        filter: @escaping (PhotoFilter, CGImage) -> CGImage? = Renderer.applyFilter
    ) {
        self.lookup = lookup
        self.filter = filter
        self.clock = clock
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
        let days = days(job.spec, items: items, now: now)
        let window = Set(days.map(\.key))
        let current = days.isEmpty ? items : items.filter { window.contains($0.dayKey ?? "") }
        let stale = goal == .full ? Library.stale(items, spec: job.spec, target: target(job), store: store) : []
        return PoolPlan.tasks(
            items: items, goal: goal, stale: stale, shown: shown(manifest, now: now),
            days: days, room: PoolPlan.room(items: current, freeTotal: freeTotal), limit: limit
        )
    }

    /// Shown works out what a pool's widgets have shown.
    func shown(_ manifest: PoolManifest?, now: Date) -> PoolPlan.Shown {
        guard let manifest else { return .none }
        let offset = (try? store.state(manifest.key))?.offset ?? 0
        return PoolPlan.lastShown(manifest, offset: offset, now: now, calendar: calendar)
    }

    /// Days returns the On This Day window, today first, with what each day has to offer beyond the pool's
    /// items. It is empty for other sources.
    private func days(_ spec: PoolSpec, items: [PoolItem], now: Date) -> [PoolPlan.Day] {
        guard spec.source.kind == .onThisDay else { return [] }
        let history = (try? store.history(spec.key)) ?? .empty
        let exclude = Set(items.map(\.assetID))
        return OnThisDay.window(from: now, calendar: calendar).map { key, date in
            let photos = (try? Library.choose(
                spec, count: .max, day: date, history: history, exclude: exclude, store: store, calendar: calendar
            ))?.photos ?? []
            return PoolPlan.Day(key: key, available: photos.count, unshown: photos.filter { !$0.again }.count)
        }
    }

    /// Work carries out tasks on a job's pool, reporting progress after each. It stops early when its task
    /// is canceled and returns how many tasks did something. A photo that does not load leaves its task to
    /// the next one, and stays unused.
    func work(
        _ job: PoolJob, tasks: [PoolPlan.Task], now: Date, progress: @escaping (Int, Int) -> Void
    ) async throws -> Int {
        guard !tasks.isEmpty else { return 0 }
        let spec = job.spec
        let key = spec.key
        var choices = try chooseNew(for: tasks, spec: spec, now: now)
        let hadPhotos = (try? store.manifest(key))?.items.isEmpty == false
        if choices.values.allSatisfy(\.photos.isEmpty), !tasks.contains(where: { !$0.needsNewPhoto }), !hadPhotos {
            try saveEmpty(spec, now: now)
            throw PrepareError.noPhotos
        }
        var left = choices.mapValues(\.photos.count)
        let tasks = tasks.filter { task in
            guard task.needsNewPhoto else { return true }
            left[task.day ?? "", default: 0] -= 1
            return left[task.day ?? "", default: 0] >= 0
        }
        guard !tasks.isEmpty else { return 0 }
        let focus = Library.focusPoints(spec, store: store)
        var places = (try? store.places()) ?? [:]
        var done = 0
        for (number, task) in tasks.enumerated() {
            if Task.isCancelled { break }
            progress(number, tasks.count)
            switch task {
            case .drop:
                try change(job, now: now) { self.commit(task, item: nil, to: &$0, at: $1) }
                done += 1
            case .redraw(let file):
                let old = (try? store.manifest(key))?.items.first { $0.file == file }
                guard let old, let photo = Library.photo(old.assetID, spec: spec, store: store),
                      var item = try await prepare(photo, job: job, focus: focus, places: &places)
                else { continue }
                item.dayKey = old.dayKey
                var none = Set<String>()
                if try save(item, task, forget: &none, job: job, now: now) { done += 1 }
            case .name(let file):
                let old = (try? store.manifest(key))?.items.first { $0.file == file }
                guard let old, let photo = Library.photo(old.assetID, spec: spec, store: store) else { continue }
                var place = photo.place
                if place == nil, let location = photo.location {
                    let answer = await placeName(for: location, cache: &places)
                    guard answer.final else { continue }
                    place = answer.name
                }
                try change(job, now: now) { pool, _ in
                    guard let index = pool.items.firstIndex(where: { $0.file == file }) else { return }
                    (pool.items[index].place, pool.items[index].unnamed) = (place, nil)
                }
                done += 1
            case .append(let day), .replace(_, let day):
                while !Task.isCancelled, let next = choices[day ?? ""]?.photos.popLast() {
                    guard var item = try await prepare(next.photo, job: job, focus: focus, places: &places)
                    else { continue }
                    item.dayKey = day
                    item.fresh = next.fresh ? true : nil
                    var forget = choices[day ?? ""]?.forget ?? []
                    if try save(item, task, using: next, forget: &forget, job: job, now: now) { done += 1 }
                    choices[day ?? ""]?.forget = forget
                    break
                }
            }
        }
        progress(tasks.count, tasks.count)
        if spec.look.caption.showsPlace {
            try? store.savePlaces(places)
        }
        try trim(job, now: clock())
        return done
    }

    /// Prepare draws a photo for a job's pool and writes its file. It returns nil when the photo does not
    /// load.
    private func prepare(
        _ photo: SourcePhoto, job: PoolJob, focus: [String: FocusPoint], places: inout [String: String]
    ) async throws -> PoolItem? {
        let target = target(job)
        guard let source = await Library.load(photo, target: target, store: store),
              let encoded = Library.draw(source, target: target, look: job.spec.look, focusPoint: focus[photo.id], filter: filter)
        else { return nil }
        var place = photo.place
        var named = true
        if place == nil, job.spec.look.caption.showsPlace, let location = photo.location {
            (place, named) = await placeName(for: location, cache: &places)
        }
        return PoolItem(
            assetID: photo.id, file: try Library.write(encoded, key: job.spec.key, store: store), date: photo.date,
            place: place, dayKey: nil, stamp: Library.stamp(
                photo, look: job.spec.look, target: target, focus: focus, quick: !encoded.finished
            ),
            bytes: encoded.data.count, unnamed: named ? nil : true
        )
    }

    /// Choices are the photos picked for one day, the next one last, and what a new pass forgets.
    private typealias Choices = (photos: [Chosen], forget: Set<String>)

    /// ChooseNew picks photos for the tasks that need one, grouped by On This Day day. It picks twice as
    /// many as there are tasks, to have others at hand for the ones that do not load. New photos come
    /// oldest first, so the ones a stopped run did not reach are still newer than the pool's newest.
    private func chooseNew(for tasks: [PoolPlan.Task], spec: PoolSpec, now: Date) throws -> [String: Choices] {
        var wanted: [String: Int] = [:]
        for task in tasks where task.needsNewPhoto {
            wanted[task.day ?? "", default: 0] += 1
        }
        let window = Dictionary(uniqueKeysWithValues: OnThisDay.window(from: now, calendar: calendar).map { ($0.key, $0.date) })
        let history = (try? store.history(spec.key)) ?? .empty
        let items = (try? store.manifest(spec.key))?.items ?? []
        let exclude = Set(items.map(\.assetID))
        // Swapping one of a day's photos for another only makes sense for one not shown yet.
        let rolling = Set(tasks.compactMap { task -> String? in
            guard case .replace(let file, let day?) = task else { return nil }
            return items.contains { $0.file == file && $0.dayKey == day } ? day : nil
        })
        var choices: [String: Choices] = [:]
        for (day, count) in wanted {
            let date = day.isEmpty ? nil : window[day]
            if !day.isEmpty, date == nil { continue }
            var held: [Int: Int] = [:]
            for item in items where item.dayKey == day {
                if let date = item.date { held[calendar.component(.year, from: date), default: 0] += 1 }
            }
            var (photos, forget) = try Library.choose(
                spec, count: 2 * count, day: date, history: history, exclude: exclude, held: held, store: store,
                calendar: calendar
            )
            if rolling.contains(day) { photos.removeAll(where: \.again) }
            let fresh = photos.prefix(count).prefix { $0.fresh }
            choices[day] = ((fresh.reversed() + photos.dropFirst(fresh.count)).reversed(), forget)
        }
        return choices
    }

    /// Change changes a job's pool, making it when there is none, and gives the job's widgets their seats.
    /// Body gets the moment of the change, since work can run past the time a photo changes.
    @discardableResult
    private func change(
        _ job: PoolJob, now: Date, _ body: (inout PoolManifest, Date) throws -> Void
    ) throws -> PoolManifest? {
        let moment = clock()
        return try store.change(
            job.spec.key, seating: job.starts, now: moment, calendar: calendar, create: { self.empty(job.spec, now: now) }
        ) { try body(&$0, moment) }
    }

    /// Save puts a drawn photo into a job's pool, and marks the photo it was chosen from as used in the same
    /// step. It deletes the drawing and returns false when the pool has no place for it.
    @discardableResult
    private func save(
        _ item: PoolItem, _ task: PoolPlan.Task, using chosen: Chosen? = nil, forget: inout Set<String>, job: PoolJob,
        now: Date
    ) throws -> Bool {
        let key = job.spec.key
        var landed = false
        defer { if !landed { store.removeImage(item.file, key: key) } }
        try change(job, now: now) { pool, moment in
            self.commit(task, item: item, to: &pool, at: moment)
            guard pool.items.contains(where: { $0.file == item.file }) else { return }
            if let chosen {
                var history = (try? store.history(key)) ?? .empty
                history.use(chosen, forget: &forget, now: moment)
                try store.saveHistory(history, key)
            }
            landed = true
        }
        return landed
    }

    /// Commit applies one finished task to the pool. A photo whose place changed meanwhile is added if there
    /// is room, and left out otherwise. A photo on screen is never swapped for another.
    private func commit(_ task: PoolPlan.Task, item: PoolItem?, to pool: inout PoolManifest, at moment: Date) {
        if case .drop(let file) = task { pool.items.removeAll { $0.file == file } }
        guard var item else { return }
        var old: Int?
        if case .redraw(let file) = task { old = pool.items.firstIndex { $0.file == file } }
        if case .replace(let file, _) = task { old = pool.items.firstIndex { $0.file == file } }
        let twin = pool.items.firstIndex { $0.assetID == item.assetID }
        guard twin == nil || twin == old else { return }
        if case .redraw = task, let old {
            (item.shown, item.fresh) = (pool.items[old].shown, pool.items[old].fresh)
            pool.items[old] = item
            return
        }
        let shown = shown(pool, now: moment)
        if let old, shown.current.contains(old) { return }
        guard old != nil || pool.items.count < PoolPlan.cap else { return }
        pool.take(item, replacing: old, shown: shown)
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

    /// PlaceName returns a short place name for a location, from the cache when it can, and whether that is
    /// the final answer. A lookup that fails ends lookups for this run and is tried again in a later one.
    private func placeName(
        for location: CLLocation, cache: inout [String: String]
    ) async -> (name: String?, final: Bool) {
        let key = Library.placeKey(
            latitude: location.coordinate.latitude, longitude: location.coordinate.longitude
        )
        if let known = cache[key] { return (known, true) }
        guard !lookupsStopped else { return (nil, false) }
        do {
            let name = try await lookup(location)
            cache[key] = name
            return (name, true)
        } catch {
            lookupsStopped = true
            Self.log.notice("place lookups stopped for this run: \(error.localizedDescription, privacy: .public)")
            return (nil, false)
        }
    }

    /// AskApple turns a photo's location into a place name, or nil when the place has none. It sends the
    /// location, never the photo, to Apple.
    static func askApple(_ location: CLLocation) async throws -> String? {
        do {
            guard let mark = try await CLGeocoder().reverseGeocodeLocation(location).first else { return nil }
            let name = [mark.locality ?? mark.name, mark.administrativeArea ?? mark.country]
                .compactMap { $0 }
                .joined(separator: ", ")
            return name.isEmpty ? nil : name
        } catch CLError.geocodeFoundNoResult {
            return nil
        }
    }
}
