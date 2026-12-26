import XCTest

/// HiddenFlowTests check what the editor says about a photo of a set that is hidden in Photos.
final class HiddenFlowTests: UITestCase {
    /// OpenBeach opens the Beach set, which counts both photos whether or not one is hidden.
    private func openBeach(_ app: XCUIApplication) {
        app.tabBars.buttons["Sets"].tap()
        XCTAssertTrue(app.buttons["Beach, 2 photos"].waitForExistence(timeout: 10))
        app.buttons["Beach, 2 photos"].tap()
        XCTAssertTrue(app.navigationBars["Beach"].waitForExistence(timeout: 5))
    }

    /// CheckSquare checks that a tap on the hidden photo's square opens nothing, and that touch and hold
    /// removes the photo, with an Undo that puts it back in its place.
    private func checkSquare(_ app: XCUIApplication, _ square: XCUIElement, words: XCUIElement) {
        let place = square.frame
        tapCenter(square)
        XCTAssertFalse(app.navigationBars["Focus point"].waitForExistence(timeout: 2), "the hidden photo opened")
        square.press(forDuration: 1.2)
        XCTAssertTrue(app.buttons["Remove"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["Set focus point"].exists)
        app.buttons["Remove"].tap()
        XCTAssertTrue(app.buttons["Undo"].waitForExistence(timeout: 3), "no way to undo")
        XCTAssertFalse(words.exists)
        app.buttons["Undo"].tap()
        XCTAssertTrue(square.waitForExistence(timeout: 3), "Undo did not bring it back")
        XCTAssertEqual(square.frame, place, "it came back in another place")
    }

    /// TestAllHidden checks the line and the squares of a set whose every photo is hidden.
    func testAllHidden() {
        var app = open(TestSwitch.resetSets)
        startSet(app, "Beach") { Array($0.prefix(1)) }
        app.buttons["Save"].tap()
        XCTAssertTrue(app.buttons["Beach, 1 photo"].waitForExistence(timeout: 5))
        app.terminate()

        app = open(TestSwitch.hideOne)
        app.tabBars.buttons["Sets"].tap()
        app.staticTexts["Beach"].tap()
        XCTAssertTrue(app.navigationBars["Beach"].waitForExistence(timeout: 5))
        let words = app.staticTexts["Every photo in this set is hidden in Photos, so widgets can't show it."]
        reach(app, words)
        XCTAssertTrue(words.exists)
        XCTAssertTrue(app.descendants(matching: .any)["Hidden in Photos"].exists)
        snapBoth(app, "all-hidden")
    }

    /// TestHiddenPhoto checks a hidden photo stays in its Kept set with a line that explains it, is
    /// not taken for deleted, and loses the line when it is unhidden.
    func testHiddenPhoto() {
        executionTimeAllowance = 600
        var app = open(TestSwitch.resetSets)
        startSet(app, "Beach") { Array($0.prefix(2)) }
        flipKeep(app)
        XCTAssertTrue(keptLine(app, "2 photos kept").waitForExistence(timeout: 20))
        app.buttons["Save"].tap()
        XCTAssertTrue(app.buttons["Beach, 2 photos"].waitForExistence(timeout: 5))
        app.terminate()

        app = open(TestSwitch.hideOne)
        openBeach(app)
        let words = app.staticTexts["1 photo in this set is hidden in Photos, so widgets don't show it."]
        reach(app, words)
        XCTAssertTrue(words.exists)
        snapBoth(app, "hidden")
        XCTAssertFalse(app.staticTexts["Only in Matboard"].exists)
        let square = app.descendants(matching: .any)["Hidden in Photos"]
        XCTAssertTrue(square.exists, "the hidden photo has no square of its own")
        checkSquare(app, square, words: words)
        reach(app, keptLine(app, "2 photos kept"))
        XCTAssertTrue(keptLine(app, "2 photos kept").exists)
        app.terminate()

        app = open()
        openBeach(app)
        XCTAssertFalse(words.waitForExistence(timeout: 3))
    }
}
