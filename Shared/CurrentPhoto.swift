import Foundation

/// CurrentPhoto works out which prepared photo a widget shows, for the widget and the app alike.
enum CurrentPhoto {
    /// Items returns the photos in play on date: that day's for On This Day, otherwise all of them.
    static func items(_ manifest: PoolManifest, kind: SourceKind, on date: Date, calendar: Calendar) -> [PoolItem] {
        guard kind == .onThisDay else { return manifest.items }
        let day = OnThisDay.dayKey(date, calendar: calendar)
        let today = manifest.items.filter { $0.dayKey == day }
        return today.isEmpty ? manifest.items : today
    }

    /// Item returns the photo shown at now, or nil when the pool is empty. Offset is the pool's
    /// own offset plus the widget's hidden start.
    static func item(
        _ manifest: PoolManifest, spec: PoolSpec, offset: Int, now: Date, calendar: Calendar
    ) -> PoolItem? {
        let list = items(manifest, kind: spec.source.kind, on: now, calendar: calendar)
        guard !list.isEmpty else { return nil }
        let slot = Schedule.slot(at: now, rotation: spec.rotation, calendar: calendar)
        let position = Schedule.index(
            slot: slot, offset: offset, startSlot: manifest.startSlot, count: list.count,
            reshuffle: spec.order == .shuffle
        )
        return list[position]
    }
}
