import CoreGraphics
import XCTest

@testable import Matboard

/// PoolPlanTests check what a pool is asked to do next.
final class PoolPlanTests: XCTestCase {
    /// Items returns count items drawn with stamp, each of the given size.
    private func items(_ count: Int, stamp: String = "s", bytes: Int = 100, day: String? = nil) -> [PoolItem] {
        (0..<count).map {
            PoolItem(assetID: "a\($0)", file: "f\($0)", date: nil, place: nil, dayKey: day, stamp: stamp, bytes: bytes)
        }
    }

    /// TestFirstFill checks a pool is brought up to FirstFill photos and no further.
    func testFirstFill() {
        let tests: [(have: Int, room: Int, want: Int)] = [
            (0, 24, 6), // Test 0: An empty pool gets six.
            (4, 24, 2), // Test 1: A partial pool is topped up.
            (6, 24, 0), // Test 2: A pool with six needs nothing.
            (0, 2, 2), // Test 3: Room limits the appends.
        ]
        for (testNum, test) in tests.enumerated() {
            let got = PoolPlan.tasks(
                items: items(test.have), goal: .firstFill, stale: [], shown: .none, days: [], room: test.room, limit: 99
            )
            XCTAssertEqual(got, Array(repeating: .append(day: nil), count: test.want), "test \(testNum)")
        }
    }

    /// TestFull checks stale photos are drawn again, shown longest ago first, then the pool fills.
    func testFull() {
        let pool = items(4)
        let shown = PoolPlan.Shown(last: [1: 9, 3: 2], current: [1])
        let got = PoolPlan.tasks(items: pool, goal: .full, stale: ["f1", "f3"], shown: shown, days: [], room: 99, limit: 99)
        XCTAssertEqual(Array(got.prefix(2)), [.redraw(file: "f3"), .redraw(file: "f1")])
        XCTAssertEqual(got.count, 2 + PoolPlan.cap - 4)
        let limited = PoolPlan.tasks(items: pool, goal: .full, stale: ["f1", "f3"], shown: shown, days: [], room: 99, limit: 3)
        XCTAssertEqual(limited, [.redraw(file: "f3"), .redraw(file: "f1"), .append(day: nil)])
    }

    /// TestRoll checks shown photos are replaced oldest first, never the one on screen.
    func testRoll() {
        let shown = PoolPlan.Shown(last: [0: 5, 1: 3, 2: 7], current: [2])
        let got = PoolPlan.tasks(items: items(4), goal: .roll, stale: [], shown: shown, days: [], room: 0, limit: 99)
        XCTAssertEqual(got, [.replace(file: "f1", day: nil), .replace(file: "f0", day: nil)])
    }

    /// TestDaily checks On This Day fills today first, then the window, then drops past days.
    func testDaily() {
        let days = ["12-18", "12-19"]
        let perDay = PoolPlan.cap / days.count
        let pool = items(2, day: "12-17") + items(1, day: "12-18").map {
            var item = $0
            item.file = "t0"
            return item
        }
        let first = PoolPlan.tasks(items: pool, goal: .firstFill, stale: [], shown: .none, days: days, room: 99, limit: 99)
        XCTAssertEqual(first, Array(repeating: .append(day: "12-18"), count: perDay - 1))
        let full = PoolPlan.tasks(items: pool, goal: .full, stale: ["t0", "f0"], shown: .none, days: days, room: 99, limit: 99)
        XCTAssertEqual(full.first, .redraw(file: "t0"))
        XCTAssertEqual(full.filter { $0 == .append(day: "12-19") }.count, perDay)
        XCTAssertEqual(Array(full.suffix(2)), [.drop(file: "f0"), .drop(file: "f1")])
        XCTAssertEqual(PoolPlan.tasks(items: pool, goal: .roll, stale: [], shown: .none, days: days, room: 99, limit: 99), [])
    }

