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
        reach(app, keptLine(app, "2 photos kept"))
        XCTAssertTrue(keptLine(app, "2 photos kept").exists)
        app.terminate()

        app = open()
        openBeach(app)
        XCTAssertFalse(words.waitForExistence(timeout: 3))
    }
}
