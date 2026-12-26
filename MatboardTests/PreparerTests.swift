import Photos
import UIKit
import XCTest

@testable import Matboard

/// PreparerTests run the real preparation path against the simulator's photo library. They
/// skip when the library is empty or access was not granted.
final class PreparerTests: XCTestCase {
    /// Metrics is the screen the tests prepare for.
    private let metrics = DeviceMetrics(width: 402, height: 874, scale: 3, isPad: false)

    /// MakePreparer returns a preparer writing to a fresh temporary store.
    private func makePreparer(metrics: DeviceMetrics? = nil, root: URL? = nil) -> Preparer {
        let root = root ?? FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        addTeardownBlock { try? FileManager.default.removeItem(at: root) }
        return Preparer(store: Store(root: root), calendar: .current, metrics: metrics ?? self.metrics)
    }

    /// RequireLibrary skips unless photos are readable.
    private func requireLibrary() throws {
        let status = PHPhotoLibrary.authorizationStatus(for: .readWrite)
        guard status == .authorized || status == .limited else { throw XCTSkip("no photo access: status \(status.rawValue)") }
        guard PHAsset.fetchAssets(with: .image, options: nil).count > 0 else { throw XCTSkip("empty library") }
    }

    /// Spec returns a whole-library spec.
    private func spec(_ look: Look = .standard, shape: Shape = .square, kind: SourceKind = .library) -> PoolSpec {
        PoolSpec(
            source: Source(kind: kind, collectionID: kind == .album ? "gone" : ""),
            filter: SourceFilter(includeLivePhotos: true, skipScreenshots: false, orientation: .all),
            order: .newestFirst, rotation: .interval(minutes: 60), look: look, shape: shape
        )
    }

    /// Fill runs one goal on a job and returns the tasks finished.
    @discardableResult
    private func fill(_ preparer: Preparer, _ job: PoolJob, _ goal: PoolPlan.Goal) async throws -> Int {
        let tasks = preparer.plan(job, goal: goal, limit: 99, freeTotal: PoolPlan.totalBytesCap, now: Date())
        return try await preparer.work(job, tasks: tasks, now: Date()) { _, _ in }
    }

    /// TestPrepareLibrary fills each look in two steps and checks the files and sizes written.
    func testPrepareLibrary() async throws {
        try requireLibrary()
        let looks: [Look] = [
            Look(fill: .fill, mat: .bare, filter: .original, caption: .date), // Test 0: Plain fill.
            Look(fill: .fit, mat: .white, filter: .warm, caption: .off), // Test 1: Fit on a white mat.
            Look(fill: .fill, mat: .blurred, filter: .mono, caption: .off), // Test 2: Blurred mat.
        ]
        let total = PHAsset.fetchAssets(with: Library.fetchOptions(spec().filter)).count
        for (testNum, look) in looks.enumerated() {
            let preparer = makePreparer()
            let job = PoolJob(spec: spec(look, shape: .wide), families: [.medium], starts: [0])
            try await fill(preparer, job, .firstFill)
            let first = try XCTUnwrap(try preparer.store.manifest(job.spec.key), "test \(testNum)")
            XCTAssertEqual(first.items.count, min(total, PoolPlan.firstFill), "test \(testNum)")
            try await fill(preparer, job, .full)
            let manifest = try XCTUnwrap(try preparer.store.manifest(job.spec.key), "test \(testNum)")
            XCTAssertEqual(manifest.items.count, min(total, PoolPlan.cap), "test \(testNum)")
            XCTAssertEqual(Set(manifest.items.map(\.assetID)).count, manifest.items.count, "test \(testNum)")
            let target = metrics.pixelSize(for: .medium)
            let bytes = manifest.items.reduce(0) { $0 + $1.bytes }
            XCTAssertLessThanOrEqual(bytes, PoolPlan.poolBytesCap, "test \(testNum)")
            if let samples = ProcessInfo.processInfo.environment["MATBOARD_SAMPLES"], let item = manifest.items.first {
                let from = preparer.store.poolDirectory(job.spec.key).appendingPathComponent(item.file)
                let to = URL(fileURLWithPath: samples).appendingPathComponent("look-\(testNum).heic")
                try? FileManager.default.removeItem(at: to)
                try? FileManager.default.copyItem(at: from, to: to)
            }
            for item in manifest.items {
                XCTAssertTrue(item.file.hasSuffix(".heic"), "test \(testNum)")
                XCTAssertTrue(item.stamp.hasPrefix(PoolPlan.stamp(target: target)), "test \(testNum)")
                let path = preparer.store.poolDirectory(job.spec.key).appendingPathComponent(item.file).path
                let image = try XCTUnwrap(UIImage(contentsOfFile: path), "test \(testNum)")
                XCTAssertEqual(image.size.width * image.scale, target.width, "test \(testNum)")
                XCTAssertEqual(image.size.height * image.scale, target.height, "test \(testNum)")
            }
        }
    }

