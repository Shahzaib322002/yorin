import CoreGraphics
import Foundation
import Testing
@testable import Tachiyomi

struct ZoomMathTests {
    private let viewport = CGSize(width: 400, height: 800)

    @Test func scaleTypesSizeAPortraitPage() {
        let page = CGSize(width: 1000, height: 1500)
        func size(_ type: PageScaleType) -> CGSize {
            ZoomMath.baseSize(pixels: page, viewport: viewport, scaleType: type, displayScale: 2)
        }
        #expect(size(.fitScreen) == CGSize(width: 400, height: 600))
        #expect(size(.fitWidth) == CGSize(width: 400, height: 600))
        #expect(size(.fitHeight).height == 800)
        #expect(size(.stretch) == viewport)
        #expect(size(.original) == CGSize(width: 500, height: 750))
        // Smart fit: a portrait page fits the width.
        #expect(size(.smartFit) == size(.fitWidth))
    }

    @Test func smartFitFitsASpreadToTheHeight() {
        let spread = CGSize(width: 2000, height: 1400)
        let size = ZoomMath.baseSize(pixels: spread, viewport: viewport, scaleType: .smartFit, displayScale: 3)
        #expect(size.height == 800)
        #expect(size.width > viewport.width)
        let fit = ZoomMath.baseSize(pixels: spread, viewport: viewport, scaleType: .fitScreen, displayScale: 3)
        #expect(fit.width == 400)
    }

    @Test func pagesWiderThanTheScreenOpenAtTheZoomStart() {
        let content = CGSize(width: 1000, height: 800)
        #expect(ZoomMath.startOffset(content: content, viewport: viewport, start: .left) == .zero)
        #expect(ZoomMath.startOffset(content: content, viewport: viewport, start: .right) == CGPoint(x: 600, y: 0))
        #expect(ZoomMath.startOffset(content: content, viewport: viewport, start: .center) == CGPoint(x: 300, y: 0))
    }

    @Test func smallerPagesAreCentred() {
        let content = CGSize(width: 400, height: 600)
        #expect(ZoomMath.startOffset(content: content, viewport: viewport, start: .right) == CGPoint(x: 0, y: -100))
        let insets = ZoomMath.centeringInsets(content: CGSize(width: 200, height: 900), viewport: viewport)
        #expect(insets.horizontal == 100)
        #expect(insets.vertical == 0)
    }

    @Test func automaticZoomStartFollowsTheReadingDirection() {
        #expect(ZoomStart.automatic.resolved(for: .leftToRight) == .left)
        #expect(ZoomStart.automatic.resolved(for: .rightToLeft) == .right)
        #expect(ZoomStart.automatic.resolved(for: .vertical) == .center)
        #expect(ZoomStart.right.resolved(for: .leftToRight) == .right)
    }

    @Test func doubleTapCentresTheTapAtTwiceTheSize() {
        let rect = ZoomMath.zoomRect(around: CGPoint(x: 100, y: 300), viewport: viewport, scale: 2)
        #expect(rect == CGRect(x: 0, y: 100, width: 200, height: 400))
        #expect(rect.midX == 100)
        #expect(rect.midY == 300)
    }

    @Test func panningMovesAScreenAndStopsAtTheEdge() {
        #expect(ZoomMath.panOffset(current: 0, viewport: 400, range: 0 ... 600, forward: true) == 400)
        #expect(ZoomMath.panOffset(current: 400, viewport: 400, range: 0 ... 600, forward: true) == 600)
        #expect(ZoomMath.panOffset(current: 300, viewport: 400, range: 0 ... 600, forward: false) == 0)
    }

    @Test func stripOverscrollMovesTheZoomFrame() {
        // Pulled 50 strip points past the top at 2×: the zoom frame moves 100 points up.
        let top = ZoomMath.handoff(inner: -50, innerRange: 0 ... 5000, outer: 300, outerMax: 800, scale: 2)
        #expect(top.inner == 0)
        #expect(top.outer == 200)
        // Only as far as the frame can go; the rest stays as overscroll.
        let limited = ZoomMath.handoff(inner: -50, innerRange: 0 ... 5000, outer: 40, outerMax: 800, scale: 2)
        #expect(limited.outer == 0)
        #expect(limited.inner == -30)
        let bottom = ZoomMath.handoff(inner: 5020, innerRange: 0 ... 5000, outer: 700, outerMax: 800, scale: 2)
        #expect(bottom.outer == 740)
        #expect(bottom.inner == 5000)
        // Inside the strip nothing changes.
        let inside = ZoomMath.handoff(inner: 10, innerRange: 0 ... 5000, outer: 300, outerMax: 800, scale: 2)
        #expect(inside.inner == 10)
        #expect(inside.outer == 300)
    }

    @Test func tapScrollIsShorterWhenZoomed() {
        #expect(StripScrolling.tapTarget(offset: 0, viewport: 800, content: 5000, forward: true, zoom: 2) == 300)
        #expect(StripScrolling.tapTarget(offset: 0, viewport: 800, content: 5000, forward: true, zoom: 1) == 600)
    }
}

struct BorderCropTests {
    /// A `width` × `height` page of `margin` with a dark block at `content`.
    private func page(width: Int, height: Int, margin: UInt8, content: CGRect, ink: UInt8 = 90) -> [UInt8] {
        var pixels = [UInt8](repeating: margin, count: width * height)
        for y in Int(content.minY) ..< Int(content.maxY) {
            for x in Int(content.minX) ..< Int(content.maxX) {
                pixels[y * width + x] = ink
            }
        }
        return pixels
    }

