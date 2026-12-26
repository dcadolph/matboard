import XCTest

/// FlowTests drive the app the way a person would: grant photo access, look at each screen, and
/// build a set. Screenshots are attached to the result for review.
final class FlowTests: UITestCase {
    /// CheckKeepOff turns Keep off in the saved set and checks that a swipe down and Save both ask
    /// first, and that Cancel leaves the copies in place.
    private func checkKeepOff(_ app: XCUIApplication) {
        app.staticTexts["Trips"].tap()
        XCTAssertTrue(app.navigationBars["Trips"].waitForExistence(timeout: 5))
        flipKeep(app)
        let bar = app.navigationBars["Trips"].coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        bar.press(forDuration: 0.1, thenDragTo: bar.withOffset(CGVector(dx: 0, dy: 600)))
        XCTAssertTrue(app.alerts["Discard changes?"].waitForExistence(timeout: 5))
        snap(app, "7b-discard")
        app.alerts.buttons["Keep Editing"].tap()
        app.buttons["Save"].tap()
        XCTAssertTrue(app.alerts["Remove 2 kept copies?"].waitForExistence(timeout: 5))
        snap(app, "7c-remove-copies")
        app.alerts.buttons["Cancel"].tap()
        app.navigationBars["Trips"].buttons["Cancel"].tap()
        app.staticTexts["Trips"].tap()
        XCTAssertTrue(app.navigationBars["Trips"].waitForExistence(timeout: 5))
        for _ in 0..<4 where !app.switches.firstMatch.isHittable { app.swipeUp() }
        XCTAssertTrue(keptLine(app, "2 photos kept").waitForExistence(timeout: 5))
        app.navigationBars["Trips"].buttons["Cancel"].tap()
    }

    /// CheckStorage opens Storage from the line on the Widgets tab, and the Kept set from there.
    private func checkStorage(_ app: XCUIApplication) {
        app.tabBars.buttons["Widgets"].tap()
        let line = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Matboard is using'")).firstMatch
        XCTAssertTrue(line.waitForExistence(timeout: 10))
        XCTAssertGreaterThanOrEqual(line.frame.height, 44)
        line.tap()
        XCTAssertTrue(app.navigationBars["Storage"].waitForExistence(timeout: 5))
        snap(app, "7d-storage")
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Trips'")).firstMatch.tap()
        XCTAssertTrue(app.navigationBars["Trips"].waitForExistence(timeout: 5))
        app.navigationBars["Trips"].buttons["Cancel"].tap()
        app.navigationBars["Storage"].buttons.firstMatch.tap()
    }

    /// CheckNotSaved closes the alert about a failed Save, and checks the editor is still open.
    private func checkNotSaved(_ app: XCUIApplication, _ kind: String, editor: String) {
        let alert = app.alerts["This \(kind) wasn't saved"]
        XCTAssertTrue(alert.waitForExistence(timeout: 10), "no alert about the \(kind)")
        XCTAssertTrue(keptLine(app, "There isn't enough space on this").exists)
        snap(app, "not-saved-\(editor)")
        alert.buttons["OK"].tap()
        XCTAssertTrue(app.navigationBars[editor].waitForExistence(timeout: 5), "the editor closed")
    }

