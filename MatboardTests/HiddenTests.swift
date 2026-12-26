import Photos
import UIKit
import XCTest

@testable import Matboard

/// HiddenTests check that a photo hidden in Photos stays out of everything Matboard shows, even when
/// a Kept set holds a copy, and comes back when it is unhidden.
final class HiddenTests: XCTestCase {
    /// HidePhoto makes the newest photo count as hidden until the test ends and returns its
    /// identifier.
    private func hidePhoto() throws -> String {
        guard PhotoAccess.whole else { throw XCTSkip("no full photo access") }
        let options = PHFetchOptions()
        options.sortDescriptors = [NSSortDescriptor(key: "creationDate", ascending: false)]
        guard let id = PHAsset.fetchAssets(with: .image, options: options).firstObject?.localIdentifier else {
            throw XCTSkip("empty library")
        }
        addTeardownBlock { Library.alsoHidden = [] }
        Library.alsoHidden = [id]
        return id
    }

    /// MakeStore returns a store with one set of ids, a kept copy of each, and a pool showing them all.
    private func makeStore(_ ids: [String], keep: Bool) async throws -> (Store, PhotoSet, PoolSpec) {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        addTeardownBlock { try? FileManager.default.removeItem(at: root) }
        let store = Store(root: root)
        let set = PhotoSet(id: UUID(), name: "Set", items: ids.map { SetItem(assetID: $0, focus: nil) }, keep: keep)
        try store.saveSets([set])
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let size = CGSize(width: 64, height: 64)
        let image = try XCTUnwrap(UIGraphicsImageRenderer(size: size, format: format).image { context in
            context.fill(CGRect(origin: .zero, size: size))
        }.cgImage)
        let keeper = Keeper(store: store) { _ in
            Keeper.Original(image: image, date: nil, latitude: nil, longitude: nil)
        }
        let outcome = await keeper.keep(ids)
        XCTAssertEqual(outcome.made, Set(ids))
        try store.confirmKept()
        let spec = PoolSpec(
            source: Source(kind: .handPicked, collectionID: set.id.uuidString),
            filter: SourceFilter(includeLivePhotos: true, skipScreenshots: false, orientation: .all),
            order: .newestFirst, rotation: .interval(minutes: 60),
            look: Look(fill: .fill, mat: .bare, filter: .original, caption: .place), shape: .square
        )
        let items = ids.map {
            PoolItem(assetID: $0, file: "\($0.prefix(8)).heic", date: nil, place: nil, dayKey: nil, stamp: "", bytes: 1)
        }
        try store.saveManifest(PoolManifest(key: spec.key, spec: spec, createdAt: Date(), startSlot: 0, items: items))
        return (store, set, spec)
    }

    /// TestKeptCopy checks a hidden photo leaves the pool and is not chosen again while its copy
    /// stays, and that unhiding it brings it back.
    func testKeptCopy() async throws {
        let id = try hidePhoto()
        let (store, set, spec) = try await makeStore([id, "a"], keep: true)
        XCTAssertEqual(Set(try Library.copies(set, store: store).keys), ["a"])
        XCTAssertEqual(try Library.photos(set, store: store).map(\.id), ["a"])
        XCTAssertNil(Library.photo(id, spec: spec, store: store))
        XCTAssertEqual(Library.available(set, store: store), ["a"])
        XCTAssertEqual(Library.purgeGone(spec.key, store: store), 1)
        XCTAssertEqual(try store.manifest(spec.key)?.items.map(\.assetID), ["a"])
        let copy = try XCTUnwrap(try store.kept()[id], "the copy was deleted")
        XCTAssertTrue(FileManager.default.fileExists(atPath: store.keptURL(copy).path))

        Library.alsoHidden = []
        XCTAssertEqual(Set(try Library.photos(set, store: store).map(\.id)), [id, "a"])
        XCTAssertNotNil(Library.photo(id, spec: spec, store: store))
    }

    /// TestOnlyPhoto checks a hidden photo leaves the pool even when nothing else is in it.
    func testOnlyPhoto() async throws {
        let id = try hidePhoto()
        for keep in [true, false] {
            let (store, set, spec) = try await makeStore([id], keep: keep)
            XCTAssertEqual(Library.purgeGone(spec.key, store: store), 1, "keep \(keep)")
            XCTAssertEqual(try Library.photos(set, store: store).map(\.id), [], "keep \(keep)")
        }
    }

    /// TestViewer checks the viewer leaves out hidden photos and keeps the rest in order.
    func testViewer() throws {
        let id = try hidePhoto()
        XCTAssertEqual(Library.unhidden(["b", id, "a"]), ["b", "a"])
        XCTAssertEqual(Library.unhidden([id]), [])
        Library.alsoHidden = []
        XCTAssertEqual(Library.unhidden(["b", id, "a"]), ["b", id, "a"])
    }

    /// TestWidgetRow checks the Widgets tab draws the photo the widget moves on to, never the hidden one,
    /// and nothing when every photo is hidden.
    @MainActor
    func testWidgetRow() async throws {
        let id = try hidePhoto()
        for (ids, want) in [([id, "a"], "a.heic"), ([id], nil)] {
            let (store, _, spec) = try await makeStore(ids, keep: true)
            let model = AppModel(store: store)
            for start in 0..<2 {
                let path = model.photoPath(for: spec, start: start)
                XCTAssertEqual(path.map { ($0 as NSString).lastPathComponent }, want, "\(ids.count) photos, start \(start)")
            }
        }
    }

    /// TestWords checks what the editor says about hidden photos.
    func testWords() {
        XCTAssertEqual(HiddenWords.all, "Every photo in this set is hidden in Photos, so widgets can't show it.")
        XCTAssertEqual(HiddenWords.some(1), "1 photo in this set is hidden in Photos, so widgets don't show it.")
        XCTAssertEqual(HiddenWords.some(2), "2 photos in this set are hidden in Photos, so widgets don't show them.")
    }
}
