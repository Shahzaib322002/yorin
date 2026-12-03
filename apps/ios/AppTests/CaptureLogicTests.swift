import CoreGraphics
import Foundation
import MangaCore
import MangaData
import Testing
import UIKit
@testable import Tachiyomi

struct StripLayoutTests {
    private let layout = StripLayout(heights: [100, 200, 50])

    @Test func anchorsAndOffsetsRoundTrip() {
        #expect(layout.totalHeight == 350)
        #expect(layout.anchor(at: 0) == StripAnchor(page: 0, fraction: 0))
        #expect(layout.anchor(at: 150) == StripAnchor(page: 1, fraction: 0.25))
        #expect(layout.anchor(at: 325) == StripAnchor(page: 2, fraction: 0.5))
        #expect(layout.y(of: StripAnchor(page: 1, fraction: 0.25)) == 150)
        #expect(layout.y(of: StripAnchor(page: 2, fraction: 1)) == 350)
    }

    @Test func anchorsAreClampedToTheStrip() {
        #expect(layout.anchor(at: -40) == StripAnchor(page: 0, fraction: 0))
        #expect(layout.anchor(at: 9999) == StripAnchor(page: 2, fraction: 1))
    }

    @Test func gapsBelongToTheNextPage() {
        let gapped = StripLayout(heights: [100, 100], gap: 12)
        #expect(gapped.totalHeight == 212)
        #expect(gapped.top(of: 1) == 112)
        #expect(gapped.anchor(at: 105) == StripAnchor(page: 1, fraction: 0))
        #expect(gapped.anchor(at: 162) == StripAnchor(page: 1, fraction: 0.5))
    }

    @Test func selectionsAreOrderedAndKeepAMinimumHeight() {
        let selection = layout.selection(from: 300, to: 120)
        #expect(selection.top == StripAnchor(page: 1, fraction: 0.1))
        #expect(selection.bottom == StripAnchor(page: 2, fraction: 0))
        let thin = layout.selection(from: 340, to: 345, minHeight: 40)
        #expect(layout.range(of: thin) == 310 ... 350)
    }

    @Test func selectionPagesAndSpans() {
        let selection = StripSelection(
            top: StripAnchor(page: 0, fraction: 0.5),
            bottom: StripAnchor(page: 2, fraction: 0)
        )
        // Ending right at page 2's top does not take page 2.
        #expect(selection.pages == 0 ... 1)
        #expect(selection.span(of: 0) == 0.5 ... 1)
        #expect(selection.span(of: 1) == 0 ... 1)
        let inside = StripSelection(
            top: StripAnchor(page: 1, fraction: 0.2),
            bottom: StripAnchor(page: 1, fraction: 0.6)
        )
        #expect(inside.pages == 1 ... 1)
        #expect(inside.span(of: 1) == 0.2 ... 0.6)
    }

    @Test func visibleSelectionFollowsTheCurrentItem() {
        // The current page (index 1) starts 50 points above the screen; the screen is 120 tall.
        let selection = ReaderCapture.visibleSelection(current: 1, frameTop: -50, viewport: 120, layout: layout)
        #expect(selection.top == StripAnchor(page: 1, fraction: 0.25))
        #expect(selection.bottom == StripAnchor(page: 1, fraction: 0.85))
    }
}

