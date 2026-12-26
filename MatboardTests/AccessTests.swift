import Photos
import XCTest

@testable import Matboard

/// AccessTests check what Matboard says and does while it cannot see any photos.
final class AccessTests: XCTestCase {
    /// MakeStore returns a store in a fresh temporary directory.
    private func makeStore() -> Store {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        addTeardownBlock { try? FileManager.default.removeItem(at: root) }
        return Store(root: root)
    }

    /// TestCard checks the editor's card for each kind of access.
    func testCard() {
        let denied = "Matboard can't see your photos. Turn on access in Settings to show this set in your widgets."
        let tests: [(status: PHAuthorizationStatus, wantText: String?, wantAction: AccessCard.Action?)] = [
            (.authorized, nil, nil), // Test 0: Full access needs no card.
            (.limited, nil, nil), // Test 1: Limited access has its own line.
            (.denied, denied, .openSettings), // Test 2: Denied.
            ( // Test 3: Never asked.
                .notDetermined,
                "Matboard can't show this set in your widgets until it can see your photos. Tap Continue, and your iPad"
                    + " will ask.", .ask
            ),
            ( // Test 4: Restricted, which the owner cannot change.
                .restricted,
                "Photo access is turned off by a restriction on this iPad, so widgets can't show this set.", nil
            ),
        ]
        for (testNum, test) in tests.enumerated() {
            let card = AccessCard(test.status, device: "iPad")
            XCTAssertEqual(card?.text, test.wantText, "test \(testNum)")
            XCTAssertEqual(card?.action, test.wantAction, "test \(testNum)")
        }
        XCTAssertEqual(AccessCard.picked(1), "1 photo picked. Matboard can't show it yet.")
        XCTAssertEqual(AccessCard.picked(3), "3 photos picked. Matboard can't show them yet.")
    }

    /// TestCardList checks nobody gets past the photo card before Photos has an answer, and that the cards
    /// opened on Add a widget have no photo card then.
    func testCardList() {
        let tests: [(request: CardsRequest, asked: Bool, want: [Card])] = [
            (.all, false, [.welcome, .access]), // Test 0: Never asked.
            (.all, true, [.welcome, .access, .addWidget, .makeItYours]), // Test 1: Any answer.
            (.fromAddWidget, false, [.welcome, .addWidget, .makeItYours]), // Test 2: Show me again, never asked.
            (.fromAddWidget, true, [.welcome, .access, .addWidget, .makeItYours]), // Test 3: Show me again.
            (.addWidgetOnly, false, [.addWidget]), // Test 4: From Help.
        ]
        for (testNum, test) in tests.enumerated() {
            XCTAssertEqual(Card.list(test.request, asked: test.asked), test.want, "test \(testNum)")
        }
    }

    /// TestAddWidgetSteps checks the words and stills for each version of iOS, and that the plus button's
    /// animation skips the menu.
    func testAddWidgetSteps() {
        let end = " Choose Matboard, pick a size, and tap Add Widget."
        let tests: [(steps: AddWidgetSteps, want: String, wantStills: [String])] = [
            ( // Test 0: iOS 18 and later.
                .edit, "Touch and hold an empty spot on your Home Screen, tap Edit, then Add Widget." + end,
                ["Touch and hold the Home Screen", "Tap Edit, then Add Widget", "Choose Matboard", "Tap Add Widget"]
            ),
            ( // Test 1: iOS 17.
                .plus, "Touch and hold an empty spot on your Home Screen, then tap the plus button at the top." + end,
                ["Touch and hold the Home Screen", "Tap the plus button", "Choose Matboard", "Tap Add Widget"]
            ),
        ]
        for (testNum, test) in tests.enumerated() {
            XCTAssertEqual(test.steps.sentence, test.want, "test \(testNum)")
            XCTAssertEqual(test.steps.stills.map(\.caption), test.wantStills, "test \(testNum)")
            XCTAssertEqual(test.steps.moment(test.steps.loop), AddWidgetScene.end, accuracy: 0.001, "test \(testNum)")
        }
        XCTAssertEqual(AddWidgetSteps.edit.moment(2.5), 2.5)
        XCTAssertGreaterThanOrEqual(AddWidgetSteps.plus.moment(1.91), 3)
    }

