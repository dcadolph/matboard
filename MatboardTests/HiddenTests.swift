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
        addTeardownBlock {
            Library.alsoHidden = []
            PhotoAccess.alsoGone = []
            PhotoAccess.testStatus = nil
        }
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

    /// Lock makes Photos stop returning a hidden photo, as when the owner locks the Hidden album again.
    private func lock(_ id: String) {
        Library.alsoHidden = []
        PhotoAccess.alsoGone = [id]
    }

    /// TestStaysHidden checks a photo once seen hidden stays out when Photos stops returning it, also
    /// after a relaunch, and comes back once Photos returns it as not hidden.
    func testStaysHidden() async throws {
        let id = try hidePhoto()
        let (store, set, spec) = try await makeStore([id, "a"], keep: true)
        XCTAssertEqual(Set(try Library.copies(set, store: store).keys), ["a"])
        lock(id)
        for store in [store, Store(root: store.root)] {
            XCTAssertEqual(Set(try Library.copies(set, store: store).keys), ["a"])
            XCTAssertEqual(try Library.photos(set, store: store).map(\.id), ["a"])
            XCTAssertNil(Library.photo(id, spec: spec, store: store))
            XCTAssertEqual(Library.available(set, store: store), ["a"])
        }
        XCTAssertEqual(Library.purgeGone(spec.key, store: store), 1)
        XCTAssertEqual(try store.manifest(spec.key)?.items.map(\.assetID), ["a"])
        XCTAssertNotNil(try store.kept()[id], "the copy was deleted")

        PhotoAccess.alsoGone = []
        XCTAssertEqual(Set(try Library.copies(set, store: store).keys), [id, "a"])
        lock(id)
        XCTAssertEqual(Set(try Library.copies(set, store: store).keys), [id, "a"], "it was still remembered")
    }

    /// TestEverySet checks a photo seen hidden through one set stays out of every other set it is in.
    func testEverySet() async throws {
        let id = try hidePhoto()
        let (store, set, _) = try await makeStore([id, "a"], keep: true)
        let other = PhotoSet(id: UUID(), name: "Other", items: set.items, keep: true)
        try store.saveSets([set, other])
        _ = try Library.copies(set, store: store)
        lock(id)
        XCTAssertEqual(Set(try Library.copies(other, store: store).keys), ["a"])
    }

    /// TestNeverSeen checks a copy still shows when Photos never said its photo was hidden, which is all
    /// that is known about photos kept before Matboard remembered hiding.
    func testNeverSeen() async throws {
        let id = try hidePhoto()
        lock(id)
        let (store, set, spec) = try await makeStore([id, "a"], keep: true)
        XCTAssertEqual(Set(try Library.copies(set, store: store).keys), [id, "a"])
        XCTAssertEqual(Library.purgeGone(spec.key, store: store), 0)
    }

    /// TestShowKept checks the owner can bring back the copy of a photo last seen hidden, and that nothing
    /// is brought back before Save, after a removal, or when the set cannot be saved.
    @MainActor
    func testShowKept() async throws {
        let id = try hidePhoto()
        let (store, set, _) = try await makeStore([id, "a"], keep: true)
        _ = try Library.copies(set, store: store)
        lock(id)
        let model = AppModel(store: store)
        model.load()
        let before = model.photos(set)
        XCTAssertEqual(before.wasHidden, [id])
        XCTAssertEqual(before.hidden, [id])
        XCTAssertEqual(before.onlyHere, ["a"])
        XCTAssertEqual(before.missing, [])
        let draft = model.photos(set, shown: [id])
        XCTAssertEqual(draft.wasHidden, [])
        XCTAssertEqual(draft.onlyHere, [id, "a"])
        XCTAssertEqual(try store.hidden(), [id], "asking for the copy changed something before Save")

        let config = store.root.appendingPathComponent("config").path
        try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: config)
        XCTAssertThrowsError(try model.saveSet(set, shown: [id]))
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: config)
        XCTAssertEqual(try store.hidden(), [id])

        let other = PhotoSet(id: UUID(), name: "Other", items: [SetItem(assetID: "a", focus: nil)], keep: true)
        try model.saveSet(other, shown: [id])
        XCTAssertEqual(try store.hidden(), [id], "a photo that was not in the saved set was brought back")
        try model.saveSet(set, shown: [id])
        XCTAssertEqual(try store.hidden(), [])
        XCTAssertEqual(Set(try Library.copies(set, store: store).keys), [id, "a"])
    }

    /// TestForget checks a hidden photo is remembered while any saved set has it, and no longer.
    @MainActor
    func testForget() async throws {
        let id = try hidePhoto()
        let (store, set, _) = try await makeStore([id, "a"], keep: true)
        let other = PhotoSet(id: UUID(), name: "Other", items: set.items, keep: true)
        try store.saveSets([set, other])
        _ = try Library.copies(set, store: store)
        lock(id)
        let model = AppModel(store: store)
        model.load()
        try model.deleteSet(set)
        XCTAssertEqual(try store.hidden(), [id])
        try model.deleteSet(other)
        XCTAssertEqual(try store.hidden(), [])
    }

    /// TestUnsaved checks a photo seen hidden counts as hidden even when that cannot be written, and is
    /// written once it can be.
    func testUnsaved() async throws {
        let (store, _, _) = try await makeStore(["a"], keep: true)
        let config = store.root.appendingPathComponent("config").path
        try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: config)
        addTeardownBlock { try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: config) }
        XCTAssertEqual(try store.noteHidden(["a": true]), ["a"])
        XCTAssertEqual(try store.hidden(), ["a"])
        let file = store.root.appendingPathComponent("config/hidden.json").path
        XCTAssertFalse(FileManager.default.fileExists(atPath: file))
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: config)
        XCTAssertEqual(try store.noteHidden([:]), ["a"])
        XCTAssertEqual(try store.load(Set<String>.self, "config/hidden.json"), ["a"])
        XCTAssertEqual(try store.noteHidden(["a": false]), [])
        XCTAssertEqual(try store.load(Set<String>.self, "config/hidden.json"), [])
    }

    /// TestDamagedList checks that a damaged list keeps every copy out that Photos cannot vouch for, and
    /// leaves the sets alone.
    func testDamagedList() async throws {
        let id = try hidePhoto()
        Library.alsoHidden = []
        let (store, set, _) = try await makeStore([id, "a"], keep: true)
        try store.save("broken", "config/hidden.json")
        XCTAssertEqual(Set(try Library.copies(set, store: store).keys), [id])
        XCTAssertEqual(try store.hidden(), ["a"])
        XCTAssertEqual(try store.sets(), [set])
        try store.showKept(["a"])
        XCTAssertEqual(Set(try Library.copies(set, store: store).keys), [id, "a"])
    }

    /// TestDamagedListNoAccess checks that with a damaged list and photo access off every copy stays out,
    /// prepared pictures included, and that each photo Photos returns once access is back shows by itself.
    func testDamagedListNoAccess() async throws {
        let id = try hidePhoto()
        Library.alsoHidden = []
        let (store, set, spec) = try await makeStore([id, "a"], keep: true)
        try store.save("broken", "config/hidden.json")
        PhotoAccess.testStatus = .denied
        XCTAssertEqual(try Library.copies(set, store: store), [:])
        XCTAssertEqual(Library.purgeGone(spec.key, store: store), 2)
        XCTAssertEqual(try store.manifest(spec.key)?.items, [])

        PhotoAccess.testStatus = nil
        XCTAssertEqual(Set(try Library.copies(set, store: store).keys), [id])
        XCTAssertEqual(try store.hidden(), ["a"])
        XCTAssertEqual(try store.kept().count, 2, "a copy was deleted")
    }

    /// TestDamagedListLimited checks that with a damaged list and only some photos shared, the rest have a
    /// square that can bring the copy back, which happens on Save.
    @MainActor
    func testDamagedListLimited() async throws {
        let id = try hidePhoto()
        Library.alsoHidden = []
        let (store, set, _) = try await makeStore([id, "a"], keep: true)
        try store.save("broken", "config/hidden.json")
        PhotoAccess.testStatus = .limited
        let model = AppModel(store: store)
        model.load()
        let photos = model.photos(set)
        XCTAssertEqual(photos.wasHidden, ["a"])
        XCTAssertEqual(photos.hidden, ["a"])
        XCTAssertTrue(photos.copied.contains("a"), "there is no copy to show")
        XCTAssertEqual(Set(try Library.copies(set, store: store).keys), [id])
        XCTAssertEqual(model.photos(set, shown: ["a"]).onlyHere, ["a"])
        try model.saveSet(set, shown: ["a"])
        XCTAssertEqual(Set(try Library.copies(set, store: store).keys), [id, "a"])
    }

    /// TestCleaning checks that deleting old pools leaves the list's lock alone.
    func testCleaning() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        addTeardownBlock { try? FileManager.default.removeItem(at: root) }
        let store = Store(root: root)
        try store.noteHidden(["a": true])
        store.removePools(except: [])
        XCTAssertTrue(FileManager.default.fileExists(atPath: root.appendingPathComponent("locks/hidden.lock").path))
    }

    /// TestViewer checks the viewer leaves out hidden photos, also once Photos stops returning them, and
    /// keeps the rest in order.
    func testViewer() async throws {
        let id = try hidePhoto()
        let (store, _, _) = try await makeStore([id, "a", "b"], keep: true)
        XCTAssertEqual(Library.unhidden(["b", id, "a"], store: store), ["b", "a"])
        XCTAssertEqual(Library.unhidden([id], store: store), [])
        lock(id)
        XCTAssertEqual(Library.unhidden(["b", id, "a"], store: store), ["b", "a"])
        PhotoAccess.alsoGone = []
        XCTAssertEqual(Library.unhidden(["b", id, "a"], store: store), ["b", id, "a"])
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
        let tests: [(hidden: Int, count: Int, was: Bool, want: String?)] = [
            (0, 2, false, nil), // Test 0: None hidden.
            // Test 1: One of several.
            (1, 2, false, "1 photo in this set is hidden in Photos, so widgets don't show it."),
            // Test 2: Two of several.
            (2, 3, false, "2 photos in this set are hidden in Photos, so widgets don't show them."),
            // Test 3: Every one.
            (2, 2, false, "Every photo in this set is hidden in Photos, so widgets can't show it."),
            // Test 4: The only one.
            (1, 1, false, "The photo in this set is hidden in Photos, so widgets can't show it."),
            // Test 5: One that Photos no longer returns.
            (1, 2, true, "1 photo in this set was hidden in Photos, so widgets don't show it."),
            // Test 6: Several, at least one of which Photos no longer returns.
            (2, 2, true, "2 photos in this set were hidden in Photos, so widgets don't show them."),
        ]
        for (testNum, test) in tests.enumerated() {
            XCTAssertEqual(HiddenWords.line(test.hidden, of: test.count, was: test.was), test.want, "test \(testNum)")
        }
        XCTAssertEqual(HiddenWords.square(was: false), "Hidden in Photos")
        XCTAssertEqual(HiddenWords.square(was: true), "Was hidden in Photos")
    }
}
