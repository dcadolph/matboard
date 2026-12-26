import Foundation

/// CurrentPhoto works out which prepared photo a widget shows, for the widget and the app alike.
enum CurrentPhoto {
    /// Positions returns where the photos in play on date are in the pool: all of them, or for On This Day
    /// that day's, or the nearest day's ahead that has any.
    static func positions(_ manifest: PoolManifest, on date: Date, calendar: Calendar) -> [Int] {
        let all = Array(manifest.items.indices)
        guard manifest.spec.source.kind == .onThisDay else { return all }
        let held = Dictionary(grouping: all) { manifest.items[$0].dayKey ?? "" }
        return OnThisDay.window(from: date, calendar: calendar).lazy.compactMap { held[$0.key] }.first ?? []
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