    /// TestRedrawKeepsPhotos checks a drawing change redraws the same photos in place, so the
    /// pool never empties, and that a larger widget joining a pool counts as such a change.
    func testRedrawKeepsPhotos() async throws {
        try requireLibrary()
        let preparer = makePreparer()
        let small = PoolJob(spec: spec(), families: [.small], starts: [0])
        try await fill(preparer, small, .firstFill)
        let before = try XCTUnwrap(try preparer.store.manifest(small.spec.key))
        var both = small
        both.families = [.small, .large]
        let tasks = preparer.plan(both, goal: .full, limit: before.items.count, freeTotal: PoolPlan.totalBytesCap, now: Date())
        XCTAssertEqual(tasks.count, before.items.count)
        XCTAssertEqual(Set(tasks.map { "\($0)" }), Set(before.items.map { "\(PoolPlan.Task.redraw(file: $0.file))" }))
        try await preparer.work(both, tasks: tasks, now: Date()) { _, _ in }
        let after = try XCTUnwrap(try preparer.store.manifest(small.spec.key))
        XCTAssertEqual(after.items.map(\.assetID), before.items.map(\.assetID))
        XCTAssertEqual(after.seats, before.seats)
        let large = PoolPlan.stamp(target: metrics.pixelSize(for: .large))
        XCTAssertTrue(after.items.allSatisfy { $0.stamp.hasPrefix(large) })
        let files = try FileManager.default.contentsOfDirectory(atPath: preparer.store.poolDirectory(small.spec.key).path)
        XCTAssertEqual(files.count, after.items.count + 1)
    }

    /// TestRollReplacesShown checks rolling swaps shown photos for new ones and keeps the count.
    func testRollReplacesShown() async throws {
        try requireLibrary()
        let total = PHAsset.fetchAssets(with: Library.fetchOptions(spec().filter)).count
        guard total > PoolPlan.firstFill + 2 else { throw XCTSkip("library too small to roll") }
        let preparer = makePreparer()
        var job = PoolJob(spec: spec(), families: [.small], starts: [0])
        job.spec.rotation = .manual
        try await fill(preparer, job, .firstFill)
        let before = try XCTUnwrap(try preparer.store.manifest(job.spec.key))
        try preparer.store.advance(job.spec.key)
        try preparer.store.advance(job.spec.key)
        let done = try await fill(preparer, job, .roll)
        XCTAssertEqual(done, 2)
        let after = try XCTUnwrap(try preparer.store.manifest(job.spec.key))
        XCTAssertEqual(after.items.count, before.items.count)
        XCTAssertEqual(Set(after.items.map(\.assetID)).subtracting(before.items.map(\.assetID)).count, 2)
        XCTAssertEqual(after.items[2].assetID, before.items[2].assetID)
        let again = try await fill(preparer, job, .roll)
        XCTAssertEqual(again, 0)
    }

    /// TestQuickFill checks the widget's own fill writes a few photos into an empty pool and
    /// records its memory use.
    func testQuickFill() async throws {
        try requireLibrary()
        let preparer = makePreparer()
        let spec = spec()
        let filled = await QuickFill.fill(
            spec, family: .small, target: metrics.pixelSize(for: .small), store: preparer.store, now: Date(),
            calendar: .current
        )
        XCTAssertEqual(filled, .filled)
        let manifest = try XCTUnwrap(try preparer.store.manifest(spec.key))
        XCTAssertGreaterThan(manifest.items.count, 0)
        XCTAssertLessThanOrEqual(manifest.items.count, QuickFill.perCall)
        let log = preparer.store.diagnosticsRoot.appendingPathComponent("extension.json")
        XCTAssertTrue(FileManager.default.fileExists(atPath: log.path))
        let again = await QuickFill.fill(
            spec, family: .small, target: metrics.pixelSize(for: .small), store: preparer.store, now: Date(),
            calendar: .current
        )
        XCTAssertEqual(again, .filled)
        XCTAssertEqual(try preparer.store.manifest(spec.key)?.items.count, manifest.items.count)
    }

