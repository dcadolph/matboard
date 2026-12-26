import CoreLocation
import UIKit
import XCTest

@testable import Matboard

/// ChoosingTests check which photos a pool takes next and where they go. The photos are copies in a Kept
/// set, so no library is needed. They are named by age: a higher number is a newer photo.
final class ChoosingTests: XCTestCase {
    /// SetID names the one set.
    private let setID = UUID()
    /// Now is when every test runs. The pools change only by Next taps.
    private let now = Date(timeIntervalSince1970: 1_790_000_000)

    /// MakeStore returns a store whose Kept set holds photos of the given ages.
    private func makeStore(_ ages: [Int]) throws -> Store {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        addTeardownBlock { try? FileManager.default.removeItem(at: root) }
        let store = Store(root: root)
        try hold(ages, store)
        return store
    }

    /// Hold makes the set hold just the photos of the given ages, and copies those it has no copy of.
    private func hold(_ ages: [Int], _ store: Store) throws {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let size = CGSize(width: 40, height: 40)
        let data = UIGraphicsImageRenderer(size: size, format: format).pngData { $0.fill(CGRect(origin: .zero, size: size)) }
        for age in ages {
            try store.addKept(KeptPhoto(
                assetID: "p\(age)", file: "p\(age).png", date: Date(timeIntervalSince1970: Double(age) * 1000),
                latitude: nil, longitude: nil, place: nil, width: 40, height: 40, provisional: false
            ), data: data)
        }
        let items = ages.map { SetItem(assetID: "p\($0)", focus: nil) }
        try store.saveSets([PhotoSet(id: setID, name: "Set", items: items, keep: true)])
    }

    /// Job returns the set's pool for widgets with the given starts.
    private func job(_ order: PhotoOrder = .newestFirst, starts: [Int] = [1]) -> PoolJob {
        PoolJob(
            spec: PoolSpec(
                source: Source(kind: .handPicked, collectionID: setID.uuidString),
                filter: SourceFilter(includeLivePhotos: true, skipScreenshots: false, orientation: .all),
                order: order, rotation: .manual,
                look: Look(fill: .fill, mat: .bare, filter: .original, caption: .off), shape: .square
            ),
            families: [.small], starts: starts
        )
    }

    /// Run does one kind of work on a job's pool and returns how many tasks did something.
    @discardableResult
    private func run(_ store: Store, _ job: PoolJob, _ goal: PoolPlan.Goal, limit: Int = 99) async throws -> Int {
        let metrics = DeviceMetrics(width: 100, height: 200, scale: 1, isPad: false)
        let preparer = Preparer(store: store, calendar: .current, metrics: metrics, clock: { [now] in now })
        let tasks = preparer.plan(job, goal: goal, limit: limit, freeTotal: PoolPlan.totalBytesCap, now: now)
        return try await preparer.work(job, tasks: tasks, now: now) { _, _ in }
    }

    /// Pool returns the photos in a job's pool, in order.
    private func pool(_ store: Store, _ job: PoolJob) throws -> [String] {
        try XCTUnwrap(try store.manifest(job.spec.key)).items.map(\.assetID)
    }

    /// Photo returns the photo a widget shows.
    private func photo(_ store: Store, _ job: PoolJob, _ start: Int) throws -> String? {
        CurrentPhoto.item(
            try XCTUnwrap(try store.manifest(job.spec.key)), start: start,
            offset: try store.state(job.spec.key).offset, now: now, calendar: .current
        )?.assetID
    }

    /// Tap moves a job's widgets on and returns the photo each shows then.
    private func tap(_ store: Store, _ job: PoolJob) throws -> [String?] {
        try store.advance(job.spec.key, now: now)
        return try job.starts.map { try photo(store, job, $0) }
    }