    /// Hourly returns a pool of count photos made at hour zero that changes every hour.
    private func hourly(_ count: Int, order: PhotoOrder = .newestFirst, seats: [Int: Int]?) -> PoolManifest {
        let spec = PoolSpec(
            source: Source(kind: .library, collectionID: ""),
            filter: SourceFilter(includeLivePhotos: true, skipScreenshots: true, orientation: .all),
            order: order, rotation: .interval(minutes: 60), look: .standard, shape: .square
        )
        return PoolManifest(
            key: spec.key, spec: spec, createdAt: hour(0), startSlot: 0, items: items(count), seats: seats
        )
    }

    /// Hour returns a moment just inside an hour.
    private func hour(_ number: Int) -> Date { Date(timeIntervalSince1970: Double(number) * 3600 + 10) }

    /// TestLastShown checks which positions have come up and which is on screen.
    func testLastShown() {
        let calendar = Calendar(identifier: .gregorian)
        let tests: [(seats: [Int: Int]?, since: Int?, noted: [Int: Int], wantLast: [Int: Int], wantCurrent: Set<Int>)] = [
            ([9: 0], nil, [:], [0: 0, 1: 1, 2: 2, 3: 3], [3]), // Test 0: Four hours into a pool of five.
            ([9: 0, 8: 1], nil, [:], [0: 0, 1: 1, 2: 2, 3: 3, 4: 3], [3, 4]), // Test 1: Two widgets a step apart.
            (nil, nil, [:], [:], []), // Test 2: No widget has a seat.
            ([9: 0], 2, [:], [2: 2, 3: 3], [3]), // Test 3: Only what came up since it was last written down.
            ([9: 0], 3, [0: 0, 3: 1], [0: 0, 3: 3], [3]), // Test 4: What was written down counts too.
            ([9: 0], 7, [:], [3: 3], [3]), // Test 5: The clock went back.
        ]
        for (testNum, test) in tests.enumerated() {
            var pool = hourly(5, seats: test.seats)
            pool.since = test.since
            for (position, tick) in test.noted { pool.items[position].shown = tick }
            let got = PoolPlan.lastShown(pool, offset: 0, now: hour(3), calendar: calendar)
            XCTAssertEqual(got.last, test.wantLast, "test \(testNum)")
            XCTAssertEqual(got.current, test.wantCurrent, "test \(testNum)")
        }
    }

    /// TestRollSettles checks a pool that has gone round many times stops rolling once its shown
    /// photos were replaced, and rolls only the photos shown since.
    func testRollSettles() {
        let calendar = Calendar(identifier: .gregorian)
        var pool = hourly(PoolPlan.cap, order: .shuffle, seats: [5: 0])
        func roll(at tick: Int) -> Int {
            let shown = PoolPlan.lastShown(pool, offset: 0, now: hour(tick), calendar: calendar)
            let tasks = PoolPlan.tasks(items: pool.items, goal: .roll, stale: [], shown: shown, days: [], room: 0, limit: 99)
            for case .replace(let file, _) in tasks {
                guard let index = pool.items.firstIndex(where: { $0.file == file }) else { continue }
                let old = pool
                pool.items[index].file += "n"
                pool.items[index].assetID += "n"
                pool.items[index].shown = nil
                pool.rearrange(from: old, offset: 0, now: hour(tick), calendar: calendar)
            }
            return tasks.count
        }
        XCTAssertEqual(roll(at: 100), PoolPlan.cap - 1)
        XCTAssertEqual(roll(at: 100), 0)
        XCTAssertEqual(roll(at: 101), 1)
        XCTAssertEqual(roll(at: 101), 0)
        XCTAssertLessThanOrEqual(roll(at: 104), 3)
    }

    /// TestDropOrder checks a pool over its cap drops photos shown longest ago and keeps one.
    func testDropOrder() {
        let shown = PoolPlan.Shown(last: [0: 4, 1: 1, 2: 6], current: [2])
        XCTAssertEqual(PoolPlan.dropOrder(items: items(3), shown: shown, byteCap: 150), ["f1", "f0"])
        XCTAssertEqual(PoolPlan.dropOrder(items: items(3), shown: shown, byteCap: 0), ["f1", "f0"])
        XCTAssertEqual(PoolPlan.dropOrder(items: items(3), shown: shown, byteCap: 300), [])
    }

