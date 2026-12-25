import XCTest

/// MissingFlowTests walk through what the app says when a set's photos cannot be found.
final class MissingFlowTests: UITestCase {
    /// SnapBoth takes a screenshot in light and in dark.
    private func snapBoth(_ app: XCUIApplication, _ name: String) {
        for (mode, label) in [(XCUIDevice.Appearance.dark, "dark"), (.light, "light")] {
            XCUIDevice.shared.appearance = mode
            var tries = 0
            while isDark(app) != (mode == .dark), tries < 20 {
                usleep(500_000)
                tries += 1
            }
            XCTAssertEqual(isDark(app), mode == .dark, "the screen never turned \(label)")
            snap(app, "\(name)-\(label)")
        }
    }

    /// IsDark reports whether the screen as a whole is darker than middle gray.
    private func isDark(_ app: XCUIApplication) -> Bool {
        var pixel = [UInt8](repeating: 0, count: 1)
        guard let image = app.screenshot().image.cgImage,
              let context = CGContext(data: &pixel, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 1,
                                      space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue)
        else { return false }
        context.interpolationQuality = .medium
        context.draw(image, in: CGRect(x: 0, y: 0, width: 1, height: 1))
        return pixel[0] < 128
    }

    /// FinishPick closes the picker with its button, which reads Done when the set already has photos.
    private func finishPick(_ app: XCUIApplication) {
        let button = app.buttons.matching(NSPredicate(format: "label IN {'Add', 'Done'}")).firstMatch
        XCTAssertTrue(button.waitForExistence(timeout: 5))
        tapCenter(button)
    }

    /// Reopen starts the app again with a launch switch and opens the Beach set.
    private func reopen(_ app: XCUIApplication, _ argument: String, row: String) -> XCUIApplication {
        app.terminate()
        let app = open(argument)
        app.tabBars.buttons["Sets"].tap()
        XCTAssertTrue(app.buttons[row].waitForExistence(timeout: 10), "no row reads \(row)")
        app.buttons[row].tap()
        XCTAssertTrue(app.navigationBars["Beach"].waitForExistence(timeout: 5))
        return app
    }

    /// TestMissingPhotos checks the words for a set with some photos missing and with all of them
    /// missing, that Undo and a pick keep the missing ones, and that picking again saves the set.
    func testMissingPhotos() {
        executionTimeAllowance = 600
        var app = open(TestSwitch.resetSets)
        startSet(app, "Beach") { Array($0.prefix(2)) }
        flipKeep(app)
        XCTAssertTrue(keptLine(app, "2 photos kept").waitForExistence(timeout: 20))
        app.buttons["Save"].tap()

        app = reopen(app, TestSwitch.missSome, row: "Beach, 2 photos")
        let words = app.staticTexts["2 photos in this set can't be found in Photos. They may have been deleted."]
        XCTAssertTrue(words.waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["2 photos"].exists)
        snapBoth(app, "missing-some")
        app.buttons["Remove them from this set"].tap()
        XCTAssertTrue(app.staticTexts["Removed 2 photos"].waitForExistence(timeout: 5))
        XCTAssertFalse(words.exists)
        app.buttons["Undo"].tap()
        XCTAssertTrue(words.waitForExistence(timeout: 5))
        reach(app, app.buttons["Add photos"])
        app.buttons["Add photos"].tap()
        tapCenter(waitForPickerCells(app)[2])
        finishPick(app)
        XCTAssertTrue(app.staticTexts["3 photos"].waitForExistence(timeout: 5))
        XCTAssertTrue(keptLine(app, "3 photos kept").waitForExistence(timeout: 20))
        app.swipeDown()
        XCTAssertTrue(words.waitForExistence(timeout: 5), "a pick dropped the missing photos")
        app.navigationBars["Beach"].buttons["Cancel"].tap()

        app = reopen(app, TestSwitch.missAll, row: "Beach, No photos found")
        XCTAssertTrue(keptLine(app, "Matboard can't find this set's photos in Photos.").waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["Remove them from this set"].exists)
        XCTAssertFalse(app.buttons["Add photos"].exists)
        snapBoth(app, "missing-all")
        app.buttons["Pick photos"].tap()
        tapCenter(waitForPickerCells(app)[0])
        finishPick(app)
        XCTAssertTrue(app.staticTexts["1 photo"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["Remove them from this set"].waitForExistence(timeout: 5))
        app.buttons["Save"].tap()
        XCTAssertTrue(app.buttons["Beach, 1 photo"].waitForExistence(timeout: 5))
    }
}
