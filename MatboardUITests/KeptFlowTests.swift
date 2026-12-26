import XCTest

/// KeptFlowTests walk through what happens to a Kept set when Photos no longer has its photos, or
/// Matboard may not see them.
final class KeptFlowTests: UITestCase {
    /// Tap touches a point on the Home Screen, given as fractions of its width and height. Label
    /// lookups are slow and unreliable there.
    private func tap(_ x: Double, _ y: Double, hold: TimeInterval = 0.1) {
        springboard.coordinate(withNormalizedOffset: CGVector(dx: x, dy: y)).press(forDuration: hold)
        sleep(1)
    }

    /// Press taps the first button in app whose label starts with text.
    private func press(_ app: XCUIApplication, _ text: String) {
        let button = app.buttons.matching(NSPredicate(format: "label BEGINSWITH[c] %@", text)).firstMatch
        guard button.waitForExistence(timeout: 10) else {
            snap(app, "missing-\(text)")
            return XCTFail("no button labeled \(text)")
        }
        tapCenter(button)
    }

    /// GoHome shows the first Home Screen page.
    private func goHome() {
        for _ in 0..<2 {
            XCUIDevice.shared.press(.home)
            sleep(1)
        }
    }

    /// AddWidget adds a small Matboard widget, which lands in the top left corner, and points it
    /// at a set. The widget is removed when the test ends.
    private func addWidget(set: String) {
        goHome()
        tap(0.5, 0.66, hold: 2.5)
        tap(0.18, 0.038)
        tap(0.36, 0.107)
        let search = springboard.searchFields.firstMatch
        XCTAssertTrue(search.waitForExistence(timeout: 10))
        search.tap()
        search.typeText("Matboard")
        sleep(2)
        tap(0.4, 0.29)
        sleep(1)
        tap(0.5, 0.91)
        sleep(2)
        XCTAssertTrue(widget.exists, "the widget was not added")
        addTeardownBlock { self.removeWidget() }
        goHome()
        tap(0.27, 0.2, hold: 1.5)
        press(springboard, "Edit Widget")
        press(springboard, "Whole library")
        press(springboard, "Hand-picked set")
        XCTAssertTrue(springboard.buttons["Set"].waitForExistence(timeout: 10))
        tapCenter(springboard.buttons["Set"])
        press(springboard, set)
        sleep(1)
        tap(0.5, 0.93)
    }

    /// Widget is the Matboard widget on the page that is showing.
    private var widget: XCUIElement {
        springboard.icons.matching(NSPredicate(format: "label == 'Matboard' AND value == 'Widget'")).firstMatch
    }

    /// RemoveWidget takes the test's widget off the Home Screen.
    private func removeWidget() {
        goHome()
        guard widget.exists else { return }
        tap(0.5, 0.66, hold: 2.5)
        tap(0.087, 0.11)
        press(springboard, "Remove")
        goHome()
    }

    /// IsOrange reports whether the screen shows the test photo's orange at a point, waiting up to
    /// 20 seconds for it.
    private func isOrange(_ x: Double, _ y: Double) -> Bool {
        for _ in 0..<20 {
            if let image = XCUIScreen.main.screenshot().image.cgImage {
                var pixel = [UInt8](repeating: 0, count: 4)
                let context = CGContext(
                    data: &pixel, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
                    space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
                )
                let width = Double(image.width), height = Double(image.height)
                context?.draw(image, in: CGRect(x: -x * width, y: -(1 - y) * height, width: width, height: height))
                if pixel[0] > 230, (100...160).contains(pixel[1]), pixel[2] < 60 { return true }
            }
            sleep(1)
        }
        return false
    }

    /// DeleteNewestPhoto deletes the newest photo in Photos, which must be labeled with today.
    private func deleteNewestPhoto(_ today: String) {
        let photos = XCUIApplication(bundleIdentifier: "com.apple.mobileslideshow")
        photos.launch()
        let notifications = springboard.buttons["Don’t Allow"]
        if notifications.waitForExistence(timeout: 4) { notifications.tap() }
        press(photos, "Select")
        guard let newest = pickerCells(photos).last, newest.label.contains(today) else {
            snap(photos, "no-photo-from-today")
            return XCTFail("the newest photo is not from today")
        }
        tapCenter(newest)
        press(photos, "Delete")
        press(photos, "Delete Photo")
        sleep(2)
    }

