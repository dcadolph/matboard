import Photos
import XCTest

@testable import Matboard

/// WidgetStatusTests check what a row on the Widgets tab says, and that it matches the widget.
final class WidgetStatusTests: XCTestCase {
    /// TestTable checks each line of the table, first match first.
    func testTable() {
        typealias Facts = WidgetStatus.Facts
        let tests: [(facts: Facts, want: WidgetStatus)] = [
            (Facts(access: .denied, kind: .library, photos: 5), .needsAccess), // Test 0: No access.
            (Facts(access: .notDetermined, kind: .album, gone: true), .needsAccess), // Test 1: Never asked.
            (Facts(access: .restricted, kind: .handPicked, photos: 5), .needsAccess), // Test 2: No kept copies.
            (Facts(access: .denied, kind: .handPicked, copies: true, photos: 5), .ready), // Test 3: Kept copies.
            (Facts(access: .authorized, kind: .album, gone: true, photos: 5), .albumGone), // Test 4: Album gone.
            (Facts(access: .limited, kind: .album, gone: true, photos: 0), .albumsUnseen), // Test 5: Albums unseen.
            (Facts(access: .limited, kind: .handPicked, gone: true), .setGone), // Test 6: Set gone.
            (Facts(access: .limited, kind: .handPicked, unshared: true), .noneShared), // Test 7: None shared.
            // Test 8: None shared, but kept.
            (Facts(access: .limited, kind: .handPicked, copies: true, unshared: true, photos: 2), .ready),
            // Test 9: Full access, so the photos are deleted and not unshared.
            (Facts(access: .authorized, kind: .handPicked, unshared: true, photos: 0), .noneMatch),
            (Facts(access: .limited, kind: .library, photos: 0), .noneSharedMatch), // Test 10: Shared, no match.
            (Facts(access: .limited, kind: .onThisDay, photos: 0), .noneSharedMatch), // Test 11: The same, this day.
            (Facts(access: .authorized, kind: .onThisDay, photos: 0), .noneThisDay), // Test 12: Nothing this day.
            (Facts(access: .authorized, kind: .library, photos: 0), .noneMatch), // Test 13: Nothing matches.
            (Facts(access: .limited, kind: .handPicked, photos: 0), .noneMatch), // Test 14: Shared but hidden.
            (Facts(access: .limited, kind: .library, photos: 3), .ready), // Test 15: Some shared.
            (Facts(access: .authorized, kind: .library), .waiting), // Test 16: Never prepared.
        ]
        for (testNum, test) in tests.enumerated() {
            XCTAssertEqual(WidgetStatus(test.facts), test.want, "test \(testNum)")
        }
    }

    /// TestWords checks each sentence, its second line and its button.
    func testWords() {
        let tests: [(status: WidgetStatus, want: String, wantHint: String?, wantShare: String?)] = [
            (.needsAccess, "Needs photo access", nil, nil), // Test 0.
            ( // Test 1.
                .albumGone, "This album is gone. Touch and hold the widget, tap Edit Widget, and choose another.", nil,
                nil
            ),
            ( // Test 2.
                .albumsUnseen, "Matboard can't see albums while only some photos are shared. Share all photos, or"
                    + " choose another source.", nil, nil
            ),
            ( // Test 3.
                .setGone, "This set was deleted. Touch and hold the widget, tap Edit Widget, and choose another.", nil,
                nil
            ),
            ( // Test 4.
                .noneShared, "None of this set's photos are shared with Matboard.", nil, "Share them with Matboard"
            ),
            ( // Test 5.
                .noneSharedMatch, "None of the photos you shared match this widget's settings.",
                "Share more photos, or touch and hold the widget and tap Edit Widget.", nil
            ),
            (.noneThisDay, "No photos from around this day in earlier years.", nil, nil), // Test 6.
            ( // Test 7.
                .noneMatch, "No photos match this widget's settings.",
                "Touch and hold the widget and tap Edit Widget to change them.", nil
            ),
            (.incomplete("Choose."), "Choose.", nil, nil), // Test 8.
        ]
        for (testNum, test) in tests.enumerated() {
            XCTAssertEqual(test.status.text, test.want, "test \(testNum)")
            XCTAssertEqual(test.status.hint, test.wantHint, "test \(testNum)")
            XCTAssertEqual(test.status.share, test.wantShare, "test \(testNum)")
        }
    }

    /// TestRow checks what the app looks up for a widget: its set, its kept copies, and its thumbnail,
    /// which is empty when the widget asks for access.
    @MainActor
    func testRow() throws {
        addTeardownBlock { PhotoAccess.testStatus = nil }
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        addTeardownBlock { try? FileManager.default.removeItem(at: root) }
        let store = Store(root: root)
        let set = PhotoSet(id: UUID(), name: "Set", items: [SetItem(assetID: "a", focus: nil)], keep: true)
        try store.saveSets([set])
        let spec = PoolSpec(
            source: Source(kind: .handPicked, collectionID: set.id.uuidString),
            filter: SourceFilter(includeLivePhotos: true, skipScreenshots: false, orientation: .all),
            order: .newestFirst, rotation: .interval(minutes: 60), look: .standard, shape: .square
        )
        let item = PoolItem(assetID: "a", file: "a.heic", date: nil, place: nil, dayKey: nil, stamp: "", bytes: 1)
        try store.saveManifest(
            PoolManifest(key: spec.key, spec: spec, createdAt: Date(), startSlot: 0, items: [item])
        )

        func look(_ access: PHAuthorizationStatus) -> (status: WidgetStatus, path: String?) {
            PhotoAccess.testStatus = access
            return AppModel(store: store).look(at: spec, start: 0)
        }
        XCTAssertEqual(look(.denied).status, .needsAccess)
        XCTAssertNil(look(.denied).path, "the row shows a photo the widget does not")
        XCTAssertEqual(look(.limited).status, .noneShared)

        try store.addKept(
            KeptPhoto(assetID: "a", file: "k.heic", date: nil, width: 1, height: 1, provisional: false), data: Data([1])
        )
        try store.saveManifest(
            PoolManifest(key: spec.key, spec: spec, createdAt: Date(), startSlot: 0, items: [item])
        )
        for access in [PHAuthorizationStatus.denied, .limited, .authorized] {
            XCTAssertEqual(look(access).status, .ready)
            XCTAssertNotNil(look(access).path)
        }

        try store.saveSets([])
        XCTAssertEqual(look(.authorized).status, .setGone)
        XCTAssertEqual(look(.denied).status, .needsAccess)
        try Data("broken".utf8).write(to: root.appendingPathComponent("config/sets.json"))
        XCTAssertNotEqual(look(.authorized).status, .setGone, "a damaged list was taken for a deleted set")
    }
}
