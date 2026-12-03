import XCTest

/// The long strip under fast flings, offline: the app seeds a local manga of three chapters of
/// thirty tall pages of varied shapes (`-uitest-strip-seed`, debug builds) and opens it in the
/// long strip. Every fling must move the page being read steadily in its direction, by no more
/// than a fling can carry, across chapter transitions too, and the strip must stay put at rest
/// while pages around it load.
final class StripFlingUITests: XCTestCase {
    /// Pages a single fling may move: flings are capped at 2.5 screens and the shortest seeded
    /// page is over half a screen tall.
    private let maxStep = 7

    override func setUp() {
        continueAfterFailure = false
    }

    @MainActor
    func testFlingsMoveSteadily() {
        flingThroughTheStrip(slowPages: false)
    }

    /// Taps on the lower and upper thirds scroll three quarters of a screen (not a page); a long
    /// press opens the page actions.
    @MainActor
    func testTapsScrollAndLongPressOpensPageActions() {
        let app = launch(slowPages: false)
        let number = app.staticTexts["reader-page-number"]
        XCTAssertTrue(number.waitForExistence(timeout: 60), "The reader did not open")
        // The tap zones overlay shows on a first open; any tap hides it.
        sleep(3)
        let window = app.windows.firstMatch
        let next = window.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.9))
        let previous = window.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.1))
        // The first page is 2.75 screens tall: four taps of three quarters reach the second.
        for _ in 0 ..< 4 {
            next.tap()
            sleep(1)
        }
        XCTAssertTrue(number.exists, "A tap on the lower third opened the menu")
        let forward = position(number)
        XCTAssertTrue((1 ... 2).contains(forward), "Four taps went to \(forward)")
        for _ in 0 ..< 4 {
            previous.tap()
            sleep(1)
        }
        XCTAssertEqual(position(number), 0, "Four taps back did not return to the first page")

        window.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).press(forDuration: 1)
        let share = app.buttons["Share page"]
        XCTAssertTrue(share.waitForExistence(timeout: 5), "A long press did not open the page actions")
    }

    @MainActor
    func testFlingsMoveSteadilyWhilePagesLoad() {
        flingThroughTheStrip(slowPages: true)
    }

    @MainActor
    private func flingThroughTheStrip(slowPages: Bool) {
        let app = launch(slowPages: slowPages)
        let number = app.staticTexts["reader-page-number"]
        XCTAssertTrue(number.waitForExistence(timeout: 60), "The reader did not open")
        var last = position(number)
        XCTAssertEqual(last, 0, "The strip should open at the first page")

        // Forward, hard, until the third chapter, crossing both transitions.
        var flings = 0
        while last < 2 * 30 + 10, flings < 90 {
            flings += 1
            fling(app, forward: true, hard: flings.isMultiple(of: 2))
            let now = position(number)
            XCTAssertGreaterThanOrEqual(now, last, "Fling \(flings) forward went back from \(last) to \(now)")
            XCTAssertLessThanOrEqual(now - last, maxStep, "Fling \(flings) forward jumped from \(last) to \(now)")
            if flings.isMultiple(of: 5) {
                assertStaysPut(number, at: now)
            }
            last = now
        }
        XCTAssertGreaterThanOrEqual(last, 2 * 30 + 10, "Did not reach the third chapter in \(flings) flings")

        // And back, into the first chapter again.
        flings = 0
        while last > 20, flings < 90 {
            flings += 1
            fling(app, forward: false, hard: flings.isMultiple(of: 2))
            let now = position(number)
            XCTAssertLessThanOrEqual(now, last, "Fling \(flings) back went forward from \(last) to \(now)")
            XCTAssertLessThanOrEqual(last - now, maxStep, "Fling \(flings) back jumped from \(last) to \(now)")
            if flings.isMultiple(of: 5) {
                assertStaysPut(number, at: now)
            }
            last = now
        }
        XCTAssertLessThanOrEqual(last, 20, "Did not get back to the first chapter in \(flings) flings")
    }

    /// Paged mode: hard swipes turn exactly one page at a time, through a chapter transition,
    /// never snapping back or skipping, also while pages load.
    @MainActor
    func testHardSwipesTurnOnePageAtATime() {
        let app = launch(slowPages: true, paged: true)
        let number = app.staticTexts["reader-page-number"]
        XCTAssertTrue(number.waitForExistence(timeout: 60), "The reader did not open")
        sleep(3)
        var last = position(number)
        let window = app.windows.firstMatch
        let right = window.coordinate(withNormalizedOffset: CGVector(dx: 0.9, dy: 0.5))
        let left = window.coordinate(withNormalizedOffset: CGVector(dx: 0.1, dy: 0.5))
        // Through the end of the first chapter, its transition page and into the second.
        for swipe in 1 ... 34 {
            right.press(forDuration: 0.01, thenDragTo: left, withVelocity: 4000, thenHoldForDuration: 0)
            let now = position(number)
            XCTAssertTrue((last ... last + 1).contains(now), "Swipe \(swipe) went from \(last) to \(now)")
            last = now
        }
        XCTAssertGreaterThanOrEqual(last, 31, "Did not reach the second chapter")
        for swipe in 1 ... 6 {
            left.press(forDuration: 0.01, thenDragTo: right, withVelocity: 4000, thenHoldForDuration: 0)
            let now = position(number)
            XCTAssertTrue((last - 1 ... last).contains(now), "Swipe back \(swipe) went from \(last) to \(now)")
            last = now
        }
    }

    @MainActor
    private func launch(slowPages: Bool, paged: Bool = false) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-uitest-reset", "-uitest-strip-seed"] + (slowPages ? ["-uitest-slow-pages"] : [])
            + (paged ? ["-uitest-paged"] : [])
        app.launch()
        return app
    }

    /// A quick swipe, or a harder one than XCUITest's fastest.
    @MainActor
    private func fling(_ app: XCUIApplication, forward: Bool, hard: Bool) {
        guard hard else {
            if forward {
                app.swipeUp(velocity: .fast)
            } else {
                app.swipeDown(velocity: .fast)
            }
            return
        }
        let window = app.windows.firstMatch
        let low = window.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.8))
        let high = window.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.25))
        let (start, end) = forward ? (low, high) : (high, low)
        start.press(forDuration: 0.01, thenDragTo: end, withVelocity: 4000, thenHoldForDuration: 0)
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

    /// At rest, with pages around still loading, the strip does not move on its own.
    @MainActor
    private func assertStaysPut(_ number: XCUIElement, at position: Int) {
        Thread.sleep(forTimeInterval: 2)
        XCTAssertEqual(self.position(number), position, "The strip moved at rest")
    }
}
