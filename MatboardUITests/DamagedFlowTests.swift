import XCTest

/// DamagedFlowTests walk through what the app says when a saved list cannot be opened.
final class DamagedFlowTests: UITestCase {
    /// TestStartOver damages both lists and checks the alerts come in turn, that Not now leaves a
    /// way back and no way to make a set that could not be saved, and that starting over puts the
    /// kept photos in a set.
    func testStartOver() {
        executionTimeAllowance = 600
        var app = open(TestSwitch.resetSets)
        startSet(app, "Beach") { Array($0.prefix(2)) }
        flipKeep(app)
        XCTAssertTrue(keptLine(app, "2 photos kept").waitForExistence(timeout: 20))
        app.buttons["Save"].tap()
        XCTAssertTrue(app.buttons["Beach, 2 photos"].waitForExistence(timeout: 5))
        app.terminate()

        app = XCUIApplication()
        app.launchArguments = ["-seenFirstRun", "YES", TestSwitch.breakSets, TestSwitch.breakPresets]
        app.launch()
        let sets = app.alerts["Matboard's list of sets is damaged"]
        let presets = app.alerts["Matboard's list of presets is damaged"]
        XCTAssertTrue(sets.waitForExistence(timeout: 20))
        XCTAssertTrue(sets.staticTexts.matching(NSPredicate(format: "label CONTAINS 'called Kept photos.'")).firstMatch.exists)
        snapBoth(app, "damaged-sets-alert")
        sets.buttons["Not now"].tap()
        XCTAssertTrue(presets.waitForExistence(timeout: 5))
        snapBoth(app, "damaged-presets-alert")
        presets.buttons["Not now"].tap()
        XCTAssertTrue(presets.waitForNonExistence(timeout: 5))

        app.tabBars.buttons["Sets"].tap()
        XCTAssertTrue(app.staticTexts["Matboard's list of sets is damaged."].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["New set"].isEnabled)
        XCTAssertFalse(app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'A set is'")).firstMatch.exists)
        snapBoth(app, "damaged-sets-list")
        app.buttons["Start over"].tap()
        XCTAssertTrue(sets.waitForExistence(timeout: 5))
        sets.buttons["Start over"].tap()
        XCTAssertTrue(app.buttons["Kept photos, 2 photos"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["New set"].isEnabled)

        app.tabBars.buttons["Presets"].tap()
        XCTAssertFalse(app.buttons["New preset"].isEnabled)
        app.buttons["Start over"].tap()
        XCTAssertTrue(presets.waitForExistence(timeout: 5))
        presets.buttons["Start over"].tap()
        XCTAssertTrue(app.staticTexts["A preset saves a look so you can use it on other widgets."].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["New preset"].isEnabled)
    }
}
