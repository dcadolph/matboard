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
        let words = app.staticTexts["The photo in this set is hidden in Photos, so widgets can't show it."]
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

    /// TestStaysHidden checks a photo seen hidden keeps its square when Photos stops returning it, and that
    /// its kept copy comes back only when the owner asks and saves.
    func testStaysHidden() {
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
        let hidden = app.descendants(matching: .any)["Hidden in Photos"]
        reach(app, hidden)
        XCTAssertTrue(hidden.exists)
        hidden.press(forDuration: 1.2)
        XCTAssertTrue(app.buttons["Remove"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["Show the kept copy"].exists, "offered while Photos says it is hidden")
        app.terminate()

        let words = "1 photo in this set was hidden in Photos, so widgets don't show it."
        for save in [false, true] {
            app = open(TestSwitch.lockOne)
            openBeach(app)
            let square = app.descendants(matching: .any)["Was hidden in Photos"]
            reach(app, app.staticTexts[words])
            XCTAssertTrue(app.staticTexts[words].exists)
            XCTAssertTrue(square.exists)
            XCTAssertFalse(app.staticTexts["Only in Matboard"].exists)
            XCTAssertFalse(app.buttons["Remove it from this set"].exists, "it counts as missing too")
            if !save {
                snapBoth(app, "was-hidden")
                let promise = keptLine(app, "Matboard keeps smaller copies")
                reach(app, promise)
                XCTAssertTrue(promise.label.contains("The photo marked hidden above won't show unless you unhide it."))
                snapBoth(app, "was-hidden-keep")
                for _ in 0..<3 where !square.isHittable { app.swipeDown() }
            }
            square.press(forDuration: 1.2)
            XCTAssertTrue(app.buttons["Show the kept copy"].waitForExistence(timeout: 5))
            app.buttons["Show the kept copy"].tap()
            XCTAssertTrue(app.staticTexts["Only in Matboard"].waitForExistence(timeout: 5))
            XCTAssertFalse(square.exists)
            app.buttons[save ? "Save" : "Cancel"].tap()
            XCTAssertTrue(app.navigationBars["Beach"].waitForNonExistence(timeout: 5))
            app.terminate()
        }

        app = open(TestSwitch.lockOne)
        openBeach(app)
        XCTAssertTrue(app.staticTexts["Only in Matboard"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.staticTexts[words].exists)
    }
}
