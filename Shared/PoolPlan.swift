import CoreGraphics
import Foundation

/// PoolPlan decides what a pool needs next: new photos, photos drawn again, photos replaced, or
/// photos dropped. It reads only the manifest and the clock, so the app, background work, and
/// tests share it.
enum PoolPlan {
    /// Cap is the most photos a pool holds.
    static let cap = 24
    /// FirstFill is how many photos every widget gets before any pool fills further.
    static let firstFill = 6
    /// PoolBytesCap is the most disk one pool may use.
    static let poolBytesCap = 6_000_000
    /// TotalBytesCap is the most disk Matboard may use in all.
    static let totalBytesCap = 40_000_000
    /// BackgroundBatch is about how many photos one background refresh prepares.
    static let backgroundBatch = 12

    /// Goal is how far one pass takes a pool.
    enum Goal: Equatable, Sendable {
        /// FirstFill brings a pool up to FirstFill photos.
        case firstFill
        /// Full draws out-of-date photos again, fills the pool, and drops expired days.
        case full
        /// Roll replaces the photos shown longest ago with new ones.
        case roll
    }

    /// Task is one unit of work on a pool. Existing photos are named by file, since positions
    /// move when other work lands first.
    enum Task: Equatable, Sendable {
        /// Append adds a new photo, for a day when the pool is On This Day.
        case append(day: String?)
        /// Redraw draws an existing photo again with the current drawing.
        case redraw(file: String)
        /// Replace swaps an existing photo for a new one.
        case replace(file: String, day: String?)
        /// Drop removes a photo without a replacement.
        case drop(file: String)

        /// NeedsNewPhoto reports whether the task needs a photo chosen from the source.
        var needsNewPhoto: Bool {
            switch self {
            case .append, .replace: return true
            case .redraw, .drop: return false
            }
        }

        /// Day is the On This Day day a new photo is for.
        var day: String? {
            switch self {
            case .append(let day), .replace(_, let day): return day
            case .redraw, .drop: return nil
            }
        }
    }

    /// Shown is what a pool's widgets have shown: the last tick each photo came up, by position,
    /// and the positions on screen now.
    struct Shown: Equatable, Sendable {
        /// Last maps a position to the tick it last came up.
        var last: [Int: Int]
        /// Current holds the positions some widget shows now.
        var current: Set<Int>

        /// None is what a pool that has shown nothing has.
        static let none = Shown(last: [:], current: [])
    }

    /// Stamp names how a photo was drawn: the drawing version, the pixel size, the focus point the crop kept
    /// in view, and when the photo itself was last edited. Quick marks a photo that still has to be drawn
    /// again.
    static func stamp(target: CGSize, focus: FocusPoint? = nil, edited: Date? = nil, quick: Bool = false) -> String {
        var stamp = "r\(PoolSpec.renderVersion)-\(Int(target.width))x\(Int(target.height))"
        if let focus { stamp += String(format: "-f%.4f,%.4f", focus.x, focus.y) }
        if let edited { stamp += "-e\(Int(edited.timeIntervalSince1970.rounded(.down)))" }
        return quick ? stamp + "-q" : stamp
    }

    /// Target returns the pixel size a pool is drawn at: the largest among its widgets.
    static func target(families: Set<Family>, metrics: DeviceMetrics) -> CGSize {
        let sizes = families.map { metrics.pixelSize(for: $0) }
        return sizes.max { $0.width * $0.height < $1.width * $1.height } ?? metrics.pixelSize(for: .small)
    }

    /// LastShown works out which photos have come up and when, across every widget with a seat. It adds what
    /// came up since the pool last wrote it down to what was written. An On This Day pool's photos change at
    /// midnight, so there it looks back no further than today. Offset is the pool's own.
    static func lastShown(_ manifest: PoolManifest, offset: Int, now: Date, calendar: Calendar) -> Shown {
        let positions = CurrentPhoto.positions(manifest, on: now, calendar: calendar)
        let ids = positions.map { manifest.items[$0].assetID }
        var shown = Shown.none
        for (position, item) in manifest.items.enumerated() { shown.last[position] = item.shown }
        guard !ids.isEmpty, let seats = manifest.seats else { return shown }
        let tick = manifest.tick(at: now, offset: offset, calendar: calendar)
        var reach = min(2 * ids.count, tick - (manifest.since ?? 0) + 1)
        if manifest.spec.source.kind == .onThisDay {
            let midnight = manifest.tick(at: calendar.startOfDay(for: now), offset: offset, calendar: calendar)
            reach = min(reach, tick - midnight + 1)
        }
        for shift in Set(seats.values) {
            for back in 0..<max(1, reach) {
                let step = tick + shift - back
                if back > 0, step < 0 { break }
                let position = positions[Schedule.index(step: step, ids: ids, reshuffle: manifest.reshuffles)]
                if back == 0 { shown.current.insert(position) }
                shown.last[position] = max(shown.last[position] ?? Int.min, tick - back)
            }
        }
        return shown
    }