    @Test func findsWhiteMargins() {
        let content = CGRect(x: 10, y: 20, width: 70, height: 50)
        let gray = page(width: 100, height: 100, margin: 255, content: content)
        #expect(BorderCrop.contentRect(gray: gray, width: 100, height: 100) == content)
    }

    @Test func findsBlackMargins() {
        let content = CGRect(x: 5, y: 5, width: 80, height: 90)
        let gray = page(width: 100, height: 100, margin: 0, content: content, ink: 200)
        #expect(BorderCrop.contentRect(gray: gray, width: 100, height: 100) == content)
    }

    @Test func ignoresSpecksInTheMargin() {
        let content = CGRect(x: 10, y: 10, width: 80, height: 80)
        var gray = page(width: 100, height: 100, margin: 255, content: content)
        gray[2 * 100 + 50] = 0
        #expect(BorderCrop.contentRect(gray: gray, width: 100, height: 100) == content)
    }

    @Test func leavesFullBleedAndBlankPagesAlone() {
        let full = page(width: 50, height: 50, margin: 255, content: CGRect(x: 0, y: 0, width: 50, height: 50))
        #expect(BorderCrop.contentRect(gray: full, width: 50, height: 50) == nil)
        let blank = [UInt8](repeating: 255, count: 2500)
        #expect(BorderCrop.contentRect(gray: blank, width: 50, height: 50) == nil)
        // A coloured (mid-grey) edge is art, not a margin.
        let grey = page(width: 50, height: 50, margin: 128, content: CGRect(x: 10, y: 10, width: 30, height: 30))
        #expect(BorderCrop.contentRect(gray: grey, width: 50, height: 50) == nil)
    }
}

struct SeriesReaderFlagsTests {
    @Test func readsJ2KFlags() {
        // J2K's -1 means never set.
        #expect(SeriesReaderFlags(viewerFlags: -1) == SeriesReaderFlags())
        #expect(!SeriesReaderFlags(viewerFlags: 0).isCustomized)
        let webtoonLandscape = SeriesReaderFlags(viewerFlags: 4 | 3 << 3)
        #expect(webtoonLandscape.readingMode == .webtoon)
        #expect(webtoonLandscape.scaleType == nil)
        #expect(webtoonLandscape.cropBorders == nil)
    }

    @Test func roundTripsWithOrientation() {
        let flags = SeriesReaderFlags(
            readingMode: .leftToRight,
            scaleType: .smartFit,
            zoomStart: .right,
            cropBorders: false,
            orientation: .lockedPortrait
        )
        let orientation = 4 << 3
        let encoded = flags.applied(to: 1 << 3 | 2)
        #expect(SeriesReaderFlags(viewerFlags: encoded) == flags)
        // J2K's own fields read as J2K reads them.
        #expect(encoded & ReadingMode.mask == ReadingMode.leftToRight.rawValue)
        #expect(encoded & (7 << 3) == orientation)
        #expect(ReadingMode.effective(viewerFlags: encoded, default: .webtoon) == .leftToRight)
        #expect(encoded > 0)
    }

    @Test func clearingCanKeepTheOrientation() {
        let set = SeriesReaderFlags(
            readingMode: .vertical,
            scaleType: .fitWidth,
            zoomStart: .center,
            cropBorders: true,
            orientation: .portrait
        )
        .applied(to: 0)
        // The quick settings' "For this series" off keeps the rotation, as J2K's separate picker.
        let kept = SeriesReaderFlags(orientation: SeriesReaderFlags(viewerFlags: set).orientation)
        #expect(kept.applied(to: set) == 2 << 3)
        #expect(SeriesReaderFlags().applied(to: set) == 0)
        #expect(SeriesReaderFlags().applied(to: -1) == 0)
    }

    @Test @MainActor func seriesSettingsWinOverDefaults() throws {
        let suite = "reader-settings-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let settings = ReaderSettings(defaults: defaults)
        #expect(settings.scaleType == .fitScreen)
        #expect(settings.doubleTapZoom)
        settings.cropBordersWebtoon = true
        settings.scaleType = .fitWidth
        #expect(ReaderSettings(defaults: defaults).scaleType == .fitWidth)

        let none = settings.display(for: SeriesReaderFlags(), mode: .rightToLeft)
        #expect(none == ReaderDisplay(scaleType: .fitWidth, zoomStart: .right, cropBorders: false))
        #expect(settings.display(for: SeriesReaderFlags(), mode: .webtoon).cropBorders)
        let own = SeriesReaderFlags(scaleType: .original, zoomStart: .center, cropBorders: false)
        #expect(settings.display(for: own, mode: .webtoon) == ReaderDisplay(
            scaleType: .original,
            zoomStart: .center,
            cropBorders: false
        ))
    }

    @Test func filterValuesFollowJ2K() {
        #expect(ReaderSettings.dimming(brightness: 20) == 0)
        #expect(abs(ReaderSettings.dimming(brightness: -50) - 128 / 255) < 0.001)
        let argb = Int(Int32(bitPattern: 0x80FF_8000))
        #expect(ReaderSettings.argb(ReaderSettings.color(argb: argb)) == argb)
    }
}
