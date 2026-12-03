import XCTest

/// Auto-scroll and the rotation lock in the seeded offline manga (`-uitest-strip-seed`): the long
/// strip scrolls on its own until the menu opens, the paged viewer turns pages on a timer, and a
/// landscape lock turns the reader and lets go when it closes. Settings come in through launch
/// arguments (the arguments domain of `UserDefaults`).
final class ReaderAutoScrollUITests: XCTestCase {
    override func setUp() {
        continueAfterFailure = false
    }

    @MainActor
    func testLongStripScrollsUntilTheMenuOpens() {
        let app = launch(["-reader_auto_scroll_speed", "10"])
        let number = openReader(app)
        let start = position(number)
        startAutoScroll(app)
        sleep(10)
        let moved = position(number)
        XCTAssertGreaterThan(moved, start, "Auto-scroll did not move the strip")
        // Opening the menu pauses it.
        center(app).tap()
        XCTAssertTrue(app.buttons["Auto-scroll"].waitForExistence(timeout: 5), "The menu did not open paused")
        center(app).tap()
        let paused = position(number)
        sleep(3)
        XCTAssertEqual(position(number), paused, "The strip kept moving after the menu opened")
    }

    @MainActor
    func testPagedViewerTurnsPagesOnATimer() {
        let app = launch(["-uitest-paged", "-reader_auto_page_interval", "2"])
        let number = openReader(app)
        XCTAssertEqual(position(number), 0)
        startAutoScroll(app)
        sleep(7)
        XCTAssertGreaterThanOrEqual(position(number), 2, "Pages were not turned on the timer")
    }

    @MainActor
    func testLandscapeLockTurnsTheReaderAndLetsGo() {
        XCUIDevice.shared.orientation = .portrait
        let app = launch(["-pref_rotation_type_key", "3"])
        _ = openReader(app)
        sleep(2)
        let frame = app.windows.firstMatch.frame
        XCTAssertGreaterThan(frame.width, frame.height, "The reader is not in landscape")
        center(app).tap()
        app.buttons["Close"].firstMatch.tap()
        sleep(2)
        let after = app.windows.firstMatch.frame
        XCTAssertGreaterThan(after.height, after.width, "Leaving the reader did not go back to portrait")
    }

    // MARK: Helpers

    @MainActor
    private func launch(_ arguments: [String]) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-uitest-reset", "-uitest-strip-seed"] + arguments
        app.launch()
        return app
    }

    @MainActor
    private func openReader(_ app: XCUIApplication) -> XCUIElement {
        let number = app.staticTexts["reader-page-number"]
        XCTAssertTrue(number.waitForExistence(timeout: 60), "The reader did not open")
        // The tap zones overlay shows on a first open and fades.
        sleep(3)
        return number
    }

    @MainActor
    private func center(_ app: XCUIApplication) -> XCUICoordinate {
        app.windows.firstMatch.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
    }

    /// Opens the menu and taps the bottom bar's auto-scroll control, which closes the menu.
    @MainActor
    private func startAutoScroll(_ app: XCUIApplication) {
        center(app).tap()
        let play = app.buttons["Auto-scroll"]
        XCTAssertTrue(play.waitForExistence(timeout: 5), "No auto-scroll control in the menu")
        play.tap()
        XCTAssertTrue(app.staticTexts["reader-page-number"].waitForExistence(timeout: 5))
    }

    /// The page being read across the chapters: chapter "Chapter 0N" page P is (N - 1) * 30 + P - 1.
    @MainActor
    private func position(_ number: XCUIElement) -> Int {
        let label = number.label
        let chapter = (number.value as? String).flatMap { Int($0.filter(\.isNumber)) } ?? 0
        let page = label.split(separator: " ").dropFirst().first.flatMap { Int($0) } ?? 0
        XCTAssertTrue(chapter > 0 && page > 0, "Unreadable page number '\(label)' '\(number.value ?? "")'")
        return (chapter - 1) * 30 + page - 1
    }
}
