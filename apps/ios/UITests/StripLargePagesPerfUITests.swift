import XCTest

/// Frame pacing of the long strip over very large webtoon pages (`-uitest-huge-pages`: 1600 ×
/// 20000 and 2400 × 16000 pixel JPEGs, seeded offline in debug builds). Each iteration flings
/// up once and measures the drag and the deceleration with the system's scroll signposts (hitch
/// time ratio, frame rate) and, as those need a device, the app's own frame monitor
/// (`StripFrameMonitor`, written to the app's caches). Not a pass/fail check: it reports
/// numbers to compare changes by.
final class StripLargePagesPerfUITests: XCTestCase {
    override func setUp() {
        continueAfterFailure = false
    }

    @MainActor
    func testScrollingVeryLargePages() {
        let app = XCUIApplication()
        app.launchArguments = ["-uitest-reset", "-uitest-strip-seed", "-uitest-huge-pages", "-uitest-frame-stats"]
        app.launch()
        let number = app.staticTexts["reader-page-number"]
        XCTAssertTrue(number.waitForExistence(timeout: 120), "The reader did not open")
        // The tap zones overlay shows on a first open and fades; the first pages load meanwhile.
        sleep(5)
        let window = app.windows.firstMatch
        let options = XCTMeasureOptions()
        options.invocationOptions = [.manuallyStop]
        options.iterationCount = 8
        measure(
            metrics: [XCTOSSignpostMetric.scrollDraggingMetric, XCTOSSignpostMetric.scrollDecelerationMetric],
            options: options
        ) {
            let start = window.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.8))
            let end = window.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.2))
            start.press(forDuration: 0.02, thenDragTo: end, withVelocity: 2500, thenHoldForDuration: 0)
            // The fling decelerates for a second or so.
            sleep(2)
            stopMeasuring()
        }
    }

    /// A long chapter of manhwa pages (`-uitest-many-pages`: 112 pages 800 pixels wide, in the
    /// library, opened over its series page), flung through steadily as when reading, with
    /// pages arriving as it goes: the frame monitor's numbers are read from the app's caches.
    @MainActor
    func testScrollingManyPages() {
        let app = XCUIApplication()
        app.launchArguments = ["-uitest-reset", "-uitest-strip-seed", "-uitest-many-pages", "-uitest-frame-stats"]
        app.launch()
        let number = app.staticTexts["reader-page-number"]
        XCTAssertTrue(number.waitForExistence(timeout: 120), "The reader did not open")
        sleep(4)
        let window = app.windows.firstMatch
        for _ in 0 ..< 24 {
            let start = window.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.8))
            let end = window.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.3))
            start.press(forDuration: 0.02, thenDragTo: end, withVelocity: 1500, thenHoldForDuration: 0)
            usleep(900_000)
        }
        sleep(2)
    }
}