    /// TestNewPhotoNext checks a photo newer than any before comes up next, and then the widget goes on.
    func testNewPhotoNext() async throws {
        let store = try makeStore([1, 2, 3, 4]), job = job()
        try await run(store, job, .full)
        XCTAssertEqual(try pool(store, job), ["p4", "p3", "p2", "p1"])
        XCTAssertEqual(try tap(store, job), ["p3"])
        try hold([1, 2, 3, 4, 9], store)
        try await run(store, job, .full)
        XCTAssertEqual(try photo(store, job, 1), "p3")
        XCTAssertEqual(try tap(store, job), ["p9"])
        try hold([1, 2, 3, 4, 9, 0], store)
        try await run(store, job, .full)
        XCTAssertEqual(try photo(store, job, 1), "p9")
        XCTAssertEqual(try [tap(store, job), tap(store, job), tap(store, job)], [["p2"], ["p1"], ["p0"]])
    }

    /// TestNewPhotosAhead checks several new photos come newest first, and ones that arrive meanwhile go
    /// ahead of those still waiting.
    func testNewPhotosAhead() async throws {
        let store = try makeStore([1, 2, 3, 4]), job = job()
        try await run(store, job, .full)
        try hold([1, 2, 3, 4, 7, 8, 9], store)
        try await run(store, job, .full)
        XCTAssertEqual(try pool(store, job), ["p4", "p9", "p8", "p7", "p3", "p2", "p1"])
        XCTAssertEqual(try tap(store, job), ["p9"])
        try hold([1, 2, 3, 4, 7, 8, 9, 11, 12], store)
        try await run(store, job, .full)
        XCTAssertEqual(try photo(store, job, 1), "p9")
        XCTAssertEqual(try (0..<5).map { _ in try tap(store, job) }, [["p12"], ["p11"], ["p8"], ["p7"], ["p3"]])
    }

    /// TestTwoWidgets checks a new photo changes neither of two widgets, and comes next in one of them.
    func testTwoWidgets() async throws {
        let store = try makeStore([1, 2, 3, 4, 5]), job = job(starts: [7, 4])
        try await run(store, job, .full)
        let before = try job.starts.map { try photo(store, job, $0) }
        XCTAssertEqual(Set(before), ["p5", "p4"])
        try hold([1, 2, 3, 4, 5, 9], store)
        try await run(store, job, .full)
        XCTAssertEqual(try job.starts.map { try photo(store, job, $0) }, before)
        XCTAssertEqual(Set(try tap(store, job)), ["p4", "p9"])
        XCTAssertEqual(Set(try tap(store, job)), ["p9", "p3"])
    }

    /// TestNewestDeleted checks the date of the newest photo is remembered after it is gone: a photo older
    /// than it waits its turn by date, and a newer one comes next.
    func testNewestDeleted() async throws {
        let store = try makeStore([1, 2, 3, 9]), job = job()
        try await run(store, job, .full)
        XCTAssertEqual(try tap(store, job), ["p3"])
        try store.change(job.spec.key, now: now, calendar: .current) { $0.items.removeAll { $0.assetID == "p9" } }
        try hold([1, 2, 3, 5], store)
        try await run(store, job, .full)
        XCTAssertEqual(try pool(store, job), ["p5", "p3", "p2", "p1"])
        try hold([1, 2, 3, 5, 10], store)
        try await run(store, job, .full)
        XCTAssertEqual(try pool(store, job), ["p5", "p3", "p10", "p2", "p1"])
        XCTAssertEqual(try photo(store, job, 1), "p3")
    }

    /// TestOldestFirst checks a new photo goes to the end and never jumps ahead.
    func testOldestFirst() async throws {
        let store = try makeStore([1, 2, 3]), job = job(.oldestFirst)
        try await run(store, job, .full)
        XCTAssertEqual(try tap(store, job), ["p2"])
        try hold([1, 2, 3, 9], store)
        try await run(store, job, .full)
        XCTAssertEqual(try pool(store, job), ["p1", "p2", "p3", "p9"])
        XCTAssertEqual(try tap(store, job), ["p3"])
    }

