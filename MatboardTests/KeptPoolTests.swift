import Photos
import UIKit
import XCTest

@testable import Matboard

/// KeptPoolTests check that pools of a Kept set are drawn from Matboard's copies. The photos are
/// ones the library never had, so any copy that is used proves the library was not needed.
final class KeptPoolTests: XCTestCase {
    /// Metrics is the screen the tests prepare for.
    private let metrics = DeviceMetrics(width: 402, height: 874, scale: 3, isPad: false)

    /// MakeStore returns a store holding one set of ids, with a copy of each photo in copied.
    /// Later photos are older.
    private func makeStore(_ ids: [String], copied: [String], keep: Bool) async throws -> (Store, PhotoSet) {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        addTeardownBlock { try? FileManager.default.removeItem(at: root) }
        let store = Store(root: root)
        let set = PhotoSet(id: UUID(), name: "Set", items: ids.map { SetItem(assetID: $0, focus: nil) }, keep: keep)
        try store.saveSets([set])
        try store.savePlaces([Library.placeKey(latitude: 30.27, longitude: -97.74): "Austin, TX"])
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let size = CGSize(width: 2048, height: 1536)
        let image = try XCTUnwrap(UIGraphicsImageRenderer(size: size, format: format).image { context in
            UIColor.systemTeal.setFill()
            context.fill(CGRect(origin: .zero, size: size))
        }.cgImage)
        let keeper = Keeper(store: store) { id in
            let age = Double(ids.firstIndex(of: id) ?? 0) * 60
            return Keeper.Original(
                image: image, date: Date(timeIntervalSince1970: 1_000_000 - age), latitude: 30.27, longitude: -97.74
            )
        }
        let outcome = await keeper.keep(copied)
        XCTAssertEqual(outcome.made, Set(copied))
        try store.confirmKept()
        return (store, set)
    }

    /// Job returns a pool of the set for the given widget sizes.
    private func job(_ set: PhotoSet, _ families: Set<Family> = [.small]) -> PoolJob {
        PoolJob(
            spec: PoolSpec(
                source: Source(kind: .handPicked, collectionID: set.id.uuidString),
                filter: SourceFilter(includeLivePhotos: true, skipScreenshots: false, orientation: .all),
                order: .newestFirst, rotation: .interval(minutes: 60),
                look: Look(fill: .fill, mat: .bare, filter: .original, caption: .place), shape: .square
            ),
            families: families, starts: [0]
        )
    }

    /// Fill takes a job's pool to full and returns its manifest.
    private func fill(_ store: Store, _ job: PoolJob) async throws -> PoolManifest {
        let preparer = Preparer(store: store, calendar: .current, metrics: metrics)
        let tasks = preparer.plan(job, goal: .full, limit: 99, freeTotal: PoolPlan.totalBytesCap, now: Date())
        _ = try await preparer.work(job, tasks: tasks, now: Date()) { _, _ in }
        return try XCTUnwrap(try store.manifest(job.spec.key))
    }

    /// TestFillAndRedraw checks a pool fills from copies newest first, at full size and with the
    /// saved place, and that a larger widget draws the same photos again.
    func testFillAndRedraw() async throws {
        let (store, set) = try await makeStore(["a", "b", "c"], copied: ["c", "a", "b"], keep: true)
        for families in [[.small], [.small, .large]] as [Set<Family>] {
            let job = job(set, families)
            let manifest = try await fill(store, job)
            let target = PoolPlan.target(families: families, metrics: metrics)
            XCTAssertEqual(manifest.items.map(\.assetID), ["a", "b", "c"])
            XCTAssertEqual(Set(manifest.items.map(\.place)), ["Austin, TX"])
            XCTAssertEqual(Set(manifest.items.map(\.stamp)), [PoolPlan.stamp(target: target)])
            for item in manifest.items {
                let path = store.poolDirectory(job.spec.key).appendingPathComponent(item.file).path
                let image = try XCTUnwrap(UIImage(contentsOfFile: path)?.cgImage)
                XCTAssertEqual([CGFloat(image.width), CGFloat(image.height)], [target.width, target.height])
            }
        }
    }

