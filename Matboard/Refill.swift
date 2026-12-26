import BackgroundTasks
import Foundation
import os
import Photos
import WidgetKit

/// Refill runs one preparation pass at a time, for the app in front and for background work.
/// A pass first gives every widget FirstFill photos, then fills each pool, then rolls each pool
/// on to new photos, so a new widget fills in seconds.
@MainActor
final class Refill {
    /// Shared is the one refill queue in the app.
    static let shared = Refill()

    /// Report is how a pass is going, for the app's status lines.
    struct Report: Equatable {
        /// Key names the pool being prepared.
        var key: String
        /// Done counts tasks finished in this step.
        var done: Int
        /// Total counts tasks in this step.
        var total: Int
        /// Goal is the step's goal.
        var goal: PoolPlan.Goal
    }

    /// Usage is the disk report written after each pass, for measurement.
    struct Usage: Codable {
        /// Date is when the report was made.
        var date: Date
        /// TotalBytes is everything Matboard keeps.
        var totalBytes: Int
        /// Pools describes each pool.
        var pools: [PoolUsage]
    }

    /// PoolUsage is one pool's share of the disk.
    struct PoolUsage: Codable {
        /// Key is the pool key.
        var key: String
        /// Shape is the pool's shape.
        var shape: Shape
        /// Families are the sizes of the widgets reading the pool.
        var families: [Family]
        /// Target is the pixel size the pool is drawn at.
        var target: String
        /// Photos counts prepared photos.
        var photos: Int
        /// Bytes is the pool's image bytes.
        var bytes: Int
        /// AverageBytes is the size of one prepared photo.
        var averageBytes: Int
    }

    /// Log records failures without photo contents.
    private let log = Logger(subsystem: "com.dcadolph.matboard", category: "refill")
    /// Tail is the last pass queued, so passes never overlap.
    private var tail: Task<Void, Never>?

    /// Exclusive runs body after every earlier pass has finished. Canceling the caller cancels
    /// body.
    func exclusive<T>(_ body: @escaping @MainActor () async -> T) async -> T {
        let previous = tail
        let next = Task { @MainActor () -> T in
            await previous?.value
            return await body()
        }
        tail = Task { _ = await next.value }
        return await withTaskCancellationHandler {
            await next.value
        } onCancel: {
            next.cancel()
        }
    }

    /// Jobs groups resolved widgets into pools.
    static func jobs(_ widgets: [(family: Family, spec: PoolSpec, start: Int)]) -> [String: PoolJob] {
        var jobs: [String: PoolJob] = [:]
        for widget in widgets {
            let key = widget.spec.key
            var job = jobs[key] ?? PoolJob(spec: widget.spec, families: [], starts: [])
            job.families.insert(widget.family)
            job.starts.append(widget.start)
            jobs[key] = job
        }
        return jobs
    }

    /// Pass first gives every widget its seat and drops photos gone from the library, then prepares pools in order: first fill,
    /// full, then roll. Priority goes first within
    /// each step. Budget caps the photos prepared, for background refresh. It returns how many
    /// tasks it finished.
    func pass(
        _ jobs: [String: PoolJob], preparer: Preparer, priority: String?, budget: Int?,
        report: @escaping @MainActor (Report?) -> Void, poolChanged: @escaping @MainActor (String) -> Void
    ) async -> Int {
        let store = preparer.store
        var left = budget ?? Int.max
        var finished = 0
        for (key, job) in jobs {
            _ = try? store.change(key, seating: job.starts, now: Date(), calendar: preparer.calendar) { pool in
                pool.seats = pool.seats?.filter { job.starts.contains($0.key) }
            }
            if Library.purgeGone(key, store: store) > 0 { poolChanged(key) }
        }
        let counts = jobs.mapValues { (try? store.manifest($0.spec.key))?.items.count ?? 0 }
        let ordered = jobs.values.sorted { left, right in
            let one = (left.spec.key == priority ? 0 : 1, counts[left.spec.key] ?? 0, left.spec.key)
            let two = (right.spec.key == priority ? 0 : 1, counts[right.spec.key] ?? 0, right.spec.key)
            return one < two
        }
        steps: for goal in [PoolPlan.Goal.firstFill, .full, .roll] {
            defer { if goal != .roll { recordUsage(jobs, preparer: preparer) } }
            for job in ordered {
                guard !Task.isCancelled, left > 0 else { break steps }
                let now = Date()
                let key = job.spec.key
                let tasks = preparer.plan(
                    job, goal: goal, limit: left, freeTotal: PoolPlan.totalBytesCap - store.preparedBytes(), now: now
                )
                guard !tasks.isEmpty else { continue }
                report(Report(key: key, done: 0, total: tasks.count, goal: goal))
                var changed = false
                do {
                    let done = try await preparer.work(job, tasks: tasks, now: now) { done, total in
                        Task { @MainActor in report(Report(key: key, done: done, total: total, goal: goal)) }
                    }
                    left -= done
                    finished += done
                    changed = done > 0
                } catch {
                    changed = error as? PrepareError == .noPhotos
                    log.error("prepare failed: \(String(describing: error), privacy: .public)")
                }
                guard changed else { continue }
                poolChanged(key)
                WidgetCenter.shared.reloadTimelines(ofKind: WidgetKinds.photo)
            }
        }
        report(nil)
        trimTotal(jobs, preparer: preparer)
        tidy(jobs, store: store)
        recordUsage(jobs, preparer: preparer)
        return finished
    }