    /// TestPurgeGone checks a photo no longer in the library leaves the pool with its file,
    /// and the photos still there stay.
    func testPurgeGone() async throws {
        try requireLibrary()
        let preparer = makePreparer()
        let store = preparer.store
        let job = PoolJob(spec: spec(), families: [.small], starts: [0])
        try await fill(preparer, job, .firstFill)
        var manifest = try XCTUnwrap(try store.manifest(job.spec.key))
        let kept = manifest.items.count
        XCTAssertGreaterThan(kept, 0)
        var gone = manifest.items[0]
        gone.assetID = "deleted-photo"
        gone.file = "deleted.heic"
        try Data([1]).write(to: store.poolDirectory(job.spec.key).appendingPathComponent(gone.file))
        manifest.items.append(gone)
        try store.saveManifest(manifest)
        XCTAssertEqual(Library.purgeGone(job.spec.key, store: store), 1)
        let after = try XCTUnwrap(try store.manifest(job.spec.key))
        XCTAssertEqual(after.items.count, kept)
        XCTAssertFalse(after.items.contains { $0.assetID == "deleted-photo" })
        let path = store.poolDirectory(job.spec.key).appendingPathComponent(gone.file).path
        XCTAssertFalse(FileManager.default.fileExists(atPath: path))
        XCTAssertEqual(Library.purgeGone(job.spec.key, store: store), 0)
    }

    /// Favor sets the favorite flag of photos in the simulator's library, which also counts as an edit.
    private func favor(_ assets: [PHAsset], _ wanted: Bool) async throws {
        try await PHPhotoLibrary.shared().performChanges {
            for asset in assets { PHAssetChangeRequest(for: asset).isFavorite = wanted }
        }
    }

    /// TestEditedPhoto checks a photo changed in the library is drawn again, and no other.
    func testEditedPhoto() async throws {
        try requireLibrary()
        let preparer = makePreparer()
        let job = PoolJob(spec: spec(), families: [.small], starts: [0])
        try await fill(preparer, job, .firstFill)
        let pool = try XCTUnwrap(try preparer.store.manifest(job.spec.key))
        func redraws() -> [PoolPlan.Task] {
            preparer.plan(job, goal: .full, limit: 99, freeTotal: PoolPlan.totalBytesCap, now: Date())
                .filter { !$0.needsNewPhoto }
        }
        XCTAssertEqual(redraws(), [])
        let item = try XCTUnwrap(pool.items.last)
        let asset = try XCTUnwrap(Library.asset(item.assetID))
        // The stamp counts whole seconds, so an edit in the second of the last one would not show.
        try await Task.sleep(for: .milliseconds(1100))
        try await favor([asset], !asset.isFavorite)
        XCTAssertEqual(redraws(), [.redraw(file: item.file)])
        try await favor([asset], asset.isFavorite)
    }

    /// TestLeftAlbum checks a photo taken out of an album leaves the album's pool, and that a missing album
    /// empties nothing. The Favorites album stands in for one of the owner's.
    func testLeftAlbum() async throws {
        try requireLibrary()
        let album = try XCTUnwrap(PhotoAccess.albums(.smartAlbum, .smartAlbumFavorites).firstObject)
        let photos = try Library.fetch(spec(), store: makePreparer().store)
        let assets = (0..<min(3, photos.count)).compactMap { Library.asset(photos.photo($0).id) }
        guard assets.count == 3 else { throw XCTSkip("library too small") }
        let plain = assets.filter { !$0.isFavorite }
        try await favor(assets, true)
        let preparer = makePreparer()
        var job = PoolJob(spec: spec(kind: .album), families: [.small], starts: [0])
        job.spec.source.collectionID = album.localIdentifier
        try await fill(preparer, job, .firstFill)
        let before = try XCTUnwrap(try preparer.store.manifest(job.spec.key)).items.map(\.assetID)
        XCTAssertTrue(Set(before).isSuperset(of: assets.map(\.localIdentifier)))
        XCTAssertEqual(Library.purgeGone(job.spec.key, store: preparer.store), 0)
        try await favor([assets[0]], false)
        XCTAssertEqual(Library.purgeGone(job.spec.key, store: preparer.store), 1)
        let after = try XCTUnwrap(try preparer.store.manifest(job.spec.key))
        XCTAssertEqual(after.items.map(\.assetID), before.filter { $0 != assets[0].localIdentifier })
        var lost = after
        lost.spec.source.collectionID = "gone"
        lost.key = lost.spec.key
        try preparer.store.saveManifest(lost)
        XCTAssertEqual(Library.purgeGone(lost.key, store: preparer.store), 0)
        try await favor(assets.filter { !plain.contains($0) }, true)
        try await favor(plain, false)
    }

    /// TestMissingAlbum checks a deleted album is reported.
    func testMissingAlbum() async throws {
        try requireLibrary()
        let preparer = makePreparer()
        let job = PoolJob(spec: spec(kind: .album), families: [.small], starts: [0])
        do {
            try await fill(preparer, job, .firstFill)
            XCTFail("expected missing album")
        } catch {
            XCTAssertEqual(error as? PrepareError, .missingAlbum)
        }
    }
}
