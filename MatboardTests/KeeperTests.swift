import ImageIO
import Photos
import UIKit
import XCTest

@testable import Matboard

/// KeeperTests check how kept copies are made, retried, canceled, and cleaned up.
final class KeeperTests: XCTestCase {
    /// Loads counts reads of each photo and lists those that cannot be fetched.
    private actor Loads {
        /// Counts is how often each photo was read.
        private(set) var counts: [String: Int] = [:]
        /// Offline holds photos that cannot be fetched now.
        private var offline: Set<String>

        /// Init starts with the given photos out of reach.
        init(offline: Set<String> = []) { self.offline = offline }

        /// Read counts a read and reports whether the photo can be fetched.
        func read(_ id: String) -> Bool {
            counts[id, default: 0] += 1
            return !offline.contains(id)
        }

        /// Reconnect makes every photo reachable.
        func reconnect() { offline = [] }
    }

    /// MakeStore returns a store in a fresh temporary directory.
    private func makeStore() -> Store {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        addTeardownBlock { try? FileManager.default.removeItem(at: root) }
        return Store(root: root)
    }

    /// Image returns a plain image of the given pixel size.
    private func image(_ width: Int, _ height: Int) throws -> CGImage {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let size = CGSize(width: width, height: height)
        let image = UIGraphicsImageRenderer(size: size, format: format).image { context in
            UIColor.systemTeal.setFill()
            context.fill(CGRect(origin: .zero, size: size))
        }
        return try XCTUnwrap(image.cgImage)
    }

    /// MakeKeeper returns a keeper that reads small images through loads.
    private func makeKeeper(_ store: Store, _ loads: Loads) throws -> Keeper {
        let image = try image(40, 30)
        return Keeper(store: store) { id in
            guard await loads.read(id) else { throw KeepFailure.iCloud }
            return Keeper.Original(image: image, date: nil, latitude: nil, longitude: nil)
        }
    }

    /// Set returns a Kept or Live set of ids.
    private func set(_ ids: [String], keep: Bool = true) -> PhotoSet {
        PhotoSet(id: UUID(), name: "Set", items: ids.map { SetItem(assetID: $0, focus: nil) }, keep: keep)
    }

    /// TestCopySize checks a copy fits the long edge, is never enlarged, and matches its listing.
    func testCopySize() async throws {
        let tests: [(width: Int, height: Int, wantWidth: Int, wantHeight: Int)] = [
            (4032, 3024, 2048, 1536), // Test 0: Landscape.
            (3024, 4032, 1536, 2048), // Test 1: Portrait.
            (800, 600, 800, 600), // Test 2: Smaller than a copy.
            (6000, 2, 2048, 1), // Test 3: A thin strip keeps at least one pixel.
        ]
        for (testNum, test) in tests.enumerated() {
            let store = makeStore()
            let image = try image(test.width, test.height)
            let date = Date(timeIntervalSince1970: 1_000)
            try store.savePlaces([Library.placeKey(latitude: 30.27, longitude: -97.74): "Austin, TX"])
            let keeper = Keeper(store: store) { _ in
                Keeper.Original(image: image, date: date, latitude: 30.27, longitude: -97.74)
            }
            let outcome = await keeper.keep(["a"])
            XCTAssertEqual(outcome, Keeper.Outcome(made: ["a"]), "test \(testNum)")
            let photo = try XCTUnwrap(try store.kept()["a"], "test \(testNum)")
            XCTAssertEqual([photo.width, photo.height], [test.wantWidth, test.wantHeight], "test \(testNum)")
            XCTAssertEqual(photo.date, date, "test \(testNum)")
            XCTAssertEqual(photo.latitude, 30.27, "test \(testNum)")
            XCTAssertEqual(photo.longitude, -97.74, "test \(testNum)")
            XCTAssertEqual(photo.place, "Austin, TX", "test \(testNum)")
            XCTAssertTrue(photo.provisional, "test \(testNum)")
            let source = try XCTUnwrap(CGImageSourceCreateWithURL(store.keptURL(photo) as CFURL, nil), "test \(testNum)")
            let file = try XCTUnwrap(CGImageSourceCreateImageAtIndex(source, 0, nil), "test \(testNum)")
            XCTAssertEqual([file.width, file.height], [test.wantWidth, test.wantHeight], "test \(testNum)")
        }
    }

