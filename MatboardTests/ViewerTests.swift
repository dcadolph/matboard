import UIKit
import XCTest

@testable import Matboard

/// ViewerTests check that the full-screen photo is the one its buttons act on, that Next lands on the photo
/// the widget moves to, and that a photo that does not come never leaves a spinner alone.
@MainActor
final class ViewerTests: XCTestCase {
    /// Now is the moment every test runs at.
    private let now = Date(timeIntervalSince1970: 1_790_000_000)

    /// Pool returns a store whose one pool shows ids, each with a prepared picture and a kept copy.
    private func pool(
        _ ids: [String], order: PhotoOrder = .newestFirst, kind: SourceKind = .handPicked, days: [String?] = []
    ) throws -> (Store, PoolManifest) {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        addTeardownBlock { try? FileManager.default.removeItem(at: root) }
        let store = Store(root: root)
        let set = PhotoSet(id: UUID(), name: "Set", items: ids.map { SetItem(assetID: $0, focus: nil) }, keep: true)
        try store.saveSets([set])
        let spec = PoolSpec(
            source: Source(kind: kind, collectionID: kind == .handPicked ? set.id.uuidString : ""),
            filter: SourceFilter(includeLivePhotos: true, skipScreenshots: false, orientation: .all),
            order: order, rotation: .interval(minutes: 60), look: .standard, shape: .square
        )
        let slot = Schedule.slot(at: now, rotation: spec.rotation, calendar: .current)
        var items: [PoolItem] = []
        try FileManager.default.createDirectory(at: store.poolDirectory(spec.key), withIntermediateDirectories: true)
        for (index, id) in ids.enumerated() {
            let data = try XCTUnwrap(picture(CGFloat(10 + index)).pngData())
            try data.write(to: store.poolDirectory(spec.key).appendingPathComponent("\(id).png"))
            try store.addKept(
                KeptPhoto(
                    assetID: id, file: "\(id).png", date: nil, latitude: nil, longitude: nil, place: nil,
                    width: 10 + index, height: 10, provisional: false
                ), data: data
            )
            items.append(PoolItem(
                assetID: id, file: "\(id).png", date: nil, place: nil,
                dayKey: days.indices.contains(index) ? days[index] : nil, stamp: "", bytes: data.count
            ))
        }
        let manifest = PoolManifest(key: spec.key, spec: spec, createdAt: now, startSlot: slot, items: items, seats: [0: 0, 3: 3])
        try store.saveManifest(manifest)
        return (store, manifest)
    }

    /// Picture returns a picture of a width, which tells pictures apart.
    private func picture(_ width: CGFloat) -> UIImage {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let size = CGSize(width: width, height: 10)
        return UIGraphicsImageRenderer(size: size, format: format).image { $0.fill(CGRect(origin: .zero, size: size)) }
    }

    /// Viewer returns a viewer opened on id.
    private func viewer(
        _ store: Store, _ key: String, _ id: String, start: Int = 0, patience: Duration = .seconds(60),
        load: @escaping ViewerPhoto.Load
    ) -> ViewerPhoto {
        ViewerPhoto(
            target: ViewerTarget(poolKey: key, assetID: id, start: start), store: store, now: { [now] in now },
            patience: patience, load: load
        )
    }

