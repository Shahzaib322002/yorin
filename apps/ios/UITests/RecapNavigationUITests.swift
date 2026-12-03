import XCTest

/// Recaps open on the tab's navigation path: a past period opens on top of the recaps list and
/// stays there, and Back returns to the list (it used to bounce back to the list on open, with
/// the period hidden underneath). Uses the DEBUG recap seed (`-uitest-recap-seed`).
final class RecapNavigationUITests: XCTestCase {
    override func setUp() {
        continueAfterFailure = false
    }

    @MainActor
    func testPastRecapStaysOpenAndBackReturnsToTheList() {
        let app = XCUIApplication()
        app.launchArguments = [
            "-uitest-reset",
            "-uitest-recap-seed",
            "-starting_tab",
            "1",
            "-uitest-recap-open",
            "list",
        ]
        app.launch()
        let list = app.navigationBars["Recaps"]
        XCTAssertTrue(list.waitForExistence(timeout: 30), "The recaps list did not open")
        let row = app.buttons["recap-history-row"].firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 10), "No past recap in the list")
        row.tap()
        sleep(2)
        XCTAssertFalse(list.exists, "The recaps list came back on top after opening a past recap")
        let back = app.navigationBars.firstMatch.buttons.firstMatch
        XCTAssertTrue(back.exists)
        back.tap()
        XCTAssertTrue(list.waitForExistence(timeout: 5), "Back did not return to the recaps list")
    }
}