    /// TestQuickFill checks the widget fills itself from copies and leaves nothing to draw again.
    func testQuickFill() async throws {
        let (store, set) = try await makeStore(["a", "b"], copied: ["a", "b"], keep: true)
        let spec = job(set).spec
        let target = metrics.pixelSize(for: .small)
        let outcome = await QuickFill.fill(
            spec, family: .small, target: target, store: store, now: Date(), calendar: .current
        )
        XCTAssertEqual(outcome, .filled)
        let items = try XCTUnwrap(try store.manifest(spec.key)).items
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let log = try Data(contentsOf: store.diagnosticsRoot.appendingPathComponent("extension.json"))
        let run = try XCTUnwrap(try decoder.decode([QuickFill.Run].self, from: log).last)
        // The tests run inside the app, which may already be past the widget's memory limit. The
        // fill then stops after one photo.
        let limited = run.result == "stopped at the memory limit"
        XCTAssertTrue(limited || run.result == "ok", run.result)
        XCTAssertEqual(items.map(\.assetID), limited ? ["a"] : ["a", "b"])
        XCTAssertEqual(Set(items.map(\.place)), ["Austin, TX"])
        XCTAssertEqual(run.smaller, 0)
        XCTAssertEqual(Set(items.map(\.stamp)), [PoolPlan.stamp(target: target)])
    }

    /// TestGone checks which photos missing from the library stay in a set and its pool: only
    /// those a Kept set has a copy of.
    func testGone() async throws {
        guard PhotoAccess.readable, PHAsset.fetchAssets(with: .image, options: nil).count > 0 else {
            throw XCTSkip("no photos to read")
        }
        let tests: [(keep: Bool, wantLeft: Set<String>)] = [
            (true, ["a"]), // Test 0: A Kept set keeps the copied photo and loses the other.
            (false, []), // Test 1: A Live set ignores the copy and loses both.
        ]
        for (testNum, test) in tests.enumerated() {
            let (store, set) = try await makeStore(["a", "b"], copied: ["a"], keep: test.keep)
            let spec = job(set).spec
            let items = ["a", "b"].map {
                PoolItem(assetID: $0, file: "\($0).heic", date: nil, place: nil, dayKey: nil, stamp: "", bytes: 1)
            }
            try store.saveManifest(
                PoolManifest(key: spec.key, spec: spec, createdAt: Date(), startSlot: 0, items: items)
            )
            XCTAssertEqual(Library.purgeGone(spec.key, store: store), 2 - test.wantLeft.count, "test \(testNum)")
            let left = try XCTUnwrap(try store.manifest(spec.key), "test \(testNum)").items.map(\.assetID)
            XCTAssertEqual(Set(left), test.wantLeft, "test \(testNum)")
            XCTAssertEqual(Library.available(set, keepHidden: true, store: store), test.wantLeft, "test \(testNum)")
        }
    }

    /// TestDamagedIndex checks a Kept set whose copies cannot be listed loses nothing.
    func testDamagedIndex() async throws {
        let (store, set) = try await makeStore(["a"], copied: ["a"], keep: true)
        let manifest = try await fill(store, job(set))
        try Data("broken".utf8).write(to: store.keptDirectory.appendingPathComponent("index.json"))
        XCTAssertNil(Library.available(set, keepHidden: true, store: store))
        XCTAssertEqual(Library.purgeGone(manifest.key, store: store), 0)
        XCTAssertEqual(try store.manifest(manifest.key)?.items, manifest.items)
    }

    /// TestScreens checks the app's own screens fall back to the copy.
    func testScreens() async throws {
        let (store, _) = try await makeStore(["a"], copied: ["a"], keep: true)
        let small = await PhotoLoader.image(assetID: "a", side: 200, fast: true, store: store)
        XCTAssertEqual(small?.cgImage?.height, 200)
        let whole = await PhotoLoader.image(assetID: "a", side: 9000, store: store)
        XCTAssertEqual(whole?.cgImage?.width, 2048)
        let missing = await PhotoLoader.image(assetID: "b", side: 200, store: store)
        XCTAssertNil(missing)
    }
}
