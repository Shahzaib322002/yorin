import CoreGraphics
import Foundation
import MangaData
import Testing
@testable import Tachiyomi

struct StripScrollingTests {
    @Test func tapScrollsThreeQuartersOfTheScreen() {
        #expect(StripScrolling.tapTarget(offset: 100, viewport: 800, content: 5000, forward: true) == 700)
        #expect(StripScrolling.tapTarget(offset: 1000, viewport: 800, content: 5000, forward: false) == 400)
    }

    @Test func tapScrollStaysInsideTheContent() {
        #expect(StripScrolling.tapTarget(offset: 100, viewport: 800, content: 5000, forward: false) == 0)
        #expect(StripScrolling.tapTarget(offset: 4000, viewport: 800, content: 5000, forward: true) == 4200)
        #expect(StripScrolling.tapTarget(offset: 0, viewport: 800, content: 500, forward: true) == 0)
    }

    @Test func flingIsCappedToAFewScreens() {
        let target = StripScrolling.flingTarget(offset: 0, proposed: 20000, viewport: 800, transitions: [])
        #expect(target == 800 * StripScrolling.maxFlingScreens)
        let back = StripScrolling.flingTarget(offset: 10000, proposed: 0, viewport: 800, transitions: [])
        #expect(back == 10000 - 800 * StripScrolling.maxFlingScreens)
        // Short flings are left alone.
        #expect(StripScrolling.flingTarget(offset: 0, proposed: 500, viewport: 800, transitions: []) == 500)
    }

    @Test func flingStopsBeforeATransitionBelowTheScreen() {
        // The transition's top lands on the screen's bottom edge.
        let target = StripScrolling.flingTarget(
            offset: 0,
            proposed: 1900,
            viewport: 800,
            transitions: [1200 ... 1600]
        )
        #expect(target == 400)
    }

    @Test func flingFromAVisibleTransitionStopsAtTheNextChapter() {
        let target = StripScrolling.flingTarget(
            offset: 600,
            proposed: 2600,
            viewport: 800,
            transitions: [1200 ... 1600, 9000 ... 9400]
        )
        #expect(target == 1600)
    }

    @Test func flingBackStopsAtTheChapterStart() {
        let target = StripScrolling.flingTarget(
            offset: 2400,
            proposed: 600,
            viewport: 800,
            transitions: [1200 ... 1600]
        )
        #expect(target == 1600)
    }

    @Test func flingNeverReverses() {
        // Sitting exactly where a forward fling would stop: the next fling may cross.
        let target = StripScrolling.flingTarget(offset: 400, proposed: 900, viewport: 800, transitions: [1200 ... 1600])
        #expect(target == 900)
    }
}

struct StripViewerLayoutTests {
    private let spans = StripScrolling.spans(heights: [1000, 400, 1600, 420, 800], gap: 0)

    @Test func spansFollowOneAnother() {
        #expect(spans == [0 ... 1000, 1000 ... 1400, 1400 ... 3000, 3000 ... 3420, 3420 ... 4220])
        let gapped = StripScrolling.spans(heights: [100, 200], gap: 12)
        #expect(gapped == [0 ... 100, 112 ... 312])
    }

    @Test func pagesKeepAPlaceholderHeightUntilTheirShapeIsKnown() {
        #expect(StripScrolling.pageHeight(aspectRatio: nil, width: 400, placeholder: 800) == 800)
        #expect(StripScrolling.pageHeight(aspectRatio: 0.5, width: 400, placeholder: 800) == 800)
        #expect(StripScrolling.pageHeight(aspectRatio: 0.25, width: 400, placeholder: 800) == 1600)
    }

