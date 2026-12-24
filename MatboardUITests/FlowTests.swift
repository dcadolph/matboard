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

    /// TestFirstRun walks the first-run cards, grants access, and looks at the tabs. On a fresh
    /// simulator it runs before TestKeptSet, which needs the access.
    func testFirstRun() {
        let app = XCUIApplication()
        app.launchArguments = ["--reset-first-run"]
        app.launch()
        XCTAssertTrue(app.staticTexts["Your photos, framed."].waitForExistence(timeout: 10))
        snap(app, "1-card-welcome")
        app.swipeLeft()
        XCTAssertTrue(app.staticTexts["Choose your photos."].waitForExistence(timeout: 3))
        snap(app, "2-card-access")
        let allow = app.buttons["Allow Photos"]
        if allow.exists {
            allow.tap()
            allowPhotos(app)
        }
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
        XCTAssertFalse(app.buttons["Choose photos"].exists)
        sleep(3)
        snap(app, "5-widgets")

        app.buttons["Help"].tap()
        app.buttons["Adding a widget"].tap()
        XCTAssertTrue(app.staticTexts["Add a widget."].waitForExistence(timeout: 3))
        app.buttons["Done"].tap()
        XCTAssertTrue(app.navigationBars["Widgets"].waitForExistence(timeout: 5))

        app.tabBars.buttons["Presets"].tap()
        snap(app, "8-presets-empty")
        app.buttons["New preset"].tap()
        app.buttons["Cancel"].tap()

        app.terminate()
        app.launchArguments = []
        app.launch()
        XCTAssertTrue(app.navigationBars["Widgets"].waitForExistence(timeout: 10))
        XCTAssertFalse(app.staticTexts["Your photos, framed."].exists)
    }

    /// TestKeptSet makes a two-photo set, keeps it, and checks what asks before copies go.
    func testKeptSet() {
        let app = XCUIApplication()
        app.launchArguments = ["-seenFirstRun", "YES", "--reset-sets"]
        app.launch()
        XCTAssertTrue(app.navigationBars["Widgets"].waitForExistence(timeout: 10))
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