    /// Tasks returns the work that takes a pool to goal, at most limit tasks. Room caps how many
    /// photos may be added. Stale holds the files to draw again. Days lists the On This Day window, today first, and is empty for
    /// other sources.
    static func tasks(
        items: [PoolItem], goal: Goal, stale: Set<String>, shown: Shown, days: [String], room: Int, limit: Int
    ) -> [Task] {
        guard limit > 0 else { return [] }
        let tasks = days.isEmpty
            ? plain(items: items, goal: goal, stale: stale, shown: shown, room: room)
            : daily(items: items, goal: goal, stale: stale, days: days, room: room)
        return Array(tasks.prefix(limit))
    }

    /// Plain plans a pool that is not On This Day.
    private static func plain(items: [PoolItem], goal: Goal, stale: Set<String>, shown: Shown, room: Int) -> [Task] {
        let space = max(0, min(room, cap - items.count))
        switch goal {
        case .firstFill:
            return Array(repeating: .append(day: nil), count: min(space, max(0, firstFill - items.count)))
        case .full:
            let old = oldestShownFirst(items.indices.filter { stale.contains(items[$0].file) }, shown: shown)
            return old.map { .redraw(file: items[$0].file) } + Array(repeating: .append(day: nil), count: space)
        case .roll:
            let used = items.indices.filter { shown.last[$0] != nil && !shown.current.contains($0) }
            return oldestShownFirst(used, shown: shown).map { .replace(file: items[$0].file, day: nil) }
        }
    }

    /// Daily plans an On This Day pool. Each day in the window gets an equal share of the pool,
    /// and days that have passed are dropped once the days ahead are filled.
    private static func daily(items: [PoolItem], goal: Goal, stale: Set<String>, days: [String], room: Int) -> [Task] {
        let perDay = max(1, cap / days.count)
        var have: [String: Int] = [:]
        for item in items {
            if let day = item.dayKey { have[day, default: 0] += 1 }
        }
        var space = max(0, room)
        func appends(for day: String) -> [Task] {
            let count = min(space, max(0, perDay - (have[day] ?? 0)))
            space -= count
            return Array(repeating: .append(day: day), count: count)
        }
        switch goal {
        case .firstFill:
            return days.first.map(appends) ?? []
        case .full:
            let window = Set(days)
            let expired = items.filter { !window.contains($0.dayKey ?? "") }
            let old = items.filter { window.contains($0.dayKey ?? "") && stale.contains($0.file) }
            return old.map { .redraw(file: $0.file) } + days.flatMap(appends) + expired.map { .drop(file: $0.file) }
        case .roll:
            return []
        }
    }

    /// OldestShownFirst orders positions by when they last came up, oldest first, then the ones
    /// never shown, then the ones on screen now.
    private static func oldestShownFirst(_ positions: [Int], shown: Shown) -> [Int] {
        positions.sorted { left, right in
            func rank(_ position: Int) -> (Int, Int, Int) {
                if shown.current.contains(position) { return (2, 0, position) }
                if let step = shown.last[position] { return (0, step, position) }
                return (1, 0, position)
            }
            return rank(left) < rank(right)
        }
    }

    /// Room returns how many photos a pool may add before it passes its byte cap, judged by the
    /// average size of the photos it holds. FreeTotal is what is left under the total cap.
    static func room(items: [PoolItem], freeTotal: Int) -> Int {
        let bytes = items.reduce(0) { $0 + $1.bytes }
        let free = min(poolBytesCap - bytes, freeTotal)
        guard free > 0 else { return 0 }
        guard !items.isEmpty, bytes > 0 else { return cap }
        return free / max(1, bytes / items.count)
    }

    /// DropOrder returns the files to drop so the pool fits under byte cap, photos shown
    /// longest ago first. It always keeps at least one photo.
    static func dropOrder(items: [PoolItem], shown: Shown, byteCap: Int) -> [String] {
        var bytes = items.reduce(0) { $0 + $1.bytes }
        var dropped: [String] = []
        let order = oldestShownFirst(Array(items.indices.reversed()), shown: shown)
        for position in order where bytes > byteCap && items.count - dropped.count > 1 {
            dropped.append(items[position].file)
            bytes -= items[position].bytes
        }
        return dropped
    }
}
