import XCTest

/// The card detail screen, offline on the demo cards (`-friends-demo`, debug builds): scrolled
/// down to the details under the carousel, the page must stay there while the centred card
/// tilts (`-cards-fake-tilt`, the simulator has no Core Motion) and the carousel's full images
/// arrive late (`-cards-slow-images`, like a slow network), and not jump back to the top.
final class CardDetailScrollUITests: XCTestCase {
    override func setUp() {
        continueAfterFailure = false
    }

    @MainActor
    func testScrolledDetailsStayPut() {
        let app = XCUIApplication()
        app.launchArguments = [
            "-whats_new_last_seen", "2026-11-reading-and-sync", "-onboarding_completed", "YES",
            "-friends-demo", "-friends-open", "-cards-open", "card",
            "-cards-fake-tilt", "-cards-slow-images", "4",
        ]
        app.launch()
        let share = app.buttons["Share"].firstMatch
        XCTAssertTrue(share.waitForExistence(timeout: 60), "The card detail did not open")
        let window = app.windows.firstMatch
        let top = share.frame.minY

        // Drag up from the caption under the carousel (clear of the tab bar), slowly so it
        // doesn't fling, before the full images are in.
        let start = window.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.76))
        let end = window.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.3))
        start.press(forDuration: 0.05, thenDragTo: end, withVelocity: .slow, thenHoldForDuration: 0.2)
        sleep(1)
        let scrolled = share.frame.minY
        XCTAssertLessThan(scrolled, top - 100, "The drag did not scroll the details up")

        // Still there while the images land and the card tilts.
        for second in 1 ... 8 {
            sleep(1)
            XCTAssertEqual(share.frame.minY, scrolled, accuracy: 2, "The page jumped back after \(second) s")
        }
    }

    /// The Shiori Cards hub on a league-sized album (`-cards-many`: mostly legacy 2:3 AI cards,
    /// pending and failed frames, two owners) under "Everyone", with thumbnails landing late:
    /// every drag moves the page down and it never jumps back.
    @MainActor
    func testHubScrollsSteadily() {
        let app = XCUIApplication()
        app.launchArguments = [
            "-whats_new_last_seen", "2026-11-reading-and-sync", "-onboarding_completed", "YES",
            "-friends-demo", "-friends-open", "-cards-open", "hub",
            "-cards-many", "36", "-cards-slow-images", "3",
        ]
        app.launch()
        let everyone = app.buttons["Everyone"].firstMatch
        XCTAssertTrue(everyone.waitForExistence(timeout: 60), "The cards hub did not open")
        everyone.tap()
        // The intro's first line is above the grid (not lazy): its position is the scroll offset.
        let marker = app.staticTexts["Make a card"].firstMatch
        XCTAssertTrue(marker.waitForExistence(timeout: 10))
        let window = app.windows.firstMatch
        let from = window.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.75))
        var positions: [Int] = [Int(marker.frame.minY)]

        // Slow drags, then flings, while thumbnails land and my cards' renders upload (each one
        // used to change the album and throw the page back by about a row). After each, the page
        // only ever moves on down, never back up.
        for (index, velocity) in [XCUIGestureVelocity.slow, .slow, .slow, .fast, .fast, .fast].enumerated() {
            let to = window.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: velocity == .slow ? 0.55 : 0.35))
            from.press(forDuration: 0.05, thenDragTo: to, withVelocity: velocity, thenHoldForDuration: 0.1)
            let before = positions[positions.count - 1]
            var lowest = Int(marker.frame.minY)
            for _ in 0 ..< 10 {
                usleep(300_000)
                let now = Int(marker.frame.minY)
                XCTAssertLessThanOrEqual(
                    now,
                    lowest + 2,
                    "After drag \(index + 1) the page jumped back: \(positions) \(now)"
                )
                lowest = min(lowest, now)
            }
            XCTAssertLessThan(lowest, before - 20, "Drag \(index + 1) didn't move the page down")
            positions.append(lowest)
        }
        print("CARDSCROLL hub: \(positions.map(String.init).joined(separator: " "))")
    }
}