    /// TrimTotal drops photos shown longest ago from the largest pools until everything fits
    /// under the total cap.
    private func trimTotal(_ jobs: [String: PoolJob], preparer: Preparer) {
        let store = preparer.store
        for _ in 0..<jobs.count * PoolPlan.cap {
            let over = store.preparedBytes() - PoolPlan.totalBytesCap
            guard over > 0 else { return }
            let sizes = jobs.values.map { job in
                (job, ((try? store.manifest(job.spec.key))?.items ?? []).reduce(0) { $0 + $1.bytes })
            }
            guard let (largest, bytes) = sizes.max(by: { $0.1 < $1.1 }), bytes > 0 else { return }
            let before = store.preparedBytes()
            try? preparer.trim(largest, byteCap: bytes - over, now: Date())
            guard store.preparedBytes() < before else { return }
        }
    }

    /// Tidy frees pools no widget reads, once every widget's own pool has been prepared, so a
    /// changed widget keeps its old photos to borrow until then. It also clears leftover files.
    private func tidy(_ jobs: [String: PoolJob], store: Store) {
        let now = Date()
        let manifests = jobs.keys.map { try? store.manifest($0) }
        if manifests.allSatisfy({ $0 != nil }) {
            store.removePools(except: Set(jobs.keys))
        }
        for key in jobs.keys {
            store.sweep(key, olderThan: 3600, now: now)
        }
    }

    /// RecordUsage writes the disk report. A pass writes one after each step, so a short visit
    /// to the app still leaves a report.
    private func recordUsage(_ jobs: [String: PoolJob], preparer: Preparer) {
        let store = preparer.store
        let pools = jobs.values.sorted { $0.spec.key < $1.spec.key }.map { job -> PoolUsage in
            let items = (try? store.manifest(job.spec.key))?.items ?? []
            let bytes = Store.bytes(in: store.poolDirectory(job.spec.key))
            let target = preparer.target(job)
            return PoolUsage(
                key: job.spec.key, shape: job.spec.shape, families: job.families.sorted { $0.rawValue < $1.rawValue },
                target: "\(Int(target.width))x\(Int(target.height))", photos: items.count, bytes: bytes,
                averageBytes: items.isEmpty ? 0 : items.reduce(0) { $0 + $1.bytes } / items.count
            )
        }
        store.appendDiagnostic(Usage(date: Date(), totalBytes: store.bytes(), pools: pools), log: "usage")
    }

    /// Background runs a pass outside the app's own screen, from a background task, then copies
    /// photos Kept sets still lack. It returns how many tasks the pass finished.
    func background(budget: Int?) async -> Int {
        let finished = await widgetPass(budget: budget)
        guard PhotoAccess.readable else { return finished }
        await Keeper(store: .shared).keepMissing(limit: budget)
        return finished
    }

    /// WidgetPass reads the widgets on the Home Screen itself and prepares their pools.
    private func widgetPass(budget: Int?) async -> Int {
        let store = Store.shared
        let configurations: [WidgetInfo]
        do {
            configurations = try await withCheckedThrowingContinuation { continuation in
                WidgetCenter.shared.getCurrentConfigurations { continuation.resume(with: $0) }
            }
        } catch {
            log.error("widget list failed: \(error.localizedDescription, privacy: .public)")
            return 0
        }
        let calendar = Calendar.current
        var widgets: [(family: Family, spec: PoolSpec, start: Int)] = []
        for info in configurations where info.kind == WidgetKinds.photo {
            let family = Family(info.family)
            guard let intent = info.widgetConfigurationIntent(of: PhotoWidgetIntent.self),
                  case .ready(let spec) = intent.resolve(family: family, store: store, calendar: calendar)
            else { continue }
            let copies = (try? Library.copies(spec, store: store)) ?? [:]
            guard PhotoAccess.readable || !copies.isEmpty else { continue }
            widgets.append((family, spec, intent.start ?? 0))
        }
        let jobs = Self.jobs(widgets)
        guard !jobs.isEmpty else { return 0 }
        let preparer = Preparer(store: store, calendar: calendar, metrics: store.deviceMetrics() ?? Background.fallbackMetrics)
        return await exclusive {
            await self.pass(jobs, preparer: preparer, priority: nil, budget: budget, report: { _ in }, poolChanged: { _ in })
        }
    }
}

