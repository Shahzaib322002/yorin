import XCTest

/// The long strip's chapter hand-off and sleep timer, offline on the seeded manga
/// (`-uitest-strip-seed`, debug builds), opened near the end of its first chapter
/// (`-uitest-strip-near-end`) with a page gap.
final class StripHandoffUITests: XCTestCase {
    override func setUp() {
        continueAfterFailure = false
    }

    /// Scrolling on past the end of a chapter shows the slim transition card saying what comes
    /// next, and carries straight on into the next chapter without a tap.
    @MainActor
    func testScrollingCarriesOnIntoTheNextChapter() {
        let app = XCUIApplication()
        app.launchArguments = [
            "-uitest-reset", "-uitest-strip-seed", "-uitest-strip-near-end", "-reader_webtoon_page_gap", "8",
        ]
        app.launch()
        let number = app.staticTexts["reader-page-number"]
        XCTAssertTrue(number.waitForExistence(timeout: 60), "The reader did not open")
        sleep(3)
        let card = app.descendants(matching: .any)["strip-transition"]
        var swipes = 0
        while !card.exists, swipes < 30 {
            swipes += 1
            app.swipeUp(velocity: .slow)
        }
        XCTAssertTrue(card.exists, "No transition card after \(swipes) swipes")
        // The card's cell may be laid out just below the screen; bring it into view.
        while !card.isHittable, swipes < 40 {
            swipes += 1
            app.swipeUp(velocity: .slow)
        }
        let window = app.windows.firstMatch
        window.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.75)).press(
            forDuration: 0.05,
            thenDragTo: window.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.45)),
            withVelocity: 300,
            thenHoldForDuration: 0.3
        )
        let next = app.staticTexts.containing(NSPredicate(format: "label BEGINSWITH 'Next: Ch 2'")).firstMatch
        XCTAssertTrue(next.waitForExistence(timeout: 10), "The card does not name the next chapter")
        XCTAssertTrue(next.label.contains("30 pages"), "The card has no page count: \(next.label)")
        let shot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        shot.name = "transition card"
        shot.lifetime = .keepAlways
        add(shot)
        // On into the next chapter, without tapping anything.
        for _ in 0 ..< 4 {
            app.swipeUp(velocity: .slow)
        }
        XCTAssertEqual(number.value as? String, "Chapter 02", "Scrolling did not carry on into chapter 2")
    }

    /// The sleep timer (shortened to seconds for the test) dims the reader with "Still reading?",
    /// which goes away when tapped.
    @MainActor
    func testSleepTimerAsksWhetherStillReading() {
        let app = XCUIApplication()
        app.launchArguments = ["-uitest-reset", "-uitest-strip-seed", "-uitest-sleep-timer"]
        app.launch()
        XCTAssertTrue(app.staticTexts["reader-page-number"].waitForExistence(timeout: 60), "The reader did not open")
        let resume = app.buttons["sleep-resume"]
        XCTAssertTrue(resume.waitForExistence(timeout: 20), "The sleep timer did not fire")
        let shot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        shot.name = "still reading"
        shot.lifetime = .keepAlways
        add(shot)
        resume.tap()
        XCTAssertTrue(resume.waitForNonExistence(timeout: 5), "Still reading? did not go away")
    }
}