    /// TestCloudMark checks that only photos iCloud could not hand over show the cloud mark, that the
    /// line says why nothing is kept, and that the next launch copies them.
    func testCloudMark() {
        var app = open(TestSwitch.resetSets, TestSwitch.failCopies)
        startSet(app, "Unknown") { Array($0.prefix(2)) }
        flipKeep(app)
        let none = keptLine(app, "No photos kept yet.")
        XCTAssertTrue(none.waitForExistence(timeout: 20))
        XCTAssertTrue(none.label.hasSuffix("Matboard will try them again the next time you open it."), none.label)
        app.swipeDown()
        XCTAssertFalse(app.descendants(matching: .any)["Not kept yet"].exists)
        app.terminate()

        app = open(TestSwitch.resetSets, TestSwitch.failCloud)
        startSet(app, "Clouds") { Array($0.prefix(2)) }
        flipKeep(app)
        XCTAssertTrue(none.waitForExistence(timeout: 20))
        XCTAssertTrue(none.label.hasSuffix("when it can reach iCloud."), none.label)
        let marks = app.descendants(matching: .any).matching(identifier: "Not kept yet")
        // With the form at its top already, a swipe down counts as closing the editor.
        if !marks.firstMatch.waitForExistence(timeout: 2) { app.swipeDown() }
        XCTAssertTrue(marks.firstMatch.waitForExistence(timeout: 5))
        XCTAssertEqual(marks.count, 2)
        snap(app, "cloud-mark")
        app.buttons["Save"].tap()
        XCTAssertTrue(app.staticTexts["Clouds"].waitForExistence(timeout: 5))
        app.terminate()

        app = open()
        sleep(5)
        app.tabBars.buttons["Sets"].tap()
        app.staticTexts["Clouds"].tap()
        XCTAssertTrue(app.navigationBars["Clouds"].waitForExistence(timeout: 5))
        XCTAssertFalse(marks.firstMatch.exists)
        for _ in 0..<4 where !app.switches.firstMatch.isHittable { app.swipeUp() }
        XCTAssertTrue(keptLine(app, "2 photos kept").waitForExistence(timeout: 10))
    }

    /// TestSpaceQuestion checks the question asked before keeping more once copies take a lot of
    /// space: Cancel leaves Keep off, and Continue copies.
    func testSpaceQuestion() {
        let app = open(TestSwitch.resetSets, TestSwitch.askEarly)
        startSet(app, "First") { Array($0.prefix(1)) }
        flipKeep(app)
        XCTAssertTrue(keptLine(app, "1 photo kept").waitForExistence(timeout: 20))
        app.buttons["Save"].tap()
        XCTAssertTrue(app.staticTexts["First"].waitForExistence(timeout: 5))
        startSet(app, "Second") { [$0[1]] }
        flipKeep(app)
        let question = app.alerts.matching(NSPredicate(format: "label BEGINSWITH 'Kept photos use'")).firstMatch
        XCTAssertTrue(question.waitForExistence(timeout: 5))
        snap(app, "space-question")
        question.buttons["Cancel"].tap()
        XCTAssertEqual(app.switches.firstMatch.value as? String, "0")
        XCTAssertFalse(keptLine(app, "1 photo kept").exists)
        flipKeep(app)
        XCTAssertTrue(question.waitForExistence(timeout: 5))
        question.buttons["Continue"].tap()
        XCTAssertTrue(keptLine(app, "1 photo kept").waitForExistence(timeout: 20))
        app.buttons["Save"].tap()
        XCTAssertTrue(app.staticTexts["Second"].waitForExistence(timeout: 5))
    }

    /// ShareFirstPhoto starts the app again with no access and shares only the newest photo with it.
    private func shareFirstPhoto(_ old: XCUIApplication) -> XCUIApplication {
        old.terminate()
        old.resetAuthorizationStatus(for: .photos)
        let app = XCUIApplication()
        app.launchArguments = ["-seenFirstRun", "YES"]
        app.launch()
        app.buttons["photo-access"].tap()
        press(springboard, "Limit Access")
        tapCenter(waitForPickerCells(app)[0])
        tapCenter(app.buttons["Done"].firstMatch)
        XCTAssertTrue(app.buttons["photo-access"].waitForNonExistence(timeout: 10), "no photo access")
        return app
    }

    /// TestLimitedAccess checks the words for a kept photo Matboard may not see: it could be
    /// deleted or only unshared, so neither is claimed.
    func testLimitedAccess() {
        executionTimeAllowance = 600
        var app = open(TestSwitch.resetSets)
        startSet(app, "Limits") { Array($0.prefix(2)) }
        flipKeep(app)
        XCTAssertTrue(keptLine(app, "2 photos kept").waitForExistence(timeout: 20))
        app.buttons["Save"].tap()
        XCTAssertTrue(app.staticTexts["Limits"].waitForExistence(timeout: 5))
        addTeardownBlock { XCUIApplication().resetAuthorizationStatus(for: .photos) }
        // On the simulator, Apple's picker sometimes closes without sharing the photo it showed as chosen.
        let copies = app.staticTexts.matching(identifier: "Kept copy")
        for _ in 0..<4 {
            app = shareFirstPhoto(app)
            app.tabBars.buttons["Sets"].tap()
            app.staticTexts["Limits"].tap()
            XCTAssertTrue(app.staticTexts["Kept copy"].waitForExistence(timeout: 10))
            if copies.count == 1 { break }
        }
        snap(app, "limited-access")
        XCTAssertEqual(copies.count, 1)
        XCTAssertTrue(keptLine(app, "Matboard can't see this in Photos.").exists)
        XCTAssertFalse(app.staticTexts["Only in Matboard"].exists)
    }

