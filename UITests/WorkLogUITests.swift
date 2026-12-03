import XCTest

/// Taps through the app like a person: check in and out, add an entry, open every page and Settings.
final class WorkLogUITests: XCTestCase {
    var app: XCUIApplication!

    override func setUp() {
        continueAfterFailure = false
        app = XCUIApplication()
        app.launchArguments = ["-reset", "-uitest", "-lang", "en"]
        addUIInterruptionMonitor(withDescription: "alerts") { alert in
            for b in ["Allow", "Don’t Allow", "Don't Allow", "OK"] where alert.buttons[b].exists { alert.buttons[b].tap(); return true }
            return false
        }
        app.launch()
    }

    func testCheckInAndOut() {
        let main = app.buttons["mainButton"]
        XCTAssertTrue(main.waitForExistence(timeout: 10))
        XCTAssertTrue(app.staticTexts["status"].label.contains("not checked in"))
        main.tap()
        XCTAssertTrue(app.staticTexts["stopwatch"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["status"].label.contains("Checked in at"))
        XCTAssertTrue(app.buttons["breakButton"].exists)
        sleep(2)
        main.tap()
        let status = app.staticTexts["status"]
        let checkedOut = NSPredicate(format: "label CONTAINS 'Checked out'")
        expectation(for: checkedOut, evaluatedWith: status)
        waitForExpectations(timeout: 5)
    }

    /// Any element with this test id (a text, a button or a group).
    func el(_ id: String) -> XCUIElement { app.descendants(matching: .any)[id].firstMatch }

    func wait(_ id: String, _ timeout: TimeInterval = 8) {
        let e = el(id)
        if !e.waitForExistence(timeout: timeout) {
            print(app.debugDescription)
            XCTFail("\(id) not found")
        }
    }

    func testAddEntry_andEveryPage() {
        XCTAssertTrue(app.buttons["mainButton"].waitForExistence(timeout: 10))
        app.tabBars.buttons["Entries"].tap()
        app.buttons["addEntry"].tap()
        XCTAssertTrue(app.buttons["saveEntry"].waitForExistence(timeout: 5))
        app.buttons["saveEntry"].tap()
        XCTAssertTrue(app.buttons["entry"].firstMatch.waitForExistence(timeout: 5))
        app.tabBars.buttons["Week"].tap()
        wait("weekTotal")
        app.tabBars.buttons["Month"].tap()
        wait("workDays")
        XCTAssertEqual(el("workDays").label, "1")
        app.buttons["reportButton"].tap()
        XCTAssertTrue(app.buttons["shareReport"].waitForExistence(timeout: 5))
        app.buttons["Close"].tap()
        app.buttons["settingsButton"].firstMatch.tap()
        XCTAssertTrue(app.buttons["settingsDone"].waitForExistence(timeout: 5))
        app.swipeUp(); app.swipeUp(); app.swipeUp()
        app.buttons["settingsDone"].tap()
    }

    func testHebrew_rightToLeft() {
        app.terminate()
        app.launchArguments = ["-reset", "-uitest", "-lang", "he"]
        app.launch()
        let main = app.buttons["mainButton"]
        XCTAssertTrue(main.waitForExistence(timeout: 10))
        XCTAssertEqual(main.label, "כניסה")
        XCTAssertTrue(app.tabBars.buttons["שבוע"].exists)
    }
}