    /// TestFailedSave checks that a set or preset that cannot be saved or deleted says so, that its
    /// editor stays open, and that the lists keep what is on disk.
    func testFailedSave() {
        var app = open(TestSwitch.resetSets)
        startSet(app, "Safe") { Array($0.prefix(1)) }
        flipKeep(app)
        XCTAssertTrue(keptLine(app, "1 photo kept").waitForExistence(timeout: 20))
        app.buttons["Save"].tap()
        XCTAssertTrue(app.staticTexts["Safe"].waitForExistence(timeout: 5))
        app.terminate()

        app = open(TestSwitch.failSaves)
        startSet(app, "Lost") { Array($0.prefix(1)) }
        app.buttons["Save"].tap()
        checkNotSaved(app, "set", editor: "Lost")
        app.navigationBars["Lost"].buttons["Cancel"].tap()
        XCTAssertTrue(app.staticTexts["Safe"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.staticTexts["Lost"].exists)

        app.staticTexts["Safe"].tap()
        XCTAssertTrue(app.navigationBars["Safe"].waitForExistence(timeout: 5))
        flipKeep(app)
        app.buttons["Save"].tap()
        XCTAssertTrue(app.alerts["Remove 1 kept copy?"].waitForExistence(timeout: 5))
        app.alerts.buttons["Turn off"].tap()
        checkNotSaved(app, "set", editor: "Safe")
        app.navigationBars["Safe"].buttons["Cancel"].tap()

        XCTAssertTrue(app.staticTexts["Safe"].waitForExistence(timeout: 5))
        // A swipe on the short name is taken for a tap, so drag across the row.
        let row = app.buttons["Safe, 1 photo"]
        row.coordinate(withNormalizedOffset: CGVector(dx: 0.8, dy: 0.5)).press(
            forDuration: 0.05, thenDragTo: row.coordinate(withNormalizedOffset: CGVector(dx: 0.45, dy: 0.5))
        )
        app.buttons["Delete"].tap()
        XCTAssertTrue(app.alerts["This set wasn't deleted"].waitForExistence(timeout: 5))
        snap(app, "not-deleted")
        app.alerts.buttons["OK"].tap()
        XCTAssertTrue(app.staticTexts["Safe"].waitForExistence(timeout: 5))

        app.tabBars.buttons["Presets"].tap()
        app.buttons["New preset"].tap()
        XCTAssertTrue(app.navigationBars["New preset"].waitForExistence(timeout: 5))
        app.buttons["Save"].tap()
        checkNotSaved(app, "preset", editor: "New preset")
    }

    /// TestLargeKeepWords takes pictures of the text under the Keep switch and on the Storage page at the
    /// largest text size, where both must scroll and not be cut. One photo is hidden, which adds a sentence.
    func testLargeKeepWords() {
        var app = open(TestSwitch.resetSets)
        startSet(app, "Large") { Array($0.prefix(2)) }
        app.buttons["Save"].tap()
        XCTAssertTrue(app.buttons["Large, 2 photos"].waitForExistence(timeout: 5))
        app.terminate()

        app = open(
            TestSwitch.hideOne, "-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"
        )
        app.tabBars.buttons["Sets"].tap()
        app.staticTexts["Large"].tap()
        XCTAssertTrue(app.navigationBars["Large"].waitForExistence(timeout: 5))
        let keep = app.switches.firstMatch
        reach(app, keep)
        XCTAssertTrue(keep.label.contains("The photo marked hidden above won't show"), keep.label)
        XCTAssertTrue(keep.label.hasSuffix("and deleting Matboard deletes them."), keep.label)
        for part in 1...4 {
            snap(app, "large-keep-\(part)")
            app.swipeUp(velocity: .slow)
        }
    }

    /// TestSaveAndQuit checks that a set is there after Save and quitting at once while a photo is
    /// being copied, both new and changed, and that the next launch makes the copies.
    func testSaveAndQuit() {
        var app = open(TestSwitch.resetSets, TestSwitch.slowCopies)
        startSet(app, "Quick") { Array($0.prefix(2)) }
        flipKeep(app)
        XCTAssertTrue(keptLine(app, "Keeping").waitForExistence(timeout: 10), "nothing is being copied")
        app.buttons["Save"].tap()
        app.terminate()

        app = open()
        app.tabBars.buttons["Sets"].tap()
        XCTAssertTrue(app.buttons["Quick, 2 photos"].waitForExistence(timeout: 5), "the new set is gone")
        app.staticTexts["Quick"].tap()
        XCTAssertTrue(app.navigationBars["Quick"].waitForExistence(timeout: 5))
        reach(app, app.switches.firstMatch)
        XCTAssertTrue(keptLine(app, "2 photos kept").waitForExistence(timeout: 30), "the copies were not made")
        app.terminate()

        app = open(TestSwitch.slowCopies)
        app.tabBars.buttons["Sets"].tap()
        app.staticTexts["Quick"].tap()
        XCTAssertTrue(app.navigationBars["Quick"].waitForExistence(timeout: 5))
        reach(app, app.buttons["Add photos"])
        app.buttons["Add photos"].tap()
        let cells = waitForPickerCells(app)
        XCTAssertGreaterThan(cells.count, 2, "no third photo to add")
        tapCenter(cells[2])
        app.buttons["Done"].tap()
        reach(app, app.switches.firstMatch)
        XCTAssertTrue(keptLine(app, "Keeping").waitForExistence(timeout: 10), "nothing is being copied")
        app.buttons["Save"].tap()
        app.terminate()

        app = open()
        app.tabBars.buttons["Sets"].tap()
        XCTAssertTrue(app.buttons["Quick, 3 photos"].waitForExistence(timeout: 5), "the change is gone")
    }

    /// TestFirstRun walks the first-run cards, grants access, and looks at the tabs.
    func testFirstRun() {
        let app = XCUIApplication()
        app.launchArguments = ["--reset-first-run"]
        app.launch()
        XCTAssertTrue(app.staticTexts["Your photos, framed."].waitForExistence(timeout: 10))
        snap(app, "1-card-welcome")
        app.swipeLeft()
        XCTAssertTrue(app.staticTexts["Choose your photos."].waitForExistence(timeout: 3))
        snap(app, "2-card-access")
        guard let allow = askButton(app) else { return XCTFail("no Continue button") }
        XCTAssertEqual(allow.label, "Continue")
        XCTAssertFalse(app.buttons["Skip"].exists, "a way out before the prompt")
        allow.tap()
        XCTAssertTrue(allowPhotos(), "no prompt")
        XCTAssertTrue(app.staticTexts["All set"].waitForExistence(timeout: 8))
        snap(app, "2b-card-access-answered")
        tapContinue(app)
        XCTAssertTrue(app.staticTexts["Add a widget."].waitForExistence(timeout: 3))
        sleep(2)
        snap(app, "3-card-add-widget")
        tapContinue(app)
        XCTAssertTrue(app.staticTexts["Make it yours."].waitForExistence(timeout: 3))
        snap(app, "4-card-make-it-yours")
        app.buttons["Done"].tap()
        XCTAssertTrue(app.navigationBars["Widgets"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["photo-access"].exists)
        sleep(3)
        snap(app, "5-widgets")

        app.buttons["Help"].tap()
        for name in ["Privacy Policy", "Get Support"] {
            XCTAssertTrue(app.buttons[name].waitForExistence(timeout: 3), "no \(name) in Help")
        }
        snap(app, "5b-help")
        app.buttons["Adding a widget"].tap()
        XCTAssertTrue(app.staticTexts["Add a widget."].waitForExistence(timeout: 3))
        app.buttons["Done"].tap()
        XCTAssertTrue(app.navigationBars["Widgets"].waitForExistence(timeout: 5))

        app.tabBars.buttons["Presets"].tap()
        snap(app, "8-presets-empty")
        app.buttons["New preset"].tap()
        let note = keptLine(app, "To find a place name, Matboard sends the photo's location to Apple.")
        XCTAssertFalse(note.exists)
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Caption'")).firstMatch.tap()
        app.buttons["Place"].tap()
        XCTAssertTrue(note.waitForExistence(timeout: 3), "nothing says the location is sent")
        snap(app, "8b-preset-place")
        app.buttons["Cancel"].tap()

        app.terminate()
        app.launchArguments = []
        app.launch()
        XCTAssertTrue(app.navigationBars["Widgets"].waitForExistence(timeout: 10))
        XCTAssertFalse(app.staticTexts["Your photos, framed."].exists)
    }

    /// TestAddWidgetSteps checks the words and takes pictures of the drawing for iOS 17 and for later versions.
    func testAddWidgetSteps() {
        for (name, switches, words) in [
            ("edit", [], "tap Edit, then Add Widget."),
            ("plus", [TestSwitch.plusSteps], "tap the plus button at the top."),
        ] {
            let app = XCUIApplication()
            app.launchArguments = ["-seenFirstRun", "YES", TestSwitch.noWidgets] + switches
            app.launch()
            let match = NSPredicate(format: "label CONTAINS %@", words)
            XCTAssertTrue(app.staticTexts.matching(match).firstMatch.waitForExistence(timeout: 20), "\(name) tab")
            app.buttons["Help"].tap()
            app.buttons["Adding a widget"].tap()
            XCTAssertTrue(app.staticTexts["Add a widget."].waitForExistence(timeout: 5))
            XCTAssertTrue(app.staticTexts.matching(match).firstMatch.exists, "\(name) card")
            for part in 1...12 {
                snap(app, String(format: "steps-%@-%02d", name, part))
                usleep(500_000)
            }
            app.terminate()
        }
    }

    /// TestKeptSet makes a two-photo set, keeps it, and checks what asks before copies go.
    func testKeptSet() {
        let app = open(TestSwitch.resetSets)
        app.tabBars.buttons["Sets"].tap()
        snap(app, "6-sets-empty")
        app.buttons["New set"].tap()
        app.textFields.firstMatch.tap()
        dismissKeyboardTip(app)
        app.textFields.firstMatch.typeText("Trips\n")
        XCTAssertTrue(app.staticTexts["To show a whole album that keeps up with changes, choose Album as the widget's source."].exists)
        app.buttons["Add photos"].tap()
        let cells = waitForPickerCells(app)
        snap(app, "6b-apple-picker")
        XCTAssertGreaterThanOrEqual(cells.count, 2)
        let firstLabel = cells[0].label
        tapCenter(cells[0])
        tapCenter(cells[1])
        app.buttons["Add"].tap()
        XCTAssertTrue(app.staticTexts["2 photos"].waitForExistence(timeout: 5))
        app.buttons["Add photos"].tap()
        let again = waitForPickerCells(app).first { $0.label == firstLabel }
        XCTAssertNotNil(again, "picked photo not found again")
        if let again { tapCenter(again) }
        XCTAssertTrue(app.buttons["Collections"].exists)
        app.buttons["Done"].tap()
        XCTAssertTrue(app.staticTexts["Removed 1 photo"].waitForExistence(timeout: 5))
        snap(app, "6c-undo-banner")
        app.buttons["Undo"].tap()
        XCTAssertTrue(app.staticTexts["2 photos"].waitForExistence(timeout: 3))
        flipKeep(app)
        XCTAssertTrue(keptLine(app, "2 photos kept").waitForExistence(timeout: 20))
        snap(app, "6d-kept")
        app.buttons["Save"].tap()
        XCTAssertTrue(app.staticTexts["Trips"].waitForExistence(timeout: 5))
        snap(app, "7-sets")
        checkKeepOff(app)
        checkStorage(app)
    }
}
