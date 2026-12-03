import CoreGraphics
import Foundation
import MangaCore
import Testing
import UIKit
@testable import Tachiyomi

struct PageDownsampleTests {
    /// An iPhone 17 Pro's long strip: 402 points at 3×, no side padding.
    private let strip = PageDecodeTarget(width: 1206)

    @Test func tallPagesAreSizedByTheirWidth() throws {
        // A 2400 × 16000 webtoon page decodes 1.5 × 1206 = 1809 wide: the longer side (its height)
        // is scaled to keep the shape, so the width lands on the target.
        #expect(PageDownsample.decodedWidth(source: CGSize(width: 2400, height: 16000), target: strip) == 1809)
        let maxPixelSize = try #require(PageDownsample.maxPixelSize(
            source: CGSize(width: 2400, height: 16000),
            target: strip
        ))
        #expect(maxPixelSize == 12060)
        #expect(CGFloat(maxPixelSize) * 2400 / 16000 >= 1809)
        // A wide page's longer side is its width.
        #expect(PageDownsample.maxPixelSize(source: CGSize(width: 4000, height: 1000), target: strip) == 1809)
    }

    @Test func pagesAreNeverUpscaled() {
        #expect(PageDownsample.decodedWidth(source: CGSize(width: 1600, height: 20000), target: strip) == nil)
        #expect(PageDownsample.maxPixelSize(source: CGSize(width: 800, height: 12000), target: strip) == nil)
        #expect(PageDownsample.maxPixelSize(source: CGSize(width: 1809, height: 5000), target: strip) == nil)
        #expect(PageDownsample.maxPixelSize(source: CGSize(width: 2400, height: 16000), target: nil) == nil)
        #expect(PageDownsample.maxPixelSize(source: .zero, target: strip) == nil)
    }

    @Test func pagedPagesCoverFittingToTheHeight() {
        let screen = PageDecodeTarget(width: 1206, height: 2622)
        // A tall page fits the width.
        #expect(PageDownsample.decodedWidth(source: CGSize(width: 4000, height: 40000), target: screen) == 1809)
        // A page wider than the screen's shape is shown wider when fitted to the height.
        #expect(PageDownsample.decodedWidth(source: CGSize(width: 4000, height: 6000), target: screen) == 2622)
        #expect(PageDownsample.decodedWidth(source: CGSize(width: 3000, height: 2000), target: screen) == nil)
    }

    @Test func targetsFollowTheStripAndTheScreen() {
        #expect(PageDownsample.stripTarget(viewWidth: 402, sidePadding: 0, displayScale: 3)
            == PageDecodeTarget(width: 1206))
        // 10% each side: 40 points off both.
        #expect(PageDownsample.stripTarget(viewWidth: 402, sidePadding: 0.1, displayScale: 3)
            == PageDecodeTarget(width: 966))
        #expect(PageDownsample.stripTarget(viewWidth: 0, sidePadding: 0, displayScale: 3) == nil)
        #expect(PageDownsample.pagedTarget(viewSize: CGSize(width: 402, height: 874), displayScale: 3)
            == PageDecodeTarget(width: 1206, height: 2622))
        #expect(PageDownsample.pagedTarget(viewSize: .zero, displayScale: 3) == nil)
    }

    @Test func cropRectsScaleToTheDecodedImage() {
        let rect = CGRect(x: 100, y: 200, width: 2200, height: 15000)
        #expect(PageDownsample.scaledRect(
            rect,
            from: CGSize(width: 2400, height: 16000),
            to: CGSize(width: 1200, height: 8000)
        ) == CGRect(x: 50, y: 100, width: 1100, height: 7500))
        // Rounded out to whole pixels, kept inside the image.
        let scaled = PageDownsample.scaledRect(
            CGRect(x: 1, y: 1, width: 2399, height: 15999),
            from: CGSize(width: 2400, height: 16000),
            to: CGSize(width: 1809, height: 12060)
        )
        #expect(scaled == CGRect(x: 0, y: 0, width: 1809, height: 12060))
        // And back, to the page's own pixels.
        #expect(PageDownsample.scaledRect(
            CGRect(x: 50, y: 100, width: 1100, height: 7500),
            from: CGSize(width: 1200, height: 8000),
            to: CGSize(width: 2400, height: 16000)
        ) == rect)
    }

    @Test func pagesAreDecodedAgainOnlyWhenTheTargetGrowsNotably() {
        let page = CGSize(width: 2400, height: 16000)
        // The same or a smaller target: kept.
        #expect(!PageDownsample.needsRedecode(source: page, decodedWidth: 1809, target: strip))
        #expect(!PageDownsample.needsRedecode(
            source: page,
            decodedWidth: 1809,
            target: PageDecodeTarget(width: 966)
        ))
        // A little wider (within 15%): kept.
        #expect(!PageDownsample.needsRedecode(
            source: page,
            decodedWidth: 1809,
            target: PageDecodeTarget(width: 1290)
        ))
        // Landscape: decoded again, at most at the page's own width.
        #expect(PageDownsample.needsRedecode(source: page, decodedWidth: 1809, target: PageDecodeTarget(width: 2622)))
        // Shown at its own size.
        #expect(PageDownsample.needsRedecode(source: page, decodedWidth: 1809, target: nil))
        // Already whole.
        #expect(!PageDownsample.needsRedecode(source: page, decodedWidth: 2400, target: nil))
    }

    @Test func theBudgetFreesTheFarthestPagesOutsideThePreloadWindow() {
        let megabyte = 1 << 20
        let pages = [
            (distance: 0, bytes: 100 * megabyte),
            (6, 100 * megabyte),
            (14, 100 * megabyte),
            (10, 100 * megabyte),
            (2, 100 * megabyte),
        ]
        // Within the budget: nothing.
        #expect(PageMemoryBudget.pagesToFree(pages, keep: 6, limit: 600 * megabyte).isEmpty)
        // Over it: the farthest first, until it fits.
        #expect(PageMemoryBudget.pagesToFree(pages, keep: 6, limit: 350 * megabyte) == [2, 3])
        // The preload window is never freed, even over the budget.
        #expect(PageMemoryBudget.pagesToFree(pages, keep: 6, limit: 100 * megabyte) == [2, 3])
        #expect(PageMemoryBudget.limit(physicalMemory: 6 << 30) == 512 * megabyte)
        #expect(PageMemoryBudget.limit(physicalMemory: 3 << 30) == 3 * 1024 * megabyte / 10)
        #expect(PageMemoryBudget.limit(physicalMemory: 1 << 30) == 160 * megabyte)
    }

    @Test func enhanceJudgesThePageByItsOwnWidth() {
        // Decoded narrower than the screen, but the page itself is wider: not a low resolution scan.
        #expect(PageEnhance.parameters(imagePixelWidth: 1000, displayPixelWidth: 1206, sourcePixelWidth: 2400) == nil)
        // A low resolution scan, decoded as is: enhanced.
        #expect(PageEnhance.parameters(imagePixelWidth: 800, displayPixelWidth: 1206, sourcePixelWidth: 800) != nil)
    }
}

