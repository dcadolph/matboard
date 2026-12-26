import Foundation

/// CurrentPhoto works out which prepared photo a widget shows, for the widget and the app alike.
enum CurrentPhoto {
    /// Positions returns where the photos in play on date are in the pool: that day's for On This Day,
    /// otherwise all of them.
    static func positions(_ manifest: PoolManifest, on date: Date, calendar: Calendar) -> [Int] {
        let all = Array(manifest.items.indices)
        guard manifest.spec.source.kind == .onThisDay else { return all }
        let day = OnThisDay.dayKey(date, calendar: calendar)
        let today = all.filter { manifest.items[$0].dayKey == day }
        return today.isEmpty ? all : today
    }

    /// Items returns the photos in play on date.
    static func items(_ manifest: PoolManifest, on date: Date, calendar: Calendar) -> [PoolItem] {
        positions(manifest, on: date, calendar: calendar).map { manifest.items[$0] }
    }

    /// Item returns the photo the widget with a hidden start shows at now, or nil when the pool is empty.
    /// Offset is the pool's own.
    static func item(_ manifest: PoolManifest, start: Int, offset: Int, now: Date, calendar: Calendar) -> PoolItem? {
        let list = items(manifest, on: now, calendar: calendar)
        guard !list.isEmpty else { return nil }
        let step = manifest.tick(at: now, offset: offset, calendar: calendar) + (manifest.seats?[start] ?? 0)
        return list[Schedule.index(step: step, ids: list.map(\.assetID), reshuffle: manifest.reshuffles)]
    }
}
