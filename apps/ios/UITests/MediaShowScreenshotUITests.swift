import XCTest

/// Screenshots of the show page's tabs, its display options and the media library's selection, on the bundled demo
/// source (`-uitest-media`). Runs only when `SHOT_DIR` is set (pass `TEST_RUNNER_SHOT_DIR` to xcodebuild); files are
/// named with `SHOT_PREFIX` (light / dark).
final class MediaShowScreenshotUITests: XCTestCase {
    private var directory: URL?
    private var prefix = ""

    override func setUpWithError() throws {
        continueAfterFailure = false
        let environment = ProcessInfo.processInfo.environment
        guard let path = environment["SHOT_DIR"], !path.isEmpty else {
            throw XCTSkip("Set TEST_RUNNER_SHOT_DIR to take the media screenshots.")
        }
        directory = URL(fileURLWithPath: path)
        prefix = environment["SHOT_PREFIX"] ?? "light"
    }

    @MainActor
    func testShowPageTabsAndOptions() {
        let app = launch(["-uitest-media-detail"])
        XCTAssertTrue(app.buttons["Display options"].waitForExistence(timeout: 40), "The show page didn't open")
        sleep(6)
        allowNotifications()
        shot(app, "show-episodes")
        app.swipeUp(velocity: .slow)
        sleep(1)
        shot(app, "show-episodes-scrolled")
        for tab in ["Cast", "Relations", "Details"] {
            let button = app.buttons[tab].firstMatch
            if button.waitForExistence(timeout: 5) {
                button.tap()
                sleep(2)
                shot(app, "show-\(tab.lowercased())")
            }
        }
        openRelation(app)
        app.buttons["Episodes"].firstMatch.tap()
        sleep(1)
        app.buttons["Display options"].tap()
        sleep(2)
        shot(app, "show-options")
        app.buttons["Grid"].firstMatch.tap()
        sleep(1)
        app.swipeDown(velocity: .fast)
        sleep(2)
        shot(app, "show-grid")
        // Back to the list for the next run.
        app.buttons["Display options"].tap()
        sleep(1)
        app.buttons["List"].firstMatch.tap()
    }

    @MainActor
    func testLibrarySelection() {
        let app = launch(["-uitest-media"])
        let poster = app.descendants(matching: .any)
            .matching(NSPredicate(format: "label BEGINSWITH 'Frieren' AND label CONTAINS 'percent'")).firstMatch
        XCTAssertTrue(poster.waitForExistence(timeout: 40), "The library didn't load")
        sleep(3)
        allowNotifications()
        shot(app, "library")
        app.buttons["Display"].firstMatch.tap()
        sleep(2)
        shot(app, "library-display")
        app.swipeDown(velocity: .fast)
        sleep(2)
        poster.press(forDuration: 1.0)
        sleep(1)
        let other = app.descendants(matching: .any)
            .matching(NSPredicate(format: "label BEGINSWITH 'Orb' AND label CONTAINS 'percent'")).firstMatch
        if other.exists {
            other.tap()
        }
        sleep(1)
        shot(app, "library-selection")
        app.buttons["Categories"].firstMatch.tap()
        sleep(2)
        shot(app, "library-categories")
    }

    /// A relation none of the sources has opens AniList's info page; Back returns to the show.
    @MainActor
    private func openRelation(_ app: XCUIApplication) {
        app.buttons["Relations"].firstMatch.tap()
        sleep(1)
        let relation = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Sequel'")).firstMatch
        guard relation.waitForExistence(timeout: 5) else { return }
        relation.tap()
        XCTAssertTrue(app.staticTexts["Not on your sources yet"].waitForExistence(timeout: 30))
        sleep(4)
        shot(app, "anilist-info")
        app.navigationBars.buttons.firstMatch.tap()
        sleep(2)
    }

    private func launch(_ arguments: [String]) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = arguments + [
            "-onboarding_completed", "YES", "-whats_new_last_seen", "2026-11-yorin",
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