    /// TestOverCap checks a full pool of large photos holds fewer of them, dropping the one shown
    /// longest ago, keeps every photo on screen, and does not add the dropped one's place back.
    func testOverCap() {
        let pool = items(PoolPlan.cap, bytes: 256_027)
        let shown = PoolPlan.Shown(last: [0: 1, 1: 2, 5: 3, 6: 4], current: [0, 6])
        XCTAssertEqual(PoolPlan.dropOrder(items: pool, shown: shown, byteCap: PoolPlan.poolBytesCap), ["f1"])
        let left = pool.filter { $0.file != "f1" }
        XCTAssertLessThanOrEqual(left.reduce(0) { $0 + $1.bytes }, PoolPlan.poolBytesCap)
        XCTAssertEqual(PoolPlan.room(items: left, freeTotal: PoolPlan.totalBytesCap), 0)
        let tight = PoolPlan.dropOrder(items: pool, shown: shown, byteCap: 2 * 256_027)
        XCTAssertEqual(tight.count, PoolPlan.cap - 2)
        XCTAssertTrue(Set(tight).isDisjoint(with: ["f0", "f6"]))
    }

    /// TestRoom checks how many photos fit under the byte caps.
    func testRoom() {
        XCTAssertEqual(PoolPlan.room(items: [], freeTotal: PoolPlan.totalBytesCap), PoolPlan.cap)
        XCTAssertEqual(PoolPlan.room(items: items(2, bytes: 1_000_000), freeTotal: PoolPlan.totalBytesCap), 4)
        XCTAssertEqual(PoolPlan.room(items: items(2, bytes: 1_000_000), freeTotal: 1_500_000), 1)
        XCTAssertEqual(PoolPlan.room(items: items(6, bytes: 1_000_000), freeTotal: PoolPlan.totalBytesCap), 0)
    }

    /// TestStampAndTarget checks stamps name the drawing and pools take their largest widget's size.
    func testStampAndTarget() {
        let metrics = DeviceMetrics(width: 402, height: 874, scale: 3, isPad: false)
        let small = metrics.pixelSize(for: .small)
        let large = metrics.pixelSize(for: .large)
        XCTAssertEqual(PoolPlan.target(families: [.small, .large], metrics: metrics), large)
        XCTAssertEqual(PoolPlan.target(families: [.small], metrics: metrics), small)
        XCTAssertNotEqual(PoolPlan.stamp(target: small), PoolPlan.stamp(target: large))
        XCTAssertNotEqual(PoolPlan.stamp(target: small), PoolPlan.stamp(target: small, quick: true))
        let point = FocusPoint(x: 0.5, y: 0.25), edited = Date(timeIntervalSince1970: 100.4)
        XCTAssertNotEqual(PoolPlan.stamp(target: small), PoolPlan.stamp(target: small, focus: point))
        XCTAssertNotEqual(PoolPlan.stamp(target: small), PoolPlan.stamp(target: small, edited: edited))
        XCTAssertEqual(
            PoolPlan.stamp(target: small, edited: edited),
            PoolPlan.stamp(target: small, edited: Date(timeIntervalSince1970: 100.9))
        )
    }

    /// TestJobs checks widgets of one shape and look share a pool.
    @MainActor
    func testJobs() {
        func spec(_ family: Family) -> PoolSpec {
            PoolSpec(
                source: Source(kind: .library, collectionID: ""),
                filter: SourceFilter(includeLivePhotos: true, skipScreenshots: true, orientation: .all),
                order: .shuffle, rotation: .interval(minutes: 60), look: .standard, shape: family.shape
            )
        }
        let jobs = Refill.jobs([(.small, spec(.small), 3), (.large, spec(.large), 9), (.medium, spec(.medium), 1)])
        XCTAssertEqual(jobs.count, 2)
        XCTAssertEqual(jobs[spec(.small).key]?.families, [.small, .large])
        XCTAssertEqual(jobs[spec(.small).key]?.starts, [3, 9])
    }
}