    /// A page's image always spans its place's full width from the top: never fitted inside a
    /// place that is shorter (a placeholder, rounding) with black bars beside it.
    @Test func pageImagesFillTheWidthFromTheTop() {
        // The place at the image's shape: exactly the place.
        let exact = StripScrolling.imageFrame(aspectRatio: 0.25, in: CGSize(width: 400, height: 1600))
        #expect(exact == CGRect(x: 0, y: 0, width: 400, height: 1600))
        // A screen high placeholder for a tall page: full width, the rest clipped below.
        let tall = StripScrolling.imageFrame(aspectRatio: 400.0 / 6000, in: CGSize(width: 430, height: 932))
        #expect(tall.width == 430 && tall.minX == 0 && tall.minY == 0)
        #expect(abs(tall.height - 6450) < 0.001)
        // A place rounded half a point short still gets the full width.
        let rounded = StripScrolling.imageFrame(aspectRatio: 0.7, in: CGSize(width: 430, height: 614))
        #expect(rounded.width == 430 && abs(rounded.height - 430 / 0.7) < 0.001)
        // A wide spread in a taller place sits at the top, full width.
        let wide = StripScrolling.imageFrame(aspectRatio: 2, in: CGSize(width: 400, height: 800))
        #expect(wide == CGRect(x: 0, y: 0, width: 400, height: 200))
        // No usable shape: the place itself.
        for ratio in [nil, 0, -1, CGFloat.infinity] as [CGFloat?] {
            #expect(StripScrolling.imageFrame(aspectRatio: ratio, in: CGSize(width: 400, height: 800)) ==
                CGRect(x: 0, y: 0, width: 400, height: 800))
        }
    }

    @Test func theCurrentItemCrossesTheUpperThird() {
        // The line is at offset + 300 for a 900 tall screen.
        #expect(StripScrolling.currentIndex(offset: 0, viewport: 900, spans: spans) == 0)
        #expect(StripScrolling.currentIndex(offset: 800, viewport: 900, spans: spans) == 1)
        #expect(StripScrolling.currentIndex(offset: 1200, viewport: 900, spans: spans) == 2)
        #expect(StripScrolling.currentIndex(offset: 9000, viewport: 900, spans: spans) == 4)
        #expect(StripScrolling.currentIndex(offset: 0, viewport: 900, spans: []) == nil)
        // In a gap, the next item.
        let gapped = StripScrolling.spans(heights: [100, 200], gap: 12)
        #expect(StripScrolling.index(at: 105, in: gapped) == 1)
    }

    @Test func aPageLoadingAboveTheScreenDoesNotMoveWhatIsRead() {
        // Reading item 2 from 1200: item 1 is above the screen, item 2 starts on it.
        let anchor = StripScrolling.anchor(offset: 1200, viewport: 900, spans: spans)
        #expect(anchor?.index == 2)
        #expect(anchor?.distance == 200)
        // Item 1's image arrives, 600 taller than its placeholder.
        let grown = StripScrolling.spans(heights: [1000, 1000, 1600, 420, 800], gap: 0)
        let offset = anchor.flatMap { StripScrolling.compensatedOffset(anchor: $0, spans: grown) }
        #expect(offset == 1800)
        // Item 2's top is where it was on screen.
        #expect(grown[2].lowerBound - (offset ?? 0) == 200)
    }

    @Test func aPageGrowingBelowTheScreenLeavesItAlone() {
        let anchor = StripScrolling.anchor(offset: 1200, viewport: 900, spans: spans)
        let grown = StripScrolling.spans(heights: [1000, 400, 1600, 2000, 800], gap: 0)
        #expect(anchor.flatMap { StripScrolling.compensatedOffset(anchor: $0, spans: grown) } == 1200)
    }

    @Test func aPagePartlyAboveTheScreenGrowsUpwards() {
        // Item 2 covers the top of the screen and item 3 starts on it: item 3 stays put.
        let anchor = StripScrolling.anchor(offset: 2500, viewport: 900, spans: spans)
        #expect(anchor?.index == 3)
        let grown = StripScrolling.spans(heights: [1000, 400, 2000, 420, 800], gap: 0)
        #expect(anchor.flatMap { StripScrolling.compensatedOffset(anchor: $0, spans: grown) } == 2900)
    }

    @Test func aPageFillingTheScreenKeepsItsTop() {
        // Only item 2 is on screen, from 300 into it.
        let anchor = StripScrolling.anchor(offset: 1700, viewport: 900, spans: spans)
        #expect(anchor?.index == 2)
        #expect(anchor?.distance == -300)
        let grown = StripScrolling.spans(heights: [1000, 400, 3000, 420, 800], gap: 0)
        #expect(anchor.flatMap { StripScrolling.compensatedOffset(anchor: $0, spans: grown) } == 1700)
    }

    @Test func flingsStopAtTransitionsWhereTheyAreNow() {
        // The transition (item 3) was laid out at 3000; pages above it loading moved it to 3600.
        let grown = StripScrolling.spans(heights: [1000, 1000, 1600, 420, 800], gap: 0)
        let transition = grown[3]
        let target = StripScrolling.flingTarget(offset: 1200, proposed: 3400, viewport: 900, transitions: [transition])
        // Its top lands on the screen's bottom edge, not where the stale span would have put it.
        #expect(target == 2700)
    }

    @Test func jumpsPutTheItemAtTheTopInsideTheContent() {
        #expect(StripScrolling.jumpOffset(to: 2, spans: spans, viewport: 900) == 1400)
        #expect(StripScrolling.jumpOffset(to: 4, spans: spans, viewport: 900) == 3320)
        #expect(StripScrolling.jumpOffset(to: 9, spans: spans, viewport: 900) == 0)
    }
}

