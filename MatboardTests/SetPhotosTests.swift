import Photos
import XCTest

@testable import Matboard

/// SetPhotosTests check what the app says and does about photos a set can no longer find.
final class SetPhotosTests: XCTestCase {
    /// Items returns set items for ids.
    private func items(_ ids: [String]) -> [SetItem] { ids.map { SetItem(assetID: $0, focus: nil) } }

    /// TestSort checks which photos are missing, hidden, or only in Matboard, and what is counted.
    func testSort() {
        let tests: [(
            copies: Set<String>?, found: [String: Bool], whole: Bool, wantMissing: Set<String>,
            wantOnlyHere: Set<String>, wantHidden: Set<String>, wantCount: Int, wantLostAll: Bool
        )] = [
            ([], ["a": false, "b": false, "c": false], true, [], [], [], 3, false), // Test 0: All in Photos.
            ([], ["a": false], true, ["b", "c"], [], [], 1, false), // Test 1: Two deleted.
            (["b", "c", "x"], ["a": false], true, [], ["b", "c"], [], 3, false), // Test 2: Deleted, but kept.
            (["b"], ["a": true], true, ["c"], ["b"], ["a"], 2, false), // Test 3: A hidden photo counts.
            ([], [:], true, ["a", "b", "c"], [], [], 0, true), // Test 4: Every photo missing.
            ([], ["a": false], false, [], [], [], 3, false), // Test 5: Limited access cannot tell.
            (nil, ["a": false], true, [], [], [], 3, false), // Test 6: The copies cannot be listed.
        ]
        let set = items(["a", "b", "c"])
        for (testNum, test) in tests.enumerated() {
            let got = SetPhotos(["a", "b", "c"], copies: test.copies, found: test.found, whole: test.whole)
            XCTAssertEqual(got.missing, test.wantMissing, "test \(testNum)")
            XCTAssertEqual(got.onlyHere, test.wantOnlyHere, "test \(testNum)")
            XCTAssertEqual(got.hidden, test.wantHidden, "test \(testNum)")
            XCTAssertEqual(got.counted(set).count, test.wantCount, "test \(testNum)")
            XCTAssertEqual(got.lostAll(set), test.wantLostAll, "test \(testNum)")
        }
        // B was last seen hidden and has a copy, c was too and has none, and a is no longer hidden.
        let got = SetPhotos(
            ["a", "b", "c"], copies: ["b"], found: ["a": false], remembered: ["a", "b", "c", "x"], whole: true
        )
        XCTAssertEqual(got.wasHidden, ["b", "c"])
        XCTAssertEqual(got.hidden, ["b", "c"])
        XCTAssertEqual(got.onlyHere, [])
        XCTAssertEqual(got.missing, [])
        XCTAssertEqual(got.counted(set).count, 3)
        XCTAssertEqual(got.keepable(set).map(\.assetID), ["a", "b"])
        XCTAssertFalse(SetPhotos().lostAll([]), "an empty set has lost nothing")
    }

    /// TestRestore checks Undo puts photos back where they were with their focus points, and leaves
    /// later changes alone.
    func testRestore() {
        let gone = SetItem(assetID: "gone", focus: FocusPoint(x: 0.2, y: 0.3))
        let refocused = SetItem(assetID: "b", focus: FocusPoint(x: 0.5, y: 0.5))
        let tests: [(items: [SetItem], removed: [SetItem], want: [SetItem])] = [
            (items(["a", "b"]), [gone], [items(["a"])[0], gone, items(["b"])[0]]), // Test 0: Back in the middle.
            // Test 1: A photo added and one refocused since stay so.
            ([refocused] + items(["new"]), [gone], [gone, refocused] + items(["new"])),
            ([gone] + items(["b"]), [gone], [gone] + items(["b"])), // Test 2: Already picked again.
        ]
        for (testNum, test) in tests.enumerated() {
            let got = SetMerge.restore(test.removed, to: test.items, order: ["a", "gone", "b"])
            XCTAssertEqual(got, test.want, "test \(testNum)")
        }
    }

