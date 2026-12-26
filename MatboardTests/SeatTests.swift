import XCTest

@testable import Matboard

/// SeatTests check that a pool can gain and lose photos without any widget's photo changing, and that only
/// photos that came up count as shown.
final class SeatTests: XCTestCase {
    /// Calendar is fixed so days do not depend on the machine's zone.
    private let calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "America/Chicago")!
        return calendar
    }()
    /// Start is when every pool is made, ten seconds into an hour.
    private let start = Date(timeIntervalSince1970: 3600 * 500_000 + 10)

    /// Hour returns the moment a number of hours after start.
    private func hour(_ count: Int) -> Date { start.addingTimeInterval(Double(count) * 3600) }

    /// Items returns prepared photos named by ids, for a day when one is given.
    private func items(_ ids: [String], day: String? = nil) -> [PoolItem] {
        ids.map {
            PoolItem(assetID: $0, file: "\($0).heic", date: nil, place: nil, dayKey: day, stamp: "s", bytes: 100)
        }
    }

    /// Names returns the photo names numbered in range.
    private func names(_ range: Range<Int>) -> [String] { range.map { "p\($0)" } }

    /// Pool returns a pool made at start, with a seat for each of starts.
    private func pool(
        _ items: [PoolItem], order: PhotoOrder = .newestFirst, starts: [Int], kind: SourceKind = .library
    ) -> PoolManifest {
        let spec = PoolSpec(
            source: Source(kind: kind, collectionID: ""),
            filter: SourceFilter(includeLivePhotos: true, skipScreenshots: true, orientation: .all),
            order: order, rotation: .interval(minutes: 60), look: .standard, shape: .square
        )
        var pool = PoolManifest(key: spec.key, spec: spec, createdAt: start, startSlot: 500_000, items: items)
        pool.seat(starts, offset: 0, now: start, calendar: calendar)
        return pool
    }

    /// Change returns a pool with other photos.
    private func change(_ pool: PoolManifest, to items: [PoolItem], at date: Date) -> PoolManifest {
        var next = pool
        next.items = items
        next.rearrange(from: pool, offset: 0, now: date, calendar: calendar)
        return next
    }

    /// Photo returns the photo a widget shows.
    private func photo(_ pool: PoolManifest, _ start: Int, at date: Date) -> String? {
        CurrentPhoto.item(pool, start: start, offset: 0, now: date, calendar: calendar)?.assetID
    }

    /// MakeStore returns an empty store.
    private func makeStore() -> Store {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        addTeardownBlock { try? FileManager.default.removeItem(at: root) }
        return Store(root: root)
    }

    /// TestPhotosStay checks no widget's photo changes as a pool grows and shrinks, in every order, many
    /// passes in.
    func testPhotosStay() {
        let starts = [71_204, 9, 40_777]
        for order in PhotoOrder.allCases {
            for wait in [0, 1, 5, 50] {
                var pool = pool(items(names(0..<3)), order: order, starts: starts)
                var now = start
                XCTAssertEqual(Set(starts.map { photo(pool, $0, at: now) }).count, 3, "\(order)")
                for (step, count) in [6, 24, 23].enumerated() {
                    now = now.addingTimeInterval(Double(wait) * 3600)
                    let before = starts.map { photo(pool, $0, at: now) }
                    var ids = names(0..<count)
                    if count == 23 {
                        let spare = names(0..<24).first { !before.contains($0) }
                        ids = names(0..<24).filter { $0 != spare }
                    }
                    pool = change(pool, to: items(ids), at: now)
                    XCTAssertEqual(starts.map { photo(pool, $0, at: now) }, before, "\(order), wait \(wait), step \(step)")
                }
            }
        }
    }

    /// TestInsertedInFront checks a photo put ahead of the others moves no widget.
    func testInsertedInFront() {
        let pool = pool(items(names(0..<4)), starts: [5, 8])
        let next = change(pool, to: items(["new"] + names(0..<4)), at: hour(2))
        XCTAssertEqual([5, 8].map { photo(next, $0, at: hour(2)) }, ["p2", "p3"])
        XCTAssertEqual([5, 8].map { photo(next, $0, at: hour(3)) }, ["p3", "new"])
    }

    /// TestPhotoGone checks a widget whose photo went takes the next one no other widget shows, or starts
    /// the next pass.
    func testPhotoGone() {
        let pool = pool(items(names(0..<5)), starts: [1, 2])
        XCTAssertEqual([1, 2].map { photo(pool, $0, at: start) }, ["p0", "p1"])
        let next = change(pool, to: items(["p1", "p2", "p3", "p4"]), at: start)
        XCTAssertEqual([1, 2].map { photo(next, $0, at: start) }, ["p2", "p1"])
        let last = change(pool, to: items(["p0", "p1", "p2", "p3"]), at: hour(3))
        XCTAssertEqual([1, 2].map { photo(last, $0, at: hour(3)) }, ["p3", "p0"])
    }

    /// TestCrowded checks widgets that had to share one photo part once there are enough, and not before.
    func testCrowded() {
        var pool = pool(items(["p0"]), starts: [4, 6, 9])
        XCTAssertEqual([4, 6, 9].map { photo(pool, $0, at: start) }, ["p0", "p0", "p0"])
        pool = change(pool, to: items(names(0..<2)), at: start)
        XCTAssertEqual([4, 6, 9].map { photo(pool, $0, at: start) }, ["p0", "p1", "p0"])
        pool = change(pool, to: items(names(0..<3)), at: start)
        XCTAssertEqual([4, 6, 9].map { photo(pool, $0, at: start) }, ["p0", "p1", "p2"])
        XCTAssertEqual(Set([4, 6, 9].map { photo(pool, $0, at: hour(7)) }).count, 3)
    }

    /// TestRefilled checks widgets spread out over a pool that lost every photo and was filled again.
    func testRefilled() {
        var pool = pool(items(names(0..<3)), starts: [4, 6])
        pool = change(pool, to: [], at: hour(8))
        XCTAssertNil(photo(pool, 4, at: hour(8)))
        pool = change(pool, to: items(["a", "b", "c"]), at: hour(9))
        XCTAssertEqual([4, 6].map { photo(pool, $0, at: hour(9)) }, ["a", "b"])
    }

    /// TestNewWidget checks a widget added later opens on the first photo no other widget shows, and
    /// leaves the others where they are.
    func testNewWidget() {
        var pool = pool(items(names(0..<6)), starts: [12])
        pool.seat([12, 30], offset: 0, now: hour(3), calendar: calendar)
        XCTAssertEqual([12, 30].map { photo(pool, $0, at: hour(3)) }, ["p3", "p0"])
        pool.seat([31], offset: 0, now: hour(3), calendar: calendar)
        XCTAssertEqual([12, 30, 31].map { photo(pool, $0, at: hour(3)) }, ["p3", "p0", "p1"])
    }

    /// TestUnseenNotShown checks photos that joined a pool after their turn passed do not count as shown,
    /// and photos that came up do.
    func testUnseenNotShown() {
        let pool = pool(items(names(0..<3)), starts: [7])
        let next = change(pool, to: items(["new"] + names(0..<3) + ["last"]), at: hour(1))
        func shown(_ hours: Int) -> [String] {
            let got = PoolPlan.lastShown(next, offset: 0, now: hour(hours), calendar: calendar)
            return got.last.keys.sorted().map { next.items[$0].assetID }
        }
        XCTAssertEqual(shown(1), ["p0", "p1"])
        XCTAssertEqual(shown(3), ["p0", "p1", "p2", "last"])
        XCTAssertEqual(shown(4), ["new", "p0", "p1", "p2", "last"])
    }

    /// TestShownToday checks an On This Day pool counts only photos that came up today.
    func testShownToday() {
        let midnight = calendar.startOfDay(for: hour(30))
        let day = OnThisDay.dayKey(midnight, calendar: calendar)
        let pool = pool(items(names(0..<8), day: day), starts: [3], kind: .onThisDay)
        let now = midnight.addingTimeInterval(2 * 3600 + 10)
        let got = PoolPlan.lastShown(pool, offset: 0, now: now, calendar: calendar)
        XCTAssertEqual(got.last.count, 3)
        XCTAssertEqual(got.current.count, 1)
    }

    /// TestNextSettles checks Next taps are remembered for a widget that never changes by itself.
    func testNextSettles() throws {
        let store = makeStore()
        var pool = pool(items(names(0..<6)), starts: [3], kind: .onThisDay)
        pool.spec.rotation = .manual
        pool.startSlot = 0
        pool.seats = [3: 0]
        for index in pool.items.indices { pool.items[index].dayKey = OnThisDay.dayKey(start, calendar: calendar) }
        try store.saveManifest(pool)
        for _ in 0..<2 { try store.advance(pool.key, now: start, calendar: calendar) }
        let after = try XCTUnwrap(try store.manifest(pool.key))
        let got = PoolPlan.lastShown(after, offset: 2, now: start, calendar: calendar)
        XCTAssertEqual(got.last, [0: 0, 1: 1, 2: 2])
        XCTAssertEqual(got.current, [2])
    }

    /// TestChange checks the store's one way to change a pool keeps every seat, deletes the files that left,
    /// and leaves a pool that does not exist alone.
    func testChange() throws {
        let store = makeStore()
        let pool = pool(items(names(0..<3)), starts: [2])
        let folder = store.poolDirectory(pool.key)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        for item in pool.items { try Data([1]).write(to: folder.appendingPathComponent(item.file)) }
        XCTAssertNil(try store.change(pool.key, now: start, calendar: calendar) { _ in XCTFail("no pool") })
        try store.saveManifest(pool)
        let after = try XCTUnwrap(try store.change(pool.key, seating: [2, 5], now: hour(1), calendar: calendar) {
            $0.items.removeFirst()
        })
        XCTAssertEqual([2, 5].map { photo(after, $0, at: hour(1)) }, ["p1", "p2"])
        XCTAssertEqual(try store.manifest(pool.key), after)
        let files = try FileManager.default.contentsOfDirectory(atPath: folder.path)
        XCTAssertEqual(Set(files), ["p1.heic", "p2.heic", "manifest.json"])
    }

    /// TestOldPool checks a pool file saved before seats existed still opens.
    func testOldPool() throws {
        let pool = pool(items(["a"]), starts: [])
        let data = try JSONEncoder().encode(pool)
        var fields = try XCTUnwrap(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        fields["seats"] = nil
        fields["since"] = nil
        var item = try XCTUnwrap((fields["items"] as? [[String: Any]])?.first)
        item["added"] = 4
        fields["items"] = [item]
        let got = try JSONDecoder().decode(PoolManifest.self, from: JSONSerialization.data(withJSONObject: fields))
        XCTAssertNil(got.seats)
        XCTAssertEqual(got.items.map(\.assetID), ["a"])
    }
}
