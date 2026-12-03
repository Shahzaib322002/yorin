import XCTest

/// Pages in the seeded offline manga (`-uitest-strip-seed`) always fill the screen's width: never
/// shown smaller than their place with black bars beside them, at rest, while scrolling slowly
/// with page edges under the Dynamic Island and the home indicator, or while pages load. The
/// seeded pages are coloured edge to edge, so a page row that is coloured in the middle must
/// be coloured at both edges of the screen too. A page under the Dynamic Island or the home
/// indicator used to shrink inside its cell's safe area, with black above and beside it.
final class StripPageFillUITests: XCTestCase {
    override func setUp() {
        continueAfterFailure = false
    }

    @MainActor
    func testStripPagesFillTheWidth() {
        scrollAndCheck(slowPages: false)
    }

    @MainActor
    func testStripPagesFillTheWidthWhileLoading() {
        scrollAndCheck(slowPages: true)
    }

    @MainActor
    private func scrollAndCheck(slowPages: Bool) {
        let app = XCUIApplication()
        app.launchArguments = ["-uitest-reset", "-uitest-strip-seed"] + (slowPages ? ["-uitest-slow-pages"] : [])
        app.launch()
        let number = app.staticTexts["reader-page-number"]
        XCTAssertTrue(number.waitForExistence(timeout: 60), "The reader did not open")
        // The tap zones overlay shows on a first open and fades.
        sleep(3)
        let window = app.windows.firstMatch
        var checked = 0
        for step in 0 ..< 24 {
            // Slow drags of about a fifth of the screen, so page edges stop all over it.
            let start = window.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.7))
            let end = window.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5 - Double(step % 3) * 0.04))
            start.press(forDuration: 0.05, thenDragTo: end, withVelocity: 300, thenHoldForDuration: 0.3)
            let shot = XCUIScreen.main.screenshot()
            if let problem = Self.letterboxedRow(in: shot.image) {
                let attachment = XCTAttachment(screenshot: shot)
                attachment.lifetime = .keepAlways
                add(attachment)
                XCTFail("Step \(step): a page is narrower than the screen at \(problem)")
                return
            }
            checked += 1
        }
        XCTAssertEqual(checked, 24)
    }

    /// The first screen row (in pixels) where the middle shows a page but an edge does not.
    static func letterboxedRow(in image: UIImage) -> String? {
        guard let cgImage = image.cgImage else { return "an unreadable screenshot" }
        let width = cgImage.width
        let height = cgImage.height
        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        let drawn = pixels.withUnsafeMutableBytes { buffer -> Bool in
            guard let context = CGContext(
                data: buffer.baseAddress,
                width: width,
                height: height,
                bitsPerComponent: 8,
                bytesPerRow: width * 4,
                space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            ) else { return false }
            context.draw(cgImage, in: CGRect(x: 0, y: 0, width: width, height: height))
            return true
        }
        guard drawn else { return "an unreadable screenshot" }
        // Anything but the reader's black: the seeded pages are coloured edge to edge (dark when
        // the colours are inverted), and the bands across them are only a little darker.
        func isPage(_ x: Int, _ y: Int) -> Bool {
            let index = (y * width + x) * 4
            return max(pixels[index], pixels[index + 1], pixels[index + 2]) > 10
        }
        // Clear of the page number at the bottom.
        let bottom = height - height / 8
        let edge = max(2, width / 200)
        // A page row is coloured across: a loading page's spinner and number are only in the middle.
        for y in stride(from: 0, to: bottom, by: 3)
            where isPage(width / 4, y) && isPage(width / 2, y) && isPage(width * 3 / 4, y) {
            if !isPage(edge, y) || !isPage(width - 1 - edge, y) {
                return "y \(y) of \(height)"
            }
        }
        return nil
    }
}