/// Background schedules and runs Matboard's background work: a small top-up when iOS allows
/// app refresh, and larger redraws while the phone charges and sits unused.
enum Background {
    /// RefreshID names the top-up task.
    static let refreshID = "com.dcadolph.matboard.refresh"
    /// ProcessingID names the redraw task.
    static let processingID = "com.dcadolph.matboard.redraw"
    /// RedrawGap is how long after a finished redraw the next one may start. iOS would otherwise
    /// run it again every half hour all night.
    static let redrawGap: TimeInterval = 6 * 60 * 60
    /// FallbackMetrics sizes photos before the app has ever recorded its screen.
    static let fallbackMetrics = DeviceMetrics(width: 393, height: 852, scale: 3, isPad: false)

    /// Run is one background run, written to the background log for measurement.
    struct Run: Codable {
        /// Date is when the run started.
        var date: Date
        /// Kind is "refresh" or "processing".
        var kind: String
        /// Tasks counts photos prepared, drawn again, or dropped.
        var tasks: Int
        /// Seconds is how long the run took.
        var seconds: Double
        /// Expired is true when iOS ended the run early.
        var expired: Bool
    }

    /// Log records scheduling failures.
    private static let log = Logger(subsystem: "com.dcadolph.matboard", category: "background")

    /// Register hands iOS the background task handlers. It must run before launch finishes.
    static func register() {
        BGTaskScheduler.shared.register(forTaskWithIdentifier: refreshID, using: nil) { task in
            handle(task, kind: "refresh", budget: PoolPlan.backgroundBatch)
        }
        BGTaskScheduler.shared.register(forTaskWithIdentifier: processingID, using: nil) { task in
            handle(task, kind: "processing", budget: nil)
        }
    }

    /// Schedule asks iOS for the next top-up and the next redraw. RedrawGap holds the redraw back
    /// after a finished one, and is zero when work may be left over.
    static func schedule(redrawGap: TimeInterval = 0) {
        let refresh = BGAppRefreshTaskRequest(identifier: refreshID)
        refresh.earliestBeginDate = Date(timeIntervalSinceNow: 2 * 60 * 60)
        let processing = BGProcessingTaskRequest(identifier: processingID)
        processing.requiresExternalPower = true
        processing.requiresNetworkConnectivity = false
        if redrawGap > 0 {
            processing.earliestBeginDate = Date(timeIntervalSinceNow: redrawGap)
        }
        for request in [refresh, processing] as [BGTaskRequest] {
            do {
                try BGTaskScheduler.shared.submit(request)
            } catch {
                log.notice("schedule failed: \(request.identifier, privacy: .public): \(error.localizedDescription, privacy: .public)")
            }
        }
    }

    /// Handle runs one background task, ending early when iOS asks.
    private static func handle(_ task: BGTask, kind: String, budget: Int?) {
        schedule()
        let started = Date()
        let work = Task { @MainActor in await Refill.shared.background(budget: budget) }
        let expired = ExpiredFlag()
        task.expirationHandler = {
            expired.set()
            work.cancel()
        }
        Task {
            let tasks = await work.value
            if kind == "processing", !expired.value {
                schedule(redrawGap: redrawGap)
            }
            Store.shared.appendDiagnostic(
                Run(date: started, kind: kind, tasks: tasks, seconds: Date().timeIntervalSince(started), expired: expired.value),
                log: "background"
            )
            task.setTaskCompleted(success: !expired.value)
        }
    }
}

/// ExpiredFlag records that iOS ended a background task, read from another thread.
final class ExpiredFlag: @unchecked Sendable {
    /// Lock guards Flag.
    private let lock = NSLock()
    /// Flag is true once set.
    private var flag = false

    /// Value reports whether the flag is set.
    var value: Bool { lock.withLock { flag } }

    /// Set raises the flag.
    func set() { lock.withLock { flag = true } }
}