    /// TestWords checks what the app says about missing photos.
    func testWords() {
        XCTAssertEqual(
            MissingWords.some(1), "1 photo in this set can't be found in Photos. It may have been deleted or hidden."
        )
        XCTAssertEqual(
            MissingWords.some(2), "2 photos in this set can't be found in Photos. They may have been deleted or hidden."
        )
        XCTAssertEqual(MissingWords.remove(1), "Remove it from this set")
        XCTAssertEqual(MissingWords.remove(2), "Remove them from this set")
        XCTAssertEqual(
            MissingWords.all(device: "iPad"),
            "Matboard can't find this set's photos in Photos. This can happen on a new iPad, or if the photos were "
                + "deleted or hidden. Pick the photos again to show this set in your widgets."
        )
    }

    /// TestKeptWords checks that no sentence about a kept copy claims to know a photo was deleted.
    func testKeptWords() {
        XCTAssertEqual(KeptWords.onlyHere(1, whole: true), "It may have been deleted or hidden in Photos.")
        XCTAssertEqual(KeptWords.onlyHere(2, whole: true), "They may have been deleted or hidden in Photos.")
        XCTAssertEqual(
            KeptWords.onlyHere(1, whole: false),
            "Matboard can't see this in Photos. It may be deleted, hidden, or not shared with Matboard."
        )
        XCTAssertEqual(
            KeptWords.onlyHere(2, whole: false),
            "Matboard can't see these in Photos. They may be deleted, hidden, or not shared with Matboard."
        )
        let start = "Matboard keeps smaller copies, sized for widgets. They can still show in widgets if you delete or "
            + "hide the photos in Photos."
        let end = " To stop showing one, remove it from this set. The copies aren't backups, and deleting Matboard "
            + "deletes them."
        let tests: [(count: Int, hidden: Int, want: String)] = [
            (0, 0, start + end), // Test 0: An empty set.
            (3, 0, start + end), // Test 1: None hidden.
            // Test 2: One of several hidden.
            (3, 1, start + " The photo marked hidden above won't show unless you unhide it." + end),
            // Test 3: Several hidden.
            (3, 2, start + " The photos marked hidden above won't show unless you unhide them." + end),
            // Test 4: The only photo hidden.
            (1, 1, "Matboard keeps a smaller copy, sized for widgets. It won't show in widgets unless you unhide the "
                + "photo in Photos. The copy isn't a backup, and deleting Matboard deletes it."),
            // Test 5: Every photo hidden.
            (2, 2, "Matboard keeps smaller copies, sized for widgets. They won't show in widgets unless you unhide the "
                + "photos in Photos. The copies aren't backups, and deleting Matboard deletes them."),
        ]
        for (testNum, test) in tests.enumerated() {
            XCTAssertEqual(KeptWords.promise(test.count, hidden: test.hidden), test.want, "test \(testNum)")
        }
        XCTAssertEqual(
            KeptWords.storage,
            "Smaller copies, sized for widgets, from sets you asked Matboard to keep. They stay, and can show in "
                + "widgets, even if you delete or hide the photos in Photos. They aren't backups, and deleting Matboard "
                + "deletes them."
        )
    }

    /// TestList checks the count the Sets list shows.
    @MainActor
    func testList() throws {
        guard PhotoAccess.whole else { throw XCTSkip("no full photo access") }
        let assets = PHAsset.fetchAssets(with: .image, options: nil)
        guard assets.count > 0 else { throw XCTSkip("empty library") }
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        addTeardownBlock { try? FileManager.default.removeItem(at: root) }
        let model = AppModel(store: Store(root: root))
        let some = PhotoSet(id: UUID(), name: "Some", items: items([assets.object(at: 0).localIdentifier, "gone"]))
        let all = PhotoSet(id: UUID(), name: "All", items: items(["gone-1", "gone-2"]))
        XCTAssertEqual(model.countText(some), "1 photo")
        XCTAssertEqual(model.countText(all), "No photos found")
    }
}