    /// TestDeletedPhoto keeps a photo, puts it in a widget, deletes it from Photos, and checks
    /// that the widget and the set still have it. It then resizes the widget, which must draw the
    /// photo again from the copy. iOS ignores a widget's settings in a build signed without a team.
    func testDeletedPhoto() { checkDeletedPhoto(TestSwitch.addPhoto) }

    /// TestDeletedLargePhoto does the same with a 48 megapixel photo.
    func testDeletedLargePhoto() { checkDeletedPhoto(TestSwitch.addLargePhoto) }

    /// CheckDeletedPhoto runs the deletion walk with the photo a launch switch adds.
    private func checkDeletedPhoto(_ addPhoto: String) {
        executionTimeAllowance = 600
        let app = open(TestSwitch.resetSets, addPhoto)
        let today = Date().formatted(Date.FormatStyle(locale: Locale(identifier: "en_US")).month(.wide).day(.twoDigits))
        startSet(app, "Beach") { cells in Array(cells.filter { $0.label.contains(today) }.prefix(1)) }
        flipKeep(app)
        XCTAssertTrue(keptLine(app, "1 photo kept").waitForExistence(timeout: 20))
        app.buttons["Save"].tap()
        XCTAssertTrue(app.staticTexts["Beach"].waitForExistence(timeout: 5))
        addWidget(set: "Beach")
        XCTAssertTrue(isOrange(0.27, 0.2), "the widget does not show the set's photo")

        deleteNewestPhoto(today)
        app.launchArguments = ["-seenFirstRun", "YES"]
        app.launch()
        app.tabBars.buttons["Sets"].tap()
        app.staticTexts["Beach"].tap()
        XCTAssertTrue(app.staticTexts["Only in Matboard"].waitForExistence(timeout: 10))
        snap(app, "only-in-matboard")
        goHome()
        XCTAssertTrue(isOrange(0.27, 0.2), "the widget lost the deleted photo")
        tap(0.27, 0.2, hold: 1.5)
        tap(0.415, 0.345)
        XCTAssertTrue(isOrange(0.73, 0.2), "the widget did not draw the deleted photo again")
        snap(springboard, "widget-after-delete")
    }
}

/// TestSwitch names the app's launch switches, which it reads in debug builds only.
enum TestSwitch {
    /// ResetSets removes every set and kept copy.
    static let resetSets = "--reset-sets"
    /// AddPhoto saves one detailed 12 megapixel photo with an orange band, taken now.
    static let addPhoto = "--add-photo"
    /// AddLargePhoto saves the same photo at 48 megapixels.
    static let addLargePhoto = "--add-large-photo"
    /// FailCopies makes every copy fail.
    static let failCopies = "--fail-copies"
    /// FailCloud makes every copy fail as when iCloud cannot be reached.
    static let failCloud = "--fail-cloud"
    /// AskEarly asks about space as soon as anything is kept.
    static let askEarly = "--ask-early"
    /// SlowCopies makes every copy take a minute and ignore being canceled.
    static let slowCopies = "--slow-copies"
    /// FailSaves makes every save of a set or preset fail as on a full disk.
    static let failSaves = "--fail-saves"
    /// MissSome adds two photos that do not exist to every set.
    static let missSome = "--miss-some"
    /// MissAll puts photos that do not exist in place of every set's own.
    static let missAll = "--miss-all"
    /// BreakSets damages the saved list of sets.
    static let breakSets = "--break-sets"
    /// BreakPresets damages the saved list of presets.
    static let breakPresets = "--break-presets"
    /// HideOne makes the first photo of the first set count as hidden in Photos.
    static let hideOne = "--hide-one"
    /// LockOne makes Photos stop returning the first photo of the first set.
    static let lockOne = "--lock-one"
    /// PlusSteps shows the steps for adding a widget on iOS 17.
    static let plusSteps = "--plus-steps"
    /// NoWidgets makes the Home Screen count as having no widgets.
    static let noWidgets = "--no-widgets"
    /// OpenPhoto opens a photo full screen as if tapped on a widget.
    static let openPhoto = "--open-photo"
    /// FailPhotos makes every full-size photo fail to load.
    static let failPhotos = "--fail-photos"
    /// SlowPhotos makes every full-size photo take 12 seconds longer.
    static let slowPhotos = "--slow-photos"
}