    /// TestPlaceNote checks the preset editor says a location is sent exactly when a caption shows a place.
    func testPlaceNote() {
        let note = "To find a place name, Matboard sends the photo's location to Apple. The photo stays on this iPad."
        let tests: [(caption: CaptionMode, want: String?)] = [(.off, nil), (.date, nil), (.place, note), (.both, note)]
        for test in tests {
            XCTAssertEqual(PlaceWords.note(test.caption, device: "iPad"), test.want, "\(test.caption)")
        }
    }

    /// TestPrivacyFiles checks what the built app tells Apple: why it reads its own settings, and the
    /// words of the photo prompt.
    func testPrivacyFiles() throws {
        let url = try XCTUnwrap(Bundle.main.url(forResource: "PrivacyInfo", withExtension: "xcprivacy"))
        let file = try PropertyListSerialization.propertyList(from: Data(contentsOf: url), format: nil)
        let types = try XCTUnwrap((file as? [String: Any])?["NSPrivacyAccessedAPITypes"] as? [[String: Any]])
        let reasons = types.first {
            $0["NSPrivacyAccessedAPIType"] as? String == "NSPrivacyAccessedAPICategoryUserDefaults"
        }?["NSPrivacyAccessedAPITypeReasons"] as? [String]
        XCTAssertEqual(reasons, ["CA92.1"])
        XCTAssertEqual(
            Bundle.main.object(forInfoDictionaryKey: "NSPhotoLibraryUsageDescription") as? String,
            "Matboard shows your photos in its widgets, and marks a photo as a favorite when you tap the heart. It"
                + " never uploads your photos."
        )
    }

    /// TestKeepLine checks the line under the Keep switch, which never reads "0 photos kept".
    func testKeepLine() {
        let tests: [(kept: Int, total: Int, failure: KeepFailure?, want: String)] = [
            (40, 40, nil, "40 photos kept, 22 MB"), // Test 0: All kept.
            (1, 1, nil, "1 photo kept, 22 MB"), // Test 1: One photo, kept.
            // Test 2: No access.
            (12, 40, .noAccess, "12 of 40 photos kept, 22 MB. Matboard needs photo access for the rest."),
            // Test 3: No space.
            (12, 40, .noSpace, "12 of 40 photos kept, 22 MB. There isn't enough space on this iPhone."),
            // Test 4: iCloud out of reach.
            (
                12, 40, .iCloud,
                "12 of 40 photos kept, 22 MB. Matboard will try the rest again when it can reach iCloud."
            ),
            // Test 5: Nothing kept.
            (0, 40, .noAccess, "No photos kept yet. Matboard needs photo access for them."),
            // Test 6: Nothing kept, reason unknown.
            (0, 2, nil, "No photos kept yet. Matboard will try them again the next time you open it."),
            // Test 7: One photo, not kept.
            (0, 1, .iCloud, "No photos kept yet. Matboard will try this photo again when it can reach iCloud."),
        ]
        for (testNum, test) in tests.enumerated() {
            let got = KeepLine.text(
                kept: test.kept, total: test.total, bytes: 22_000_000, progress: nil, failure: test.failure,
                device: "iPhone"
            )
            XCTAssertEqual(got, test.want, "test \(testNum)")
        }
        let copying = KeepLine.text(kept: 3, total: 40, bytes: 0, progress: (12, 40), failure: .iCloud)
        XCTAssertEqual(copying, "Keeping 12 of 40")
    }

