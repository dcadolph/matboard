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
        /// Name looks up an existing photo's place again, without drawing it.
        case name(file: String)

        /// NeedsNewPhoto reports whether the task needs a photo chosen from the source.
        var needsNewPhoto: Bool {
            switch self {
            case .append, .replace: return true
            case .redraw, .drop, .name: return false
            }
        }

        /// Day is the On This Day day a new photo is for.
        var day: String? {
            switch self {
            case .append(let day), .replace(_, let day): return day
            case .redraw, .drop, .name: return nil
            }
        }
    }

    /// Shares is how many places each day of the On This Day window gets, today first.
    static let shares = [8, 6, 2, 2, 2, 2, 2]

    /// Day is one day of the On This Day window and the photos it still has to offer.
    struct Day: Equatable, Sendable {
        /// Key is the month and day.
        var key: String
        /// Available counts the day's photos the pool does not have.
        var available: Int
        /// Unshown counts those of them not used yet.
        var unshown: Int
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
        items: [PoolItem], goal: Goal, stale: Set<String>, shown: Shown, days: [Day], room: Int, limit: Int
    ) -> [Task] {
        guard limit > 0 else { return [] }
        let tasks = days.isEmpty
            ? plain(items: items, goal: goal, stale: stale, shown: shown, room: room)
            : daily(items: items, goal: goal, stale: stale, shown: shown, days: days, room: room)
        return Array(tasks.prefix(limit))
    }

    /// Names returns the lookups to try again. They come last, since they may well fail again, and leave out
    /// photos to be drawn again, which look up their own.
    private static func names(_ items: [PoolItem], stale: Set<String>) -> [Task] {
        items.filter { $0.unnamed == true && !stale.contains($0.file) }.map { .name(file: $0.file) }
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
                + names(items, stale: stale)
        case .roll:
            let used = items.indices.filter { shown.last[$0] != nil && !shown.current.contains($0) }
            return oldestShownFirst(used, shown: shown).map { .replace(file: items[$0].file, day: nil) }
        }
    }

    /// Daily plans an On This Day pool. New photos take the places of days that have passed, and what is left
    /// of those is dropped. Rolling swaps today's shown photos for others from today, while there are any not
    /// shown yet.
    private static func daily(
        items: [PoolItem], goal: Goal, stale: Set<String>, shown: Shown, days: [Day], room: Int
    ) -> [Task] {
        let window = Set(days.map(\.key))
        let passed = items.filter { !window.contains($0.dayKey ?? "") }.map(\.file)
        func arrivals(_ limit: Int) -> [Task] {
            let wanted = zip(days, needs(items: items, days: days)).flatMap { Array(repeating: $0.key, count: $1) }
            let count = max(0, min(limit, room, cap - items.count + passed.count))
            return wanted.prefix(count).enumerated().map { index, day in
                index < passed.count ? .replace(file: passed[index], day: day) : .append(day: day)
            }
        }
        switch goal {
        case .firstFill:
            return arrivals(firstFill - (items.count - passed.count))
        case .full:
            let old = items.filter { window.contains($0.dayKey ?? "") && stale.contains($0.file) }
            let new = arrivals(cap)
            return old.map { .redraw(file: $0.file) } + new + passed.dropFirst(new.count).map { .drop(file: $0) }
                + names(items.filter { window.contains($0.dayKey ?? "") }, stale: stale)
        case .roll:
            guard let today = days.first else { return [] }
            let used = items.indices.filter {
                items[$0].dayKey == today.key && shown.last[$0] != nil && !shown.current.contains($0)
            }
            return oldestShownFirst(used, shown: shown).prefix(today.unshown).map {
                .replace(file: items[$0].file, day: today.key)
            }
        }
    }

    /// Needs returns how many new photos each day should get. A day takes its share. Places it cannot fill go
    /// to the days after it in order, and then to the days before.
    private static func needs(items: [PoolItem], days: [Day]) -> [Int] {
        let have = days.map { day in items.filter { $0.dayKey == day.key }.count }
        var need = days.indices.map { index in
            min(days[index].available, max(0, (index < shares.count ? shares[index] : 0) - have[index]))
        }
        for index in days.indices where index < shares.count {
            var spare = max(0, shares[index] - have[index] - need[index])
            for other in Array(days.indices[(index + 1)...]) + Array(days.indices[..<index]) where spare > 0 {
                let more = min(spare, days[other].available - need[other])
                need[other] += more
                spare -= more
            }
        }
        return need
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