struct MarqueeTests {
    @Test func fittingTextDoesNotMove() {
        #expect(Marquee.offset(elapsed: 10, textWidth: 100, containerWidth: 200) == 0)
    }

    @Test func restsThenScrollsThenRepeats() {
        #expect(Marquee.offset(elapsed: 1, textWidth: 300, containerWidth: 200) == 0)
        let moving = Marquee.offset(elapsed: Marquee.pause + 1, textWidth: 300, containerWidth: 200)
        #expect(abs(moving + Marquee.speed) < 0.001)
        let cycle = Marquee.pause + Double((300 + Marquee.gap) / Marquee.speed)
        #expect(Marquee.offset(elapsed: cycle + 0.5, textWidth: 300, containerWidth: 200) == 0)
    }
}

struct TapZonesOverlayTests {
    @Test func overlayFlipsZonesWithInversion() {
        let plain = TapNavigation.rightAndLeft.overlayRegions(inversion: [], mode: .leftToRight)
        #expect(plain.map(\.step) == [-1, 1])
        #expect(plain[0].rect.minX == 0)
        let flipped = TapNavigation.rightAndLeft.overlayRegions(inversion: .horizontal, mode: .leftToRight)
        #expect(abs(flipped[0].rect.minX - 0.67) < 0.0001)
        #expect(flipped[1].rect.minX == 0)
    }

    @Test func leftMeansNextInRightToLeft() {
        let regions = TapNavigation.rightAndLeft.overlayRegions(inversion: [], mode: .rightToLeft)
        #expect(regions.map(\.step) == [1, -1])
    }

    @Test func verticalSliderMapsTouchesToPages() {
        let height: CGFloat = 400
        #expect(VerticalPageSlider.page(at: 0, height: height, count: 20) == 0)
        #expect(VerticalPageSlider.page(at: height, height: height, count: 20) == 19)
        #expect(VerticalPageSlider.page(at: height / 2, height: height, count: 21) == 10)
        #expect(VerticalPageSlider.page(at: 200, height: height, count: 1) == 0)
        let middle = VerticalPageSlider.position(of: 10, height: height, count: 21)
        #expect(abs(middle - height / 2) < 0.001)
    }
}

struct ReaderChapterTests {
    @Test func chapterWebURLsResolveAgainstTheSite() {
        #expect(ReaderModel.webURL(chapterURL: "/c/1", baseURL: "https://site.test")?.absoluteString
            == "https://site.test/c/1")
        #expect(ReaderModel.webURL(chapterURL: "c/1", baseURL: "https://site.test/")?.absoluteString
            == "https://site.test/c/1")
        #expect(ReaderModel.webURL(chapterURL: "https://other.test/c/1", baseURL: nil)?.absoluteString
            == "https://other.test/c/1")
        #expect(ReaderModel.webURL(chapterURL: "/c/1", baseURL: nil) == nil)
    }

    @Test func syncMessageNamesTrackerAndChapter() {
        let ok = TrackSyncResult(tracker: .aniList, chapter: 144, error: nil)
        #expect(TrackSyncResult.message(for: [ok]) == "Synced to AniList · ch 144")
        let half = TrackSyncResult(tracker: .aniList, chapter: 12.5, error: nil)
        #expect(TrackSyncResult.message(for: [half]) == "Synced to AniList · ch 12.5")
        let failed = TrackSyncResult(tracker: .aniList, chapter: 144, error: "offline")
        #expect(TrackSyncResult.message(for: [failed]) == "Couldn't sync to AniList")
        #expect(TrackSyncResult.message(for: []) == nil)
    }
}