/// Decoding real image data, and screenshots reading pages at full resolution.
@MainActor
struct PageDecodingTests {
    private static func jpeg(width: Int, height: Int) -> Data {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let size = CGSize(width: width, height: height)
        return UIGraphicsImageRenderer(size: size, format: format).jpegData(withCompressionQuality: 0.8) { context in
            UIColor.white.setFill()
            context.fill(CGRect(origin: .zero, size: size))
            // Black margins of a tenth on each side, for crop borders.
            UIColor.black.setFill()
            context.fill(CGRect(x: 0, y: 0, width: width / 10, height: height))
            context.fill(CGRect(x: width - width / 10, y: 0, width: width / 10, height: height))
            UIColor.systemTeal.setFill()
            context.fill(CGRect(x: width / 10, y: 0, width: width * 8 / 10, height: height))
        }
    }

    @Test func decodesDownsampledByWidthAndWholeWithoutATarget() throws {
        let data = Self.jpeg(width: 2000, height: 12000)
        let small = try #require(PageDecoder.decode(data, target: PageDecodeTarget(width: 400)))
        #expect(small.originalSize == CGSize(width: 2000, height: 12000))
        #expect(small.decodedSize.width == 600)
        #expect(abs(small.decodedSize.height - 3600) <= 1)
        #expect(small.downsampled)
        let whole = try #require(PageDecoder.decode(data, target: nil))
        #expect(whole.decodedSize == CGSize(width: 2000, height: 12000))
        #expect(!whole.downsampled)
        // Never upscaled.
        let wide = try #require(PageDecoder.decode(data, target: PageDecodeTarget(width: 3000)))
        #expect(wide.decodedSize == CGSize(width: 2000, height: 12000))
        #expect(PageDecoder.pixelSize(of: data) == CGSize(width: 2000, height: 12000))
    }

