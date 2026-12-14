import XCTest

/// The inline player's full screen button takes taps over its whole 44 pt target, also near its lower edge, where
/// the seek bar starts (`-uitest-player`, debug builds, bundled clips). Also screenshots the library's
/// category header while scrolled (`-uitest-libnav-seed`), into the folder `$HEADER_SHOTS` when set.
final class PlayerFullscreenUITests: XCTestCase {
    private let base = [
        "-whats_new_last_seen", "2026-12-novels", "-onboarding_completed", "YES",
    ]

    override func setUp() {
        continueAfterFailure = false
    }

    @MainActor
    func testFullScreenButtonTapsNearItsLowerEdge() {
        let app = XCUIApplication()
        app.launchArguments = base + ["-media_mode", "manga", "-uitest-player"]
        app.launch()
        let button = app.buttons["Full screen"].firstMatch
        // The controls hide a few seconds after the player opens; a tap on the video brings them back.
        var found = false
        for _ in 0 ..< 10 where !found {
            found = button.waitForExistence(timeout: 3)
            if !found {
                app.windows.firstMatch.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.2)).tap()
            }
        }
        XCTAssertTrue(found, "The player did not open")
        let frame = button.frame
        XCTAssertGreaterThanOrEqual(frame.height, 44)
        XCTAssertGreaterThanOrEqual(frame.width, 44)
        // 3 pt above the bottom edge, off the glyph.
        button.coordinate(withNormalizedOffset: CGVector(dx: 0.1, dy: 0.93)).tap()
        // Full screen turns the window to landscape, where the controls may already have hidden again.
        let window = app.windows.firstMatch
        let landscape = NSPredicate { _, _ in window.frame.width > window.frame.height }
        let turned = XCTNSPredicateExpectation(predicate: landscape, object: nil)
        XCTAssertEqual(XCTWaiter().wait(for: [turned], timeout: 20), .completed, "Full screen did not start")
    }

    /// "Stick" pins the category header under the top bar as glass; "Scroll away" moves it up with the covers.
    @MainActor
    func testLibraryHeaderScreenshots() {
        libraryShots(name: "stick", header: "stick")
        libraryShots(name: "scroll", header: "scrollAway")
    }

    /// Sections shows each category in the chosen display mode (`-pref_display_library_layout`: 0 list, 2 comfortable).
    @MainActor
    func testLibrarySectionsDisplayShots() {
        libraryShots(name: "sections-list", layout: 0)
        libraryShots(name: "sections-comfortable", layout: 2)
    }

    /// The leading edge of the toolbar's first pill on the tab-bar screens, for comparing them (`$HEADER_SHOTS`).
    @MainActor
    func testToolbarAlignmentShots() throws {
        guard let dir = ProcessInfo.processInfo.environment["HEADER_SHOTS"] else { throw XCTSkip("No $HEADER_SHOTS") }
        let app = XCUIApplication()
        app.launchArguments = base + [
            "-media_mode",
            "manga",
            "-uitest-libnav-seed",
            "-uitest-libnav-layout",
            "sections",
        ]
        app.launch()
        sleep(8)
        let tip = app.descendants(matching: .any).matching(identifier: "media.coach").firstMatch
        if tip.exists {
            tip.tap()
        }
        for tab in ["Library", "Recents", "Browse", "Search"] {
            app.tabBars.buttons[tab].tap()
            sleep(2)
            let url = URL(fileURLWithPath: dir).appendingPathComponent("toolbar-\(tab).png")
            try? app.screenshot().pngRepresentation.write(to: url)
            if tab == "Browse" || tab == "Recents" {
                let window = app.windows.firstMatch
                window.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.7))
                    .press(
                        forDuration: 0.05,
                        thenDragTo: window.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.45)),
                        withVelocity: .slow,
                        thenHoldForDuration: 0.2
                    )
                sleep(1)
                let scrolled = URL(fileURLWithPath: dir).appendingPathComponent("toolbar-\(tab)-scrolled.png")
                try? app.screenshot().pngRepresentation.write(to: scrolled)
            }
        }
    }

    @MainActor
    private func libraryShots(name: String, layout: Int? = nil, header: String? = nil) {
        let app = XCUIApplication()
        app
            .launchArguments = base +
            (layout.map { ["-pref_display_library_layout", "<integer>\($0)</integer>"] } ?? []) +
            (header.map { ["-library_category_header", $0] } ?? []) + [
                "-media_mode",
                "manga",
                "-uitest-libnav-seed",
                "-uitest-libnav-layout",
                "sections",
            ]
        app.launch()
        sleep(8)
        // The one-time mode tip covers the screen until it is tapped.
        let tip = app.descendants(matching: .any).matching(identifier: "media.coach").firstMatch
        if tip.exists {
            tip.tap()
        }
        sleep(1)
        let window = app.windows.firstMatch
        func drag(from: CGFloat, to: CGFloat) {
            let start = window.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: from))
            let end = window.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: to))
            start.press(forDuration: 0.05, thenDragTo: end, withVelocity: .slow, thenHoldForDuration: 0.2)
        }
        func shoot(_ label: String) {
            sleep(1)
            let attachment = XCTAttachment(screenshot: app.screenshot())
            attachment.name = "library-\(name)-\(label)"
            attachment.lifetime = .keepAlways
            add(attachment)
            if let dir = ProcessInfo.processInfo.environment["HEADER_SHOTS"] {
                let url = URL(fileURLWithPath: dir).appendingPathComponent("\(name)-\(label).png")
                try? app.screenshot().pngRepresentation.write(to: url)
            }
        }
        shoot("top")
        // Part way: the header moves up with the content.
        drag(from: 0.6, to: 0.4)
        shoot("mid")
        for _ in 0 ..< 3 {
            drag(from: 0.8, to: 0.25)
        }
        shoot("scrolled")
    }
}