    /// Settle waits until check holds, for up to five seconds.
    private func settle(_ what: String, _ check: () -> Bool) async throws {
        for _ in 0..<500 where !check() { try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertTrue(check(), what)
    }

    /// TestSlowPhotoLate checks fast Next taps end on the photo last asked for, whichever loads last.
    func testSlowPhotoLate() async throws {
        let (store, manifest) = try pool(["a", "b", "c"])
        let gate = Gate()
        let viewer = viewer(store, manifest.key, "a") { await gate.wait($0) }
        viewer.open()
        try await settle("a was not asked for") { gate.waiting["a"] != nil }
        viewer.next()
        try await settle("b was not asked for") { gate.waiting["b"] != nil }
        viewer.next()
        try await settle("c was not asked for") { gate.waiting["c"] != nil }
        XCTAssertEqual(viewer.assetID, "c")
        gate.answer("c", picture(300))
        try await settle("c did not come") { viewer.full != nil }
        gate.answer("b", picture(200))
        gate.answer("a", picture(100))
        try await Task.sleep(for: .milliseconds(100))
        XCTAssertEqual(viewer.full?.size.width, 300)
        XCTAssertEqual(viewer.assetID, "c")
    }

    /// TestPreparedFirst checks the widget's own picture shows until the full photo is there, also after Next,
    /// and that there is nothing to share before then.
    func testPreparedFirst() async throws {
        let (store, manifest) = try pool(["a", "b"])
        let gate = Gate()
        let viewer = viewer(store, manifest.key, "a") { await gate.wait($0) }
        viewer.open()
        XCTAssertEqual(viewer.shown?.size.width, 10)
        XCTAssertNil(viewer.full)
        XCTAssertNil(viewer.trouble)
        try await settle("a was not asked for") { gate.waiting["a"] != nil }
        gate.answer("a", picture(100))
        try await settle("a did not come") { viewer.full != nil }
        XCTAssertEqual(viewer.shown?.size.width, 100)
        viewer.next()
        XCTAssertEqual(viewer.shown?.size.width, 11)
        XCTAssertNil(viewer.full)
    }

    /// TestNoPhoto checks what shows when the full photo never comes: the widget's picture and a line about
    /// iCloud, or a sentence alone for a photo that is gone.
    func testNoPhoto() async throws {
        let (store, manifest) = try pool(["a", "b"])
        let failed = viewer(store, manifest.key, "a") { _ in nil }
        failed.open()
        try await settle("nothing was said") { failed.trouble != nil }
        XCTAssertEqual(failed.trouble, .cloud)
        XCTAssertEqual(failed.shown?.size.width, 10)
        XCTAssertFalse(failed.waiting)

        let gone = viewer(store, manifest.key, "gone") { _ in nil }
        gone.open()
        XCTAssertEqual(gone.assetID, "gone", "another photo opened in its place")
        XCTAssertEqual(gone.trouble, .gone)
        XCTAssertNil(gone.shown)
        XCTAssertFalse(gone.waiting)
        XCTAssertFalse(gone.inLibrary)
        XCTAssertTrue(gone.canMove)
        gone.next()
        XCTAssertEqual(gone.assetID, "b")
        XCTAssertNil(gone.trouble)
    }

    /// TestSlowLine checks the line comes while a slow photo is still loading, and goes once it arrives.
    func testSlowLine() async throws {
        let (store, manifest) = try pool(["a", "b"])
        let gate = Gate()
        let viewer = viewer(store, manifest.key, "a", patience: .milliseconds(50)) { await gate.wait($0) }
        viewer.open()
        XCTAssertNil(viewer.trouble)
        try await settle("no line") { viewer.trouble == .cloud }
        XCTAssertTrue(viewer.waiting)
        gate.answer("a", picture(100))
        try await settle("the line stayed") { viewer.trouble == nil }
        XCTAssertEqual(viewer.full?.size.width, 100)
    }

    /// TestNextMatchesWidget checks Next shows the photo the widget moves to, through three passes of a
    /// shuffled pool and from a widget that starts further along.
    func testNextMatchesWidget() throws {
        for start in [0, 3] {
            let (store, manifest) = try pool(["a", "b", "c", "d", "e"], order: .shuffle)
            func widget() throws -> String? {
                CurrentPhoto.item(
                    manifest, start: start, offset: try store.state(manifest.key).offset, now: now,
                    calendar: .current
                )?.assetID
            }
            let viewer = viewer(store, manifest.key, try XCTUnwrap(try widget()), start: start) { _ in nil }
            viewer.open()
            for step in 1...15 {
                viewer.next()
                XCTAssertEqual(try store.state(manifest.key).offset, step)
                XCTAssertEqual(viewer.assetID, try widget(), "start \(start), step \(step)")
            }
        }
    }

    /// TestNextOnThisDay checks Next stays with today's photos in an On This Day pool, and is off when the
    /// photo on screen is the only one today.
    func testNextOnThisDay() throws {
        let today = OnThisDay.dayKey(now, calendar: .current)
        let (store, manifest) = try pool(["a", "b", "c", "d"], kind: .onThisDay, days: [today, today, "x", "x"])
        // These photos are not in the library. Without access, no pool drops them for that.
        PhotoAccess.testStatus = .denied
        addTeardownBlock { PhotoAccess.testStatus = nil }
        let viewer = viewer(store, manifest.key, "a") { _ in nil }
        viewer.open()
        var seen: [String] = []
        for _ in 0..<4 {
            viewer.next()
            seen.append(viewer.assetID)
        }
        XCTAssertEqual(seen, ["b", "a", "b", "a"])

        let (other, single) = try pool(["a", "b"], kind: .onThisDay, days: [today, "x"])
        let alone = self.viewer(other, single.key, "a") { _ in nil }
        alone.open()
        XCTAssertFalse(alone.canMove)
        alone.next()
        XCTAssertEqual(alone.assetID, "a")
        XCTAssertEqual(try other.state(single.key).offset, 0)
    }

    /// TestHidden checks a photo hidden in Photos never opens: the photo the widget shows without it does,
    /// or nothing when there is none.
    func testHidden() throws {
        let (store, manifest) = try pool(["a", "b"])
        try store.noteHidden(["a": true])
        let viewer = viewer(store, manifest.key, "a") { _ in nil }
        XCTAssertTrue(viewer.open())
        XCTAssertEqual(viewer.assetID, "b")
        XCTAssertFalse(viewer.canMove)

        let (other, single) = try pool(["a"])
        try other.noteHidden(["a": true])
        XCTAssertFalse(self.viewer(other, single.key, "a") { _ in nil }.open())
    }

    /// TestWords checks the sentences for a photo that does not come.
    func testWords() {
        XCTAssertEqual(
            PhotoTrouble.cloud.text,
            "Matboard couldn't get the full photo from iCloud. Check your internet connection."
        )
        XCTAssertEqual(
            PhotoTrouble.gone.text,
            "Matboard can't open this photo. It may have been deleted, or it isn't shared with Matboard."
        )
    }

    /// TestLink checks the link carries the widget's start, and that one without it still opens.
    func testLink() throws {
        let url = Links.photo(poolKey: "abc", assetID: "9F/L0/001", start: 7)
        XCTAssertEqual(Links.parse(url), .photo(poolKey: "abc", assetID: "9F/L0/001", start: 7))
        let bare = try XCTUnwrap(URL(string: "matboard://photo?pool=abc&asset=a"))
        XCTAssertEqual(Links.parse(bare), .photo(poolKey: "abc", assetID: "a", start: 0))
    }
}

/// Gate holds photo requests until a test answers them, in any order.
@MainActor
private final class Gate {
    /// Waiting holds the requests not answered yet, by photo.
    private(set) var waiting: [String: CheckedContinuation<UIImage?, Never>] = [:]

    /// Wait holds a request until its answer.
    func wait(_ id: String) async -> UIImage? {
        await withCheckedContinuation { waiting[id] = $0 }
    }

    /// Answer ends a request.
    func answer(_ id: String, _ image: UIImage?) {
        waiting.removeValue(forKey: id)?.resume(returning: image)
    }
}