    /// TestCannotLoad checks a photo that does not load gives its place to the next one, is not used up,
    /// and takes its place by date once it loads.
    func testCannotLoad() async throws {
        let ages = Array(1...9)
        let store = try makeStore(ages), job = job()
        let url = store.keptDirectory.appendingPathComponent("p8.png")
        let data = try Data(contentsOf: url)
        try Data().write(to: url)
        let done = try await run(store, job, .firstFill)
        XCTAssertEqual(done, PoolPlan.firstFill)
        XCTAssertEqual(try pool(store, job), ["p9", "p7", "p6", "p5", "p4", "p3"])
        XCTAssertFalse(try store.history(job.spec.key).shown.contains("p8"))
        try data.write(to: url)
        try await run(store, job, .full)
        XCTAssertEqual(try pool(store, job).prefix(3), ["p9", "p8", "p7"])
    }

    /// TestSmallSource checks a source with fewer photos than places costs nothing once all are in.
    func testSmallSource() async throws {
        let store = try makeStore([1, 2, 3, 4, 5])
        for order in PhotoOrder.allCases {
            let job = job(order)
            let first = try await run(store, job, .full)
            XCTAssertEqual(first, 5, "\(order)")
            _ = try tap(store, job)
            for goal in [PoolPlan.Goal.firstFill, .full, .roll] {
                let again = try await run(store, job, goal)
                XCTAssertEqual(again, 0, "\(order), \(goal)")
            }
        }
    }

    /// TestNewPass checks photos come back only once every photo was used, in every order.
    func testNewPass() async throws {
        for order in PhotoOrder.allCases {
            let store = try makeStore(Array(1...8)), job = job(order)
            try await run(store, job, .firstFill)
            var used = Set(try pool(store, job))
            _ = try (tap(store, job), tap(store, job))
            let first = try await run(store, job, .roll)
            XCTAssertEqual(first, 2, "\(order)")
            used.formUnion(try pool(store, job))
            XCTAssertEqual(used.count, 8, "\(order)")
            XCTAssertEqual(try store.history(job.spec.key).shown.count, 8, "\(order)")
            _ = try (tap(store, job), tap(store, job))
            let before = Set(try pool(store, job)), out = used.subtracting(before)
            let again = try await run(store, job, .roll)
            XCTAssertEqual(again, 2, "\(order)")
            XCTAssertEqual(Set(try pool(store, job)).subtracting(before), out, "\(order)")
        }
    }

    /// TestFocusMoved checks moving a photo's focus point draws that photo again and no other, and only when
    /// the look crops.
    func testFocusMoved() async throws {
        let store = try makeStore([1, 2, 3])
        for mat in [Mat.bare, .blurred] {
            var job = job()
            job.spec.look.mat = mat
            var set = try XCTUnwrap(try store.sets().first)
            for index in set.items.indices { set.items[index].focus = nil }
            try store.saveSets([set])
            try await run(store, job, .full)
            let before = try XCTUnwrap(try store.manifest(job.spec.key))
            set.items[1].focus = FocusPoint(x: 0.1, y: 0.9)
            try store.saveSets([set])
            let done = try await run(store, job, .full)
            XCTAssertEqual(done, mat == .bare ? 1 : 0, "\(mat)")
            let after = try XCTUnwrap(try store.manifest(job.spec.key))
            XCTAssertEqual(after.items.map(\.assetID), before.items.map(\.assetID), "\(mat)")
            let changed = zip(before.items, after.items).filter { $0.file != $1.file }.map(\.0.assetID)
            XCTAssertEqual(changed, mat == .bare ? ["p2"] : [], "\(mat)")
        }
    }

