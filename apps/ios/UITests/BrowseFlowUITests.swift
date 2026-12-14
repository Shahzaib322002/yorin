import XCTest

/// Drives the real app against the live extension repository and source: install Mangahere from Get more in
/// Browse, browse it, open a manga, add it to the library, then check the library. Needs the network,
/// so it is a separate target run by hand, like the live extension tests.
final class BrowseFlowUITests: XCTestCase {
    private var shots: URL? {
        ProcessInfo.processInfo.environment["UITEST_SCREENSHOTS"].map(URL.init(fileURLWithPath:))
    }

    private func snapshot(_ app: XCUIApplication, _ name: String) {
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
        if let shots {
            try? FileManager.default.createDirectory(at: shots, withIntermediateDirectories: true)
            try? app.screenshot().pngRepresentation.write(to: shots.appendingPathComponent("\(name).png"))
        }
    }

    @MainActor
    func testInstallBrowseAndAddToLibrary() {
        let app = XCUIApplication()
        app.launchArguments = ["-uitest-reset"]
        app.launch()

        // Browse opens on the mode's sources; the repository's sources wait under Get more.
        app.tabBars.buttons["Browse"].tap()
        snapshot(app, "01-browse-empty")

        let install = app.buttons["Install"].firstMatch
        XCTAssertTrue(install.waitForExistence(timeout: 30), "The repository index did not load")
        snapshot(app, "02-get-more")
        install.tap()

        // Installed, the source joins the list under its language header.
        let header = app.staticTexts.matching(NSPredicate(format: "label ENDSWITH 'English'")).firstMatch
        XCTAssertTrue(header.waitForExistence(timeout: 60), "Install did not finish")
        let source = app.staticTexts["Mangahere"].firstMatch
        XCTAssertTrue(source.waitForExistence(timeout: 10))
        snapshot(app, "03-browse-sources")
        source.tap()

        let firstCover = app.scrollViews.buttons.firstMatch
        XCTAssertTrue(firstCover.waitForExistence(timeout: 40), "Popular did not load")
        sleep(3)
        snapshot(app, "04-source-popular")
        firstCover.tap()

        let add = app.buttons["Add to library"].firstMatch
        XCTAssertTrue(add.waitForExistence(timeout: 40), "Details did not load")
        _ = app.staticTexts.matching(NSPredicate(format: "label ENDSWITH ' chapters'")).firstMatch
            .waitForExistence(timeout: 40)
        sleep(2)
        snapshot(app, "05-details")
        add.tap()
        XCTAssertTrue(app.buttons["In library"].firstMatch.waitForExistence(timeout: 5))

        // The in-app WebView opens the manga's page on the site.
        app.buttons["WebView"].firstMatch.tap()
        sleep(6)
        snapshot(app, "05a-webview")
        app.navigationBars.buttons.firstMatch.tap()
        XCTAssertTrue(app.buttons["In library"].firstMatch.waitForExistence(timeout: 10))

        // Download the newest chapter from its row and wait for it to finish.
        let download = app.buttons["Download"].firstMatch
        XCTAssertTrue(download.waitForExistence(timeout: 10))
        download.tap()
        XCTAssertTrue(
            app.buttons["Downloaded"].firstMatch.waitForExistence(timeout: 120),
            "The download did not finish"
        )
        snapshot(app, "05b-downloaded")

        // Read: open the first chapter, turn a page with a tap, then open the menu.
        let start = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Start reading'")).firstMatch
        XCTAssertTrue(start.waitForExistence(timeout: 10))
        start.tap()
        sleep(12)
        snapshot(app, "07-reader-page")
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.1, dy: 0.5)).tap()
        sleep(6)
        snapshot(app, "08-reader-next-page")
        app.swipeRight()
        sleep(6)
        snapshot(app, "08b-reader-swiped")
        XCTAssertTrue(
            app.staticTexts["3 / 19"].exists || app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH '3 /'"))
                .firstMatch.exists,
            "A swipe must update the page number"
        )
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        sleep(1)
        snapshot(app, "09-reader-menu")
        app.buttons["Back"].firstMatch.tap()

        app.tabBars.buttons["Recents"].tap()
        sleep(2)
        snapshot(app, "10-recents")
        XCTAssertTrue(app.staticTexts["Onepunch-Man"].firstMatch.exists, "Reading should appear in Recents")

        app.tabBars.buttons["Library"].tap()
        sleep(2)
        snapshot(app, "06-library")
        XCTAssertFalse(app.staticTexts["Your library is empty"].exists)

        // Pull to refresh runs a library update against the real site.
        app.scrollViews.firstMatch.swipeDown()
        let banner = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'Updating library'")).firstMatch
        if banner.waitForExistence(timeout: 5) {
            snapshot(app, "11-library-updating")
            let finished = NSPredicate(format: "exists == false")
            expectation(for: finished, evaluatedWith: banner)
            waitForExpectations(timeout: 90)
        }
        snapshot(app, "12-library-updated")
    }
}