    /// TestProgress checks progress counts photos already kept, and a failed photo is skipped.
    func testProgress() async throws {
        let store = makeStore()
        let loads = Loads(offline: ["c"])
        let keeper = try makeKeeper(store, loads)
        _ = await keeper.keep(["a"])
        var seen: [[Int]] = []
        let outcome = await keeper.keep(["a", "b", "c", "d", "b"], progress: { seen.append([$0, $1]) })
        XCTAssertEqual(outcome, Keeper.Outcome(made: ["b", "d"], failed: ["c": .iCloud]))
        XCTAssertEqual(seen, [[1, 4], [2, 4], [3, 4]])
        let counts = await loads.counts
        XCTAssertEqual(counts, ["a": 1, "b": 1, "c": 1, "d": 1])
    }

    /// TestRetry checks a photo out of reach is tried once per run and kept once it is reachable,
    /// and that Live sets are never copied.
    func testRetry() async throws {
        let store = makeStore()
        let loads = Loads(offline: ["b"])
        let keeper = try makeKeeper(store, loads)
        try store.saveSets([set(["a", "b"]), set(["live"], keep: false)])
        let first = await keeper.keepMissing()
        XCTAssertEqual(first, Keeper.Outcome(made: ["a"], failed: ["b": .iCloud]))
        await loads.reconnect()
        let second = await keeper.keepMissing()
        XCTAssertEqual(second, Keeper.Outcome(made: ["b"]))
        let third = await keeper.keepMissing()
        XCTAssertEqual(third, Keeper.Outcome())
        let counts = await loads.counts
        XCTAssertEqual(counts, ["a": 1, "b": 2])
        XCTAssertEqual(try store.kept().mapValues(\.provisional), ["a": false, "b": false])
    }

    /// TestDeleted checks photos known to be deleted are never read, counted, or called failures,
    /// unless they were copied before.
    func testDeleted() async throws {
        let store = makeStore()
        let loads = Loads()
        let read = try makeKeeper(store, loads).load
        let keeper = Keeper(store: store, gone: { Set($0.filter { $0.hasPrefix("gone") }) }, load: read)
        _ = await (try makeKeeper(store, loads)).keep(["gone-kept"])
        var seen: [[Int]] = []
        let outcome = await keeper.keep(["a", "gone-1", "gone-kept", "b"], progress: { seen.append([$0, $1]) })
        XCTAssertEqual(outcome, Keeper.Outcome(made: ["a", "b"]))
        XCTAssertEqual(seen, [[1, 3], [2, 3], [3, 3]])
        try store.saveSets([set(["a", "gone-1", "gone-2"])])
        let again = await keeper.keepMissing()
        XCTAssertEqual(again, Keeper.Outcome())
        let counts = await loads.counts
        XCTAssertEqual(counts, ["gone-kept": 1, "a": 1, "b": 1])
    }

    /// TestLimit checks a limited run tries only that many photos.
    func testLimit() async throws {
        let store = makeStore()
        let keeper = try makeKeeper(store, Loads())
        try store.saveSets([set(["a", "b", "c", "d", "e"])])
        let outcome = await keeper.keepMissing(limit: 2)
        XCTAssertEqual(outcome.made.count, 2)
        XCTAssertEqual(try store.kept().count, 2)
    }

    /// TestSavedMeanwhile checks a set saved during a run is kept by the same run.
    func testSavedMeanwhile() async throws {
        let store = makeStore()
        let image = try image(4, 3)
        let sets = [set(["a"]), set(["b"])]
        try store.saveSets([sets[0]])
        let keeper = Keeper(store: store) { _ in
            try? store.saveSets(sets)
            return Keeper.Original(image: image, date: nil, latitude: nil, longitude: nil)
        }
        let outcome = await keeper.keepMissing()
        XCTAssertEqual(outcome.made, ["a", "b"])
    }

