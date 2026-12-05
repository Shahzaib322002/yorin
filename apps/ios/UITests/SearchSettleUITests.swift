import XCTest

/// Screenshots of Search settling before, during and after a search (bursts of frames: a layout that keeps moving
/// shows as differing frames), with results for every section. Runs only when `SHOT_DIR` is set (pass
/// `TEST_RUNNER_SHOT_DIR` to xcodebuild); files are named with `SHOT_PREFIX`.
final class SearchSettleUITests: XCTestCase {
    private var directory: URL?
    private var prefix = ""

    override func setUpWithError() throws {
        continueAfterFailure = false
        let environment = ProcessInfo.processInfo.environment
        guard let path = environment["SHOT_DIR"], !path.isEmpty else {
            throw XCTSkip("Set TEST_RUNNER_SHOT_DIR to take the search screenshots.")
        }
        directory = URL(fileURLWithPath: path)
        prefix = environment["SHOT_PREFIX"] ?? "after"
    }

    @MainActor
    func testSearchSettles() {
        let app = launch(["-uitest-media", "-uitest-search", ""])
        sleep(8)
        allowNotifications()
        sleep(4)
        burst(app, "search-empty")
        let field = app.searchFields.firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 10))
        field.tap()
        field.typeText("Lost")
        sleep(6)
        burst(app, "search-lost")
        let clear = field.buttons.firstMatch
        if clear.exists {
            clear.tap()
        }
        sleep(4)
        burst(app, "search-cleared")
    }

    /// Five screenshots 0.4 s apart: a layout that keeps moving shows as differing frames.
    private func burst(_ app: XCUIApplication, _ name: String) {
        for index in 1 ... 5 {
            shot(app, "\(name)-\(index)")
            usleep(400_000)
        }
    }

    private func launch(_ arguments: [String]) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = arguments + [
            "-onboarding_completed", "YES", "-whats_new_last_seen", "2026-12-mpv",
        ]
        app.launch()
        return app
    }

    private func allowNotifications() {
        let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        let allow = springboard.buttons["Allow"]
        if allow.waitForExistence(timeout: 2) {
            allow.tap()
            sleep(1)
        }
    }

    private func shot(_ app: XCUIApplication, _ name: String) {
        guard let directory else { return }
        let data = app.screenshot().pngRepresentation
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try? data.write(to: directory.appendingPathComponent("\(prefix)-\(name).png"))
    }
}
