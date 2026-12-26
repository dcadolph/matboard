import UIKit
import XCTest

@testable import Matboard

/// ThisDayTests check how an On This Day pool shares its places among the days ahead, which day a widget
/// shows, and that every year gets a turn.
final class ThisDayTests: XCTestCase {
    /// Calendar is fixed so days do not depend on the machine's zone.
    private let calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "America/Chicago")!
        return calendar
    }()

    /// Moment returns a Chicago time in December 2026.
    private func moment(_ day: Int, _ hour: Int = 10) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: 12, day: day, hour: hour))!
    }

    /// Window returns the seven days from the 10th, each with a number of photos the pool does not have.
    private func window(_ available: [Int], unshown: Int = 99) -> [PoolPlan.Day] {
        available.enumerated().map { PoolPlan.Day(key: "12-\(10 + $0)", available: $1, unshown: min(unshown, $1)) }
    }

    /// Items returns count photos for a day in December.
    private func items(_ count: Int, day: Int) -> [PoolItem] {
        (0..<count).map {
            PoolItem(assetID: "\(day)-\($0)", file: "\(day)-\($0)", date: nil, place: nil, dayKey: String(format: "12-%02d", day), stamp: "", bytes: 100)
        }
    }

    /// Plan returns the tasks for a pool.
    private func plan(
        _ items: [PoolItem], _ goal: PoolPlan.Goal, _ days: [PoolPlan.Day], shown: PoolPlan.Shown = .none, room: Int = 99
    ) -> [PoolPlan.Task] {
        PoolPlan.tasks(items: items, goal: goal, stale: [], shown: shown, days: days, room: room, limit: 99)
    }

    /// Counts returns how many new photos tasks bring each day, in order.
    private func counts(_ tasks: [PoolPlan.Task]) -> [Int] {
        (10..<17).map { day in tasks.filter { $0.day == "12-\(day)" }.count }
    }

    /// TestShares checks today gets the most places, tomorrow fewer, and places a day cannot fill go to the
    /// days after it.
    func testShares() {
        let tests: [(available: [Int], want: [Int])] = [
            ([40, 40, 40, 40, 40, 40, 40], [8, 6, 2, 2, 2, 2, 2]), // Test 0: Enough everywhere.
            ([3, 40, 40, 40, 40, 40, 40], [3, 11, 2, 2, 2, 2, 2]), // Test 1: Today's places go to tomorrow.
            ([3, 8, 40, 40, 40, 40, 40], [3, 8, 5, 2, 2, 2, 2]), // Test 2: And then to the day after.
            ([40, 0, 0, 0, 0, 0, 0], [24, 0, 0, 0, 0, 0, 0]), // Test 3: One day has them all.
            ([40, 6, 2, 2, 2, 2, 0], [10, 6, 2, 2, 2, 2, 0]), // Test 4: The last day's go to today.
            ([1, 1, 0, 0, 0, 0, 1], [1, 1, 0, 0, 0, 0, 1]), // Test 5: Fewer photos than places.
        ]
        for (testNum, test) in tests.enumerated() {
            XCTAssertEqual(counts(plan([], .full, window(test.available))), test.want, "test \(testNum)")
        }
        XCTAssertEqual(counts(plan([], .firstFill, window([4, 9, 9, 9, 9, 9, 9]))), [4, 2, 0, 0, 0, 0, 0])
    }

    /// TestMidnight checks today grows to its full share in a full pool, in place of the day that passed.
    func testMidnight() {
        let shares = [8, 6, 2, 2, 2, 2, 2]
        let pool = shares.enumerated().flatMap { items($1, day: 9 + $0) }
        XCTAssertEqual(pool.count, PoolPlan.cap)
        let tasks = plan(pool, .full, window(Array(repeating: 20, count: 7)))
        XCTAssertEqual(counts(tasks), [2, 4, 0, 0, 0, 0, 2])
        let replaced = tasks.compactMap { task -> String? in
            if case .replace(let file, _) = task { return file }
            return nil
        }
        XCTAssertEqual(Set(replaced), Set(items(8, day: 9).map(\.file)))
        XCTAssertEqual(tasks.count, 8)
    }

    /// TestWeekAway checks a pool of nothing but passed days is filled again for all seven days.
    func testWeekAway() {
        let pool = items(20, day: 1) + items(4, day: 2)
        let tasks = plan(pool, .full, window(Array(repeating: 20, count: 7)))
        XCTAssertEqual(counts(tasks), [8, 6, 2, 2, 2, 2, 2])
        let few = plan(pool, .full, window([1, 0, 0, 0, 0, 0, 0]))
        XCTAssertEqual(counts(few), [1, 0, 0, 0, 0, 0, 0])
        XCTAssertEqual(few.filter { if case .drop = $0 { return true } else { return false } }.count, 23)
    }

    /// TestRollToday checks today's shown photos are replaced only while today has photos not shown yet, and
    /// the one on screen never is.
    func testRollToday() {
        let pool = items(4, day: 10) + items(2, day: 11)
        let shown = PoolPlan.Shown(last: [0: 1, 1: 2, 2: 3, 4: 1], current: [2])
        let days = window([9, 9, 9, 9, 9, 9, 9])
        XCTAssertEqual(
            plan(pool, .roll, days, shown: shown),
            [.replace(file: "10-0", day: "12-10"), .replace(file: "10-1", day: "12-10")]
        )
        XCTAssertEqual(plan(pool, .roll, window([9], unshown: 1), shown: shown).count, 1)
        XCTAssertEqual(plan(pool, .roll, window([9], unshown: 0), shown: shown), [])
    }

    /// TestSpread checks one photo comes from each year before a second from any, counting what the pool has.
    func testSpread() {
        let years = Array(repeating: 2020, count: 40) + [2019, 2018, 2017, 2016, 2015]
        XCTAssertEqual(OnThisDay.spread(years, held: [:]).prefix(8), [0, 40, 41, 42, 43, 44, 1, 2])
        XCTAssertEqual(OnThisDay.spread([2020, 2020, 2019], held: [2020: 1]), [2, 0, 1])
    }

    /// TestNearestDay checks a day with no photos shows only the nearest day ahead that has some, a day with
    /// its own photos wins at midnight, and passed days never show.
    func testNearestDay() {
        let spec = PoolSpec(
            source: Source(kind: .onThisDay, collectionID: ""),
            filter: SourceFilter(includeLivePhotos: true, skipScreenshots: true, orientation: .all),
            order: .newestFirst, rotation: .manual, look: .standard, shape: .square
        )
        let pool = PoolManifest(
            key: spec.key, spec: spec, createdAt: moment(9), startSlot: 0,
            items: items(3, day: 9) + items(2, day: 11) + items(2, day: 13)
        )
        func days(_ date: Date) -> Set<String?> {
            Set(CurrentPhoto.items(pool, on: date, calendar: calendar).map(\.dayKey))
        }
        XCTAssertEqual(days(moment(9)), ["12-09"])
        XCTAssertEqual(days(moment(10)), ["12-11"])
        XCTAssertEqual(days(moment(11, 0)), ["12-11"])
        XCTAssertEqual(days(moment(12)), ["12-13"])
        XCTAssertEqual(days(moment(14)), [])
        XCTAssertEqual(days(moment(2)), [])
    }

    /// TestMidnightEntries checks the widget gets an entry at midnight however often it changes, and always
    /// one for the next change, even on the 25-hour day.
    func testMidnightEntries() {
        let now = moment(10, 12), midnight = moment(11, 0)
        let tests: [(rotation: Rotation, want: [Date])] = [
            (.manual, [now, midnight]), // Test 0: Never changes by itself.
            (.daily(hour: 7, minute: 0), [now, midnight, moment(11, 7)]), // Test 1: Once a day.
            (.daily(hour: 0, minute: 0), [now, midnight]), // Test 2: At midnight itself.
        ]
        for (testNum, test) in tests.enumerated() {
            let got = Schedule.dates(from: now, rotation: test.rotation, midnights: true, calendar: calendar)
            XCTAssertEqual(got, test.want, "test \(testNum)")
        }
        let six = Schedule.dates(from: now, rotation: .interval(minutes: 360), midnights: true, calendar: calendar)
        XCTAssertTrue(six.contains(midnight))
        XCTAssertEqual(six, six.sorted())
        XCTAssertEqual(Set(six).count, 5)
        let long = calendar.date(from: DateComponents(year: 2026, month: 11, day: 1, hour: 0, minute: 30))!
        let next = calendar.date(from: DateComponents(year: 2026, month: 11, day: 2, hour: 0, minute: 0))!
        XCTAssertEqual(
            Schedule.dates(from: long.addingTimeInterval(-1800), rotation: .daily(hour: 0, minute: 0), calendar: calendar).last,
            next
        )
    }

    /// TestQuickFillAhead checks the widget's own fill goes on to the next day that has photos.
    func testQuickFillAhead() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        addTeardownBlock { try? FileManager.default.removeItem(at: root) }
        let store = Store(root: root)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let size = CGSize(width: 40, height: 40)
        let data = UIGraphicsImageRenderer(size: size, format: format).pngData { $0.fill(CGRect(origin: .zero, size: size)) }
        let copy = KeptPhoto(
            assetID: "a", file: "a.png", date: nil, latitude: nil, longitude: nil, place: nil, width: 40, height: 40,
            provisional: false
        )
        try store.addKept(copy, data: data)
        PhotoAccess.testStatus = .authorized
        addTeardownBlock { PhotoAccess.testStatus = nil }
        let spec = PoolSpec(
            source: Source(kind: .onThisDay, collectionID: ""),
            filter: SourceFilter(includeLivePhotos: true, skipScreenshots: true, orientation: .all),
            order: .newestFirst, rotation: .manual, look: .standard, shape: .square
        )
        // A pool of passed days counts as empty.
        try store.saveManifest(PoolManifest(
            key: spec.key, spec: spec, createdAt: moment(1), startSlot: 0, items: items(2, day: 1)
        ))
        var asked: [String] = []
        func fill(_ wanted: String) async -> QuickFill.Outcome {
            asked = []
            return await QuickFill.fill(
                spec, family: .small, target: size, store: store, now: moment(10), calendar: calendar
            ) { day in
                let key = day.map { OnThisDay.dayKey($0, calendar: self.calendar) } ?? ""
                asked.append(key)
                return (key == wanted ? [Chosen(photo: .kept(copy), again: false, fresh: false)] : [], [])
            }
        }
        let none = await fill("06-01")
        XCTAssertEqual(none, .nothingMatches)
        XCTAssertEqual(asked.count, 7)
        let some = await fill("12-12")
        XCTAssertEqual(some, .filled)
        XCTAssertEqual(asked, ["12-10", "12-11", "12-12"])
        XCTAssertEqual(try store.manifest(spec.key)?.items.map(\.dayKey), ["12-12"])
    }
}