    /// TestLookupFails checks a place that could not be looked up is asked for again later without drawing
    /// the photo, that a failure stops the run's other lookups, and that a place with no name is final.
    func testLookupFails() async throws {
        let store = try makeStore([])
        let image = UIGraphicsImageRenderer(size: CGSize(width: 40, height: 40)).pngData { _ in }
        for age in 1...3 {
            try store.addKept(KeptPhoto(
                assetID: "p\(age)", file: "p\(age).png", date: Date(timeIntervalSince1970: Double(age) * 1000),
                latitude: Double(age), longitude: 0, place: nil, width: 40, height: 40, provisional: false
            ), data: image)
        }
        try hold([1, 2, 3], store)
        var job = job()
        job.spec.look.caption = .place
        var asked: [Double] = []
        func pass(_ answer: @escaping (Double) throws -> String?) async throws -> Int {
            asked = []
            let preparer = Preparer(
                store: store, calendar: .current, metrics: DeviceMetrics(width: 100, height: 200, scale: 1, isPad: false),
                clock: { [now] in now }, lookup: { location in
                    asked.append(location.coordinate.latitude)
                    return try answer(location.coordinate.latitude)
                }
            )
            let tasks = preparer.plan(job, goal: .full, limit: 99, freeTotal: PoolPlan.totalBytesCap, now: now)
            return try await preparer.work(job, tasks: tasks, now: now) { _, _ in }
        }
        func items() throws -> [PoolItem] { try XCTUnwrap(try store.manifest(job.spec.key)).items }
        let first = try await pass { if $0 == 3 { return "Austin" } else { throw URLError(.notConnectedToInternet) } }
        XCTAssertEqual(first, 3)
        XCTAssertEqual(asked, [3, 2])
        XCTAssertEqual(try items().map(\.place), ["Austin", nil, nil])
        XCTAssertEqual(try items().map(\.unnamed), [nil, true, true])
        let files = try items().map(\.file)
        let offline = try await pass { _ in throw URLError(.notConnectedToInternet) }
        XCTAssertEqual(offline, 0)
        let second = try await pass { $0 == 2 ? nil : "Dallas" }
        XCTAssertEqual(second, 2)
        XCTAssertEqual(asked, [2, 1])
        XCTAssertEqual(try items().map(\.place), ["Austin", nil, "Dallas"])
        XCTAssertEqual(try items().map(\.unnamed), [nil, nil, nil])
        XCTAssertEqual(try items().map(\.file), files)
        let done = try await pass { _ in "Late" }
        XCTAssertEqual(done, 0)
    }

    /// TestFilterFails checks a photo whose filter could not be applied is still shown, and drawn again.
    func testFilterFails() async throws {
        let store = try makeStore([1, 2])
        var job = job()
        job.spec.look.filter = .mono
        func pass(_ filter: @escaping (PhotoFilter, CGImage) -> CGImage?) async throws -> Int {
            let preparer = Preparer(
                store: store, calendar: .current, metrics: DeviceMetrics(width: 100, height: 200, scale: 1, isPad: false),
                clock: { [now] in now }, filter: filter
            )
            let tasks = preparer.plan(job, goal: .full, limit: 99, freeTotal: PoolPlan.totalBytesCap, now: now)
            return try await preparer.work(job, tasks: tasks, now: now) { _, _ in }
        }
        let first = try await pass { _, _ in nil }
        XCTAssertEqual(first, 2)
        XCTAssertEqual(try pool(store, job), ["p2", "p1"])
        let again = try await pass(Renderer.applyFilter)
        XCTAssertEqual(again, 2)
        XCTAssertEqual(try pool(store, job), ["p2", "p1"])
        let done = try await pass(Renderer.applyFilter)
        XCTAssertEqual(done, 0)
    }

    /// TestQuickFillUses checks the widget's own fill uses up only the photos it put in the pool.
    func testQuickFillUses() async throws {
        let store = try makeStore(Array(1...9)), job = job()
        let outcome = await QuickFill.fill(
            job.spec, family: .small, target: CGSize(width: 40, height: 40), store: store, now: now, calendar: .current
        )
        XCTAssertEqual(outcome, .filled)
        XCTAssertEqual(try store.history(job.spec.key).shown, Set(try pool(store, job)))
        XCTAssertEqual(try store.history(job.spec.key).newest, Date(timeIntervalSince1970: 9000))
    }
}