struct StitchPlanTests {
    @Test func pagesAreScaledToTheWidestPageCappedAt1440() throws {
        let selection = StripSelection(
            top: StripAnchor(page: 0, fraction: 0.5),
            bottom: StripAnchor(page: 1, fraction: 0.5)
        )
        let plan = try #require(StitchPlan.make(
            selection: selection,
            pixelSizes: [CGSize(width: 2880, height: 4000), CGSize(width: 1440, height: 1000)]
        ))
        #expect(plan.width == 1440)
        #expect(plan.slices.count == 2)
        // The bottom half of the 2880 wide page, halved.
        #expect(plan.slices[0].crop == CGRect(x: 0, y: 2000, width: 2880, height: 2000))
        #expect(plan.slices[0].destination == CGRect(x: 0, y: 0, width: 1440, height: 1000))
        // The top half of the second page, at its own scale.
        #expect(plan.slices[1].crop == CGRect(x: 0, y: 0, width: 1440, height: 500))
        #expect(plan.slices[1].destination == CGRect(x: 0, y: 1000, width: 1440, height: 500))
        #expect(plan.height == 1500)
        #expect(!plan.truncated)
    }

    @Test func narrowPagesAreNotEnlarged() throws {
        let selection = StripSelection(
            top: StripAnchor(page: 0, fraction: 0),
            bottom: StripAnchor(page: 1, fraction: 1)
        )
        let plan = try #require(StitchPlan.make(
            selection: selection,
            pixelSizes: [CGSize(width: 720, height: 1000), CGSize(width: 360, height: 500)]
        ))
        #expect(plan.width == 720)
        #expect(plan.slices[1].destination == CGRect(x: 0, y: 1000, width: 720, height: 1000))
        #expect(plan.height == 2000)
    }

    @Test func tallSelectionsStopAtTheMaximumHeight() throws {
        let selection = StripSelection(
            top: StripAnchor(page: 0, fraction: 0),
            bottom: StripAnchor(page: 2, fraction: 1)
        )
        let size = CGSize(width: 800, height: 1000)
        let plan = try #require(StitchPlan.make(
            selection: selection,
            pixelSizes: [size, size, size],
            maxWidth: 800,
            maxHeight: 1500
        ))
        #expect(plan.height == 1500)
        #expect(plan.slices.count == 2)
        #expect(plan.slices[1].crop.height == 500)
        #expect(plan.truncatedAt == StripAnchor(page: 1, fraction: 0.5))
    }

    @Test func pagesWithoutASizeAreLeftOut() throws {
        let selection = StripSelection(
            top: StripAnchor(page: 0, fraction: 0),
            bottom: StripAnchor(page: 1, fraction: 1)
        )
        let plan = try #require(StitchPlan.make(
            selection: selection,
            pixelSizes: [nil, CGSize(width: 100, height: 100)]
        ))
        #expect(plan.slices.map(\.page) == [1])
        #expect(StitchPlan.make(selection: selection, pixelSizes: [nil, nil]) == nil)
    }

    @Test @MainActor func stitchingDrawsEachCropInPlace() async throws {
        func solid(_ color: UIColor, _ size: CGSize) -> UIImage {
            let format = UIGraphicsImageRendererFormat()
            format.scale = 1
            return UIGraphicsImageRenderer(size: size, format: format).image { context in
                color.setFill()
                context.fill(CGRect(origin: .zero, size: size))
                // The top half white, to check which half lands where.
                UIColor.white.setFill()
                context.fill(CGRect(x: 0, y: 0, width: size.width, height: size.height / 2))
            }
        }
        let images = [solid(.red, CGSize(width: 20, height: 40)), solid(.blue, CGSize(width: 10, height: 20))]
        let selection = StripSelection(
            top: StripAnchor(page: 0, fraction: 0.5),
            bottom: StripAnchor(page: 1, fraction: 1)
        )
        let plan = try #require(StitchPlan.make(selection: selection, pixelSizes: images.map(\.size)))
        let image = try #require(await ImageStitcher.render(plan) { images[$0] })
        #expect(image.size == CGSize(width: 20, height: 60))
        let cgImage = try #require(image.cgImage)
        let data = try #require(cgImage.dataProvider?.data as Data?)
        func pixel(_ x: Int, _ y: Int) -> [UInt8] {
            let offset = y * cgImage.bytesPerRow + x * 4
            // BGRA.
            return [data[offset + 2], data[offset + 1], data[offset]]
        }
        #expect(pixel(10, 5) == [255, 0, 0]) // The red page's bottom half.
        #expect(pixel(10, 30) == [255, 255, 255]) // The blue page's white top half, doubled.
        #expect(pixel(10, 55) == [0, 0, 255])
    }

    @Test func autoscrollOnlyNearTheEdges() {
        #expect(LongCaptureView.autoscrollSpeed(fingerY: 400, viewport: 800) == 0)
        #expect(LongCaptureView.autoscrollSpeed(fingerY: 0, viewport: 800) == -22)
        #expect(LongCaptureView.autoscrollSpeed(fingerY: 800, viewport: 800) == 22)
        #expect(LongCaptureView.autoscrollSpeed(fingerY: 700, viewport: 800) == 11)
    }
}

struct ShareCardLogicTests {
    @Test func excerptsCutAtAWord() {
        #expect(ShareCardContent.excerpt("Short text", limit: 50) == "Short text")
        #expect(ShareCardContent.excerpt("One two three four", limit: 12) == "One two…")
        #expect(ShareCardContent.excerpt("Line one.\n\n  Line   two.", limit: 100) == "Line one. Line two.")
    }

    @Test func genresAreTrimmedAndUnique() {
        #expect(ShareCardContent.genres([" Action", "action", "", "Drama ", "Comedy"]) == ["Action", "Drama", "Comedy"])
    }

    @Test func latestChapterIsTheNewestInSourceOrder() {
        let chapters = (0 ..< 3).map { order in
            ChapterRecord(mangaID: 1, chapter: SChapter(url: "/\(order)", name: "Ch. \(3 - order)"), sourceOrder: order)
        }
        #expect(ShareCardContent.latest(chapters.reversed())?.name == "Ch. 3")
        #expect(ShareCardContent.latest([]) == nil)
    }

    @Test func contentFromAManga() {
        var manga = MangaRecord(source: 1, manga: SManga(url: "/m", title: "Blue Period"))
        manga.author = "  "
        manga.artist = "Tsubasa Yamaguchi"
        manga.status = MangaStatus.ongoing.rawValue
        manga.description = "An art\n\nstudent."
        let content = ShareCardContent(manga: manga, chapters: [], sourceName: "MangaDex", language: "en")
        #expect(content.author == "Tsubasa Yamaguchi")
        #expect(content.status == .ongoing)
        #expect(content.description == "An art student.")
        #expect(content.language == "English")
        #expect(content.linkText == "Blue Period")
        let local = ShareCardContent(manga: manga, chapters: [], sourceName: "Local source", language: "other")
        #expect(local.language == nil)
    }

    @Test func fileNamesAreSafe() {
        #expect(ImageExport.fileName("Re:Zero / Part 2?", suffix: "Poster") == "Re Zero Part 2 - Poster")
        #expect(ImageExport.fileName("  ", suffix: "") == Brand.name)
        #expect(ImageExport.fileName(String(repeating: "a", count: 100), suffix: "").count == 60)
    }

    @Test func pageLabels() {
        #expect(ShotInfo.pagesLabel(first: 5, last: 5, total: 40) == "Page 5 of 40")
        #expect(ShotInfo.pagesLabel(first: 5, last: 7, total: 40) == "Pages 5–7 of 40")
        #expect(ShotInfo.pagesLabel(first: 1, last: 1, total: 0) == "Page 1")
    }

    @Test func formatsRenderAt1080PixelsWide() {
        #expect(ShareCardFormat.post.pixelSize == CGSize(width: 1080, height: 1350))
        #expect(ShareCardFormat.story.pixelSize == CGSize(width: 1080, height: 1920))
    }
}