    /// TestReasons checks where a reason comes from, and which one is explained first.
    func testReasons() {
        XCTAssertEqual([KeepFailure.other, .iCloud, .noSpace, .noAccess].min(), .noAccess)
        XCTAssertEqual([KeepFailure.other, .iCloud, .noSpace].min(), .noSpace)
        XCTAssertEqual([KeepFailure.other, .iCloud].min(), .iCloud)
        XCTAssertEqual(KeepFailure(KeepFailure.iCloud), .iCloud)
        XCTAssertEqual(KeepFailure(StoreError.full), .noSpace)
        XCTAssertEqual(KeepFailure(StoreError.write), .other)
        let posix = NSError(domain: NSPOSIXErrorDomain, code: Int(ENOSPC))
        let wrapped = NSError(
            domain: NSCocoaErrorDomain, code: NSFileWriteUnknownError, userInfo: [NSUnderlyingErrorKey: posix]
        )
        for (testNum, test) in [
            (posix as Error, true), (wrapped, true), (CocoaError(.fileWriteOutOfSpace), true),
            (CocoaError(.fileWriteNoPermission), false),
        ].enumerated() {
            XCTAssertEqual(KeepFailure(StoreError(writing: test.0)) == .noSpace, test.1, "test \(testNum)")
        }
    }

    /// TestNeedsCloud checks which answers from Photos mean iCloud could not be reached.
    func testNeedsCloud() {
        func info(_ code: PHPhotosError.Code) -> [AnyHashable: Any] {
            [PHImageErrorKey: NSError(domain: PHPhotosErrorDomain, code: code.rawValue)]
        }
        let tests: [(info: [AnyHashable: Any]?, want: Bool)] = [
            (nil, false), // Test 0: Nothing known.
            ([PHImageResultIsInCloudKey: true], true), // Test 1: Only in iCloud.
            ([PHImageResultIsInCloudKey: false], false), // Test 2: On the device.
            (info(.networkError), true), // Test 3: Offline.
            (info(.networkAccessRequired), true), // Test 4: Download not allowed.
            (info(.invalidResource), false), // Test 5: A damaged photo.
        ]
        for (testNum, test) in tests.enumerated() {
            XCTAssertEqual(Library.needsCloud(test.info), test.want, "test \(testNum)")
        }
    }

    /// TestDraft checks a draft opens once, and not after a day.
    func testDraft() throws {
        let store = makeStore()
        let set = PhotoSet(id: UUID(), name: "Beach", items: [SetItem(assetID: "a", focus: nil)], keep: true)
        let saved = Date(timeIntervalSince1970: 1_000_000)
        XCTAssertNil(store.takeDraft(now: saved))
        try store.saveDraft(SetDraft(date: saved, set: set))
        XCTAssertEqual(store.takeDraft(now: saved.addingTimeInterval(60)), set)
        XCTAssertNil(store.takeDraft(now: saved.addingTimeInterval(61)))
        try store.saveDraft(SetDraft(date: saved, set: set))
        XCTAssertNil(store.takeDraft(now: saved.addingTimeInterval(SetDraft.maxAge)))
        try store.saveDraft(SetDraft(date: saved, set: set))
        store.dropDraft()
        XCTAssertNil(store.takeDraft(now: saved))
    }

    /// TestOneGate reads the source and checks nothing reads Photos around PhotoAccess, which would
    /// bring back the system prompt at launch.
    func testOneGate() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        let gated = ["PHAsset.fetch", "PHAssetCollection.fetch", "PHCollectionList.fetch", ".authorizationStatus("]
        var read = 0
        for folder in ["Matboard", "Shared", "MatboardWidgets"] {
            let files = FileManager.default.enumerator(at: root.appendingPathComponent(folder), includingPropertiesForKeys: nil)
            for case let file as URL in files ?? .init() where file.pathExtension == "swift" {
                let text = try String(contentsOf: file, encoding: .utf8)
                read += 1
                if file.lastPathComponent != "PhotoAccess.swift" {
                    for call in gated { XCTAssertFalse(text.contains(call), "\(file.lastPathComponent) uses \(call)") }
                }
                if file.lastPathComponent != "AppModel.swift" {
                    XCTAssertFalse(text.contains("requestAuthorization"), "\(file.lastPathComponent) asks for access")
                }
            }
        }
        XCTAssertGreaterThan(read, 20, "the source was not found")
    }
}