    /// TestCancel checks a canceled run stops, reports its copies, and leaves nothing behind once
    /// they are dropped.
    func testCancel() async throws {
        let store = makeStore()
        try store.saveSets([])
        let image = try image(4, 3)
        let ids = (0..<40).map { "photo\($0)" }
        let keeper = Keeper(store: store) { id in
            if id == "photo12" { withUnsafeCurrentTask { $0?.cancel() } }
            return Keeper.Original(image: image, date: nil, latitude: nil, longitude: nil)
        }
        let outcome = await Task { await keeper.keep(ids) }.value
        XCTAssertEqual(outcome, Keeper.Outcome(made: Set(ids.prefix(12))))
        XCTAssertEqual(try store.dropProvisional(outcome.made), 12)
        XCTAssertEqual(try store.kept(), [:])
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: store.keptDirectory.path), ["index.json"])
    }

    /// TestCleanUp checks a launch after a crash deletes copies no saved set uses and confirms the
    /// rest.
    func testCleanUp() async throws {
        let store = makeStore()
        let keeper = try makeKeeper(store, Loads())
        try store.saveSets([set(["saved"])])
        _ = await keeper.keep(["saved", "unsaved"])
        keeper.cleanUp()
        XCTAssertEqual(try store.kept().mapValues(\.provisional), ["saved": false])
    }

    /// TestDamagedIndex checks a damaged index fails every photo without reading any or being
    /// written over.
    func testDamagedIndex() async throws {
        let store = makeStore()
        let loads = Loads()
        let url = store.keptDirectory.appendingPathComponent("index.json")
        try FileManager.default.createDirectory(at: store.keptDirectory, withIntermediateDirectories: true)
        try Data("broken".utf8).write(to: url)
        let outcome = await (try makeKeeper(store, loads)).keep(["a", "b"])
        XCTAssertEqual(outcome, Keeper.Outcome(failed: ["a": .other, "b": .other]))
        let counts = await loads.counts
        XCTAssertEqual(counts, [:])
        XCTAssertEqual(try Data(contentsOf: url), Data("broken".utf8))
    }

    /// TestWholeCopyDrawn checks a widget image drawn from a kept copy shows the whole height of the
    /// photo, not a piece of it enlarged. The photo is red at the top, blue at the bottom, and green
    /// between.
    func testWholeCopyDrawn() async throws {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let size = CGSize(width: 4032, height: 3024)
        let striped = UIGraphicsImageRenderer(size: size, format: format).image { context in
            for (row, color) in [UIColor.red, .green, .blue].enumerated() {
                color.setFill()
                context.fill(CGRect(x: 0, y: CGFloat(row) * 1008, width: 4032, height: 1008))
            }
        }
        let photo = try XCTUnwrap(striped.cgImage)
        let store = makeStore()
        _ = await Keeper(store: store) { _ in
            Keeper.Original(image: photo, date: nil, latitude: nil, longitude: nil)
        }.keep(["a"])
        let copy = try XCTUnwrap(try store.kept()["a"])
        let target = CGSize(width: 538, height: 538)
        let loaded = try XCTUnwrap(Library.loadKept(copy, target: target, store: store))
        XCTAssertLessThan(max(loaded.width, loaded.height), 760, "larger than the widget needs")
        let drawn = try XCTUnwrap(Renderer.render(loaded, target: target, look: .standard, focus: nil).cgImage)
        for (row, want) in [0, 1, 2].enumerated() {
            var pixel = [UInt8](repeating: 0, count: 4)
            let context = CGContext(
                data: &pixel, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            )
            let y = (Double(row) + 0.5) / 3 * 538
            context?.draw(drawn, in: CGRect(x: -269, y: -(538 - y), width: 538, height: 538))
            XCTAssertEqual(pixel.prefix(3).firstIndex(of: pixel.prefix(3).max() ?? 0), want, "row \(row): \(pixel)")
        }
    }

    /// TestLibrary keeps real photos from the simulator's library, and fails one that is gone.
    func testLibrary() async throws {
        let status = PHPhotoLibrary.authorizationStatus(for: .readWrite)
        guard status == .authorized || status == .limited else {
            throw XCTSkip("no photo access: status \(status.rawValue)")
        }
        let assets = PHAsset.fetchAssets(with: .image, options: nil)
        guard assets.count > 0 else { throw XCTSkip("empty library") }
        let store = makeStore()
        let chosen = (0..<min(3, assets.count)).map { assets.object(at: $0) }
        let outcome = await Keeper(store: store).keep(chosen.map(\.localIdentifier) + ["gone"])
        // Full access can tell that a photo is deleted, so it is left out instead of failing.
        XCTAssertEqual(outcome, Keeper.Outcome(
            made: Set(chosen.map(\.localIdentifier)), failed: PhotoAccess.whole ? [:] : ["gone": .noAccess]
        ))
        for asset in chosen {
            let photo = try XCTUnwrap(try store.kept()[asset.localIdentifier])
            let want = Keeper.size(width: asset.pixelWidth, height: asset.pixelHeight)
            XCTAssertEqual(CGFloat(photo.width), want.width, accuracy: 1)
            XCTAssertEqual(CGFloat(photo.height), want.height, accuracy: 1)
            let date = try XCTUnwrap(photo.date).timeIntervalSince1970
            let taken = try XCTUnwrap(asset.creationDate).timeIntervalSince1970
            XCTAssertEqual(date, taken, accuracy: 1, "dates are stored to the second")
            XCTAssertGreaterThan(try Data(contentsOf: store.keptURL(photo)).count, 0)
        }
    }
}