    /// JPEGs decode as big-endian XRGB, which Core Animation would convert on the main thread
    /// while scrolling (Weeb Central's 900×16000 pages): pages come out in its own format.
    @Test func decodedPagesAreInTheFormatCoreAnimationDrawsAsIs() throws {
        let data = Self.jpeg(width: 900, height: 4000)
        for target in [nil, PageDecodeTarget(width: 400), PageDecodeTarget(width: 3000)] {
            let page = try #require(PageDecoder.decode(data, target: target))
            #expect(PageDecoder.drawsNatively(page.image))
        }
        let space = try #require(CGColorSpace(name: CGColorSpace.sRGB))
        let bigEndian = try #require(CGContext(
            data: nil, width: 4, height: 4, bitsPerComponent: 8, bytesPerRow: 0, space: space,
            bitmapInfo: CGImageAlphaInfo.noneSkipFirst.rawValue
        )?.makeImage())
        #expect(!PageDecoder.drawsNatively(bigEndian))
    }

    @Test func screenshotsAndExportsReadThePageAtFullResolution() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appendingPathComponent("001.jpg")
        let data = Self.jpeg(width: 2400, height: 3000)
        try data.write(to: file)

        let page = ReaderPage(chapterID: 1, page: Page(index: 0), localURL: file)
        page.decodeTarget = PageDecodeTarget(width: 400)
        await page.load(from: nil)
        #expect(page.state == .ready)
        // Shown downsampled, sized and planned by the page's own pixels.
        #expect(page.image?.cgImage?.width == 600)
        #expect(page.pixelSize == CGSize(width: 2400, height: 3000))
        #expect(page.decodeScale == 4)
        #expect(page.isDownsampled)
        // Crop borders: measured on the small image, kept in the page's pixels, cropped to scale.
        let content = try #require(page.contentRect)
        #expect(abs(content.minX - 240) <= 12 && abs(content.width - 1920) <= 24)
        let cropped = try #require(page.displayImage(cropped: true)?.cgImage)
        #expect(abs(cropped.width - 480) <= 6)

        // Share, save, screenshots: the whole page, read again.
        let full = try #require(await page.fullImage(from: nil))
        #expect(full.size.width * full.scale == 2400)
        #expect(full.size.height * full.scale == 3000)
        // The shown image stays the small one.
        #expect(page.image?.cgImage?.width == 600)
        // "Set as cover": the file itself.
        #expect(await page.imageData(from: nil) == data)
        // A stitched screenshot of the page is as wide as the stitcher allows, not the shown width.
        let shot = try #require(await ReaderShot.stitch(
            pages: [page],
            selection: StripSelection(
                top: StripAnchor(page: 0, fraction: 0),
                bottom: StripAnchor(page: 0, fraction: 1)
            ),
            source: nil
        ))
        #expect(shot.image.size.width * shot.image.scale == StitchPlan.maxWidth)
    }
}
