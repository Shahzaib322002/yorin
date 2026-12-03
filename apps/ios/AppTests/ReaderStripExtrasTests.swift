import CoreGraphics
import Foundation
import Testing
import UIKit
@testable import Tachiyomi

struct StripSlicingTests {
    @Test func shortPagesStayWhole() {
        #expect(StripSlicing.slices(pageHeight: 2000, viewport: 900) == [0 ... 2000])
        // Right at the threshold: still whole.
        #expect(StripSlicing.slices(pageHeight: 900 * StripSlicing.threshold, viewport: 900).count == 1)
        #expect(StripSlicing.slices(pageHeight: 5000, viewport: 0) == [0 ... 5000])
    }

    @Test func tallPagesAreCutIntoScreenSizedBandsThatMeet() {
        let bands = StripSlicing.slices(pageHeight: 6451, viewport: 932)
        #expect(bands.count == 7)
        #expect(bands.first?.lowerBound == 0)
        #expect(bands.last?.upperBound == 6451)
        for (above, below) in zip(bands, bands.dropFirst()) {
            // No gap, no overlap.
            #expect(above.upperBound == below.lowerBound)
        }
        for band in bands {
            // Whole points, about a screen tall, none taller.
            #expect(band.lowerBound == band.lowerBound.rounded())
            #expect(band.upperBound - band.lowerBound <= 932)
            #expect(band.upperBound - band.lowerBound > 900)
        }
    }

    @Test func pixelRowsCoverTheImageOnce() {
        let pageHeight: CGFloat = 6451
        let bands = StripSlicing.slices(pageHeight: pageHeight, viewport: 932)
        let rows = bands.map { StripSlicing.pixelRows(of: $0, pageHeight: pageHeight, pixelHeight: 6000) }
        #expect(rows.first?.lowerBound == 0)
        #expect(rows.last?.upperBound == 6000)
        for (above, below) in zip(rows, rows.dropFirst()) {
            #expect(above.upperBound == below.lowerBound)
        }
        #expect(rows.reduce(0) { $0 + $1.count } == 6000)
    }

    @Test func pixelRowsOfAnEmptyImageAreEmpty() {
        #expect(StripSlicing.pixelRows(of: 0 ... 100, pageHeight: 0, pixelHeight: 100).isEmpty)
        #expect(StripSlicing.pixelRows(of: 0 ... 100, pageHeight: 100, pixelHeight: 0).isEmpty)
    }

    @Test func piecesKeepTheGapBetweenPagesOnly() {
        // A short page, a very tall one, a transition: gap 8.
        let spans = StripScrolling.spans(heights: [1000, 4000, 176], gap: 8)
        let pieces = StripSlicing.pieces(spans: spans, sliceable: [true, true, false], viewport: 1000)
        #expect(pieces.map(\.item) == [0, 1, 1, 1, 1, 2])
        #expect(pieces.first?.span == 0 ... 1000)
        let tall = pieces.filter { $0.item == 1 }
        #expect(tall.first?.span.lowerBound == 1008)
        #expect(tall.last?.span.upperBound == 5008)
        #expect(tall.allSatisfy { $0.sliceCount == 4 })
        for (above, below) in zip(tall, tall.dropFirst()) {
            #expect(above.span.upperBound == below.span.lowerBound)
        }
        #expect(pieces.last?.span == 5016 ... 5192)
    }

    @Test func pagesOfUnknownShapeAreNotSliced() {
        let spans = StripScrolling.spans(heights: [5000], gap: 0)
        #expect(StripSlicing.pieces(spans: spans, sliceable: [false], viewport: 1000).count == 1)
    }

    @MainActor
    @Test func cropTakesTheBandsRows() throws {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let image = UIGraphicsImageRenderer(size: CGSize(width: 10, height: 400), format: format).image { context in
            UIColor.red.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 10, height: 400))
        }
        let piece = try #require(StripBand.crop(image, band: 100 ... 200, pageHeight: 400))
        #expect(piece.cgImage?.height == 100)
        #expect(piece.cgImage?.width == 10)
    }
}

struct StripWidthTests {
    @Test func widePaddingAppliesOnPadsAndInLandscape() {
        let portrait = CGSize(width: 430, height: 932)
        let landscape = CGSize(width: 932, height: 430)
        #expect(StripWidth.sidePadding(phone: 5, wide: 20, size: portrait, pad: false) == 5)
        #expect(StripWidth.sidePadding(phone: 5, wide: 20, size: landscape, pad: false) == 20)
        #expect(StripWidth.sidePadding(phone: 5, wide: 20, size: portrait, pad: true) == 20)
        // -1 follows the phone's padding.
        #expect(StripWidth.sidePadding(phone: 5, wide: -1, size: landscape, pad: true) == 5)
    }

    @Test func settingsAreClamped() {
        #expect(StripWidth.clampedGap(-3) == 0)
        #expect(StripWidth.clampedGap(100) == 24)
        #expect(StripWidth.clampedWidePadding(-7) == -1)
        #expect(StripWidth.clampedWidePadding(80) == 35)
        #expect(StripWidth.gapTitle(0) == "None")
        #expect(StripWidth.widePaddingTitle(-1) == "Same as side padding")
    }
}

struct ChapterHandoffTests {
    @Test func nextLineSaysWhatComesNext() {
        #expect(ChapterHandoff.nextLine(next: "Ch 41", availability: .downloaded, pages: 64)
            == "Next: Ch 41 · Downloaded · 64 pages")
        #expect(ChapterHandoff.nextLine(next: "Ch 41", availability: .online, pages: nil)
            == "Next: Ch 41 · Not downloaded")
        #expect(ChapterHandoff.nextLine(next: "Ch 41", availability: .online, pages: 1)
            == "Next: Ch 41 · Not downloaded · 1 page")
        #expect(ChapterHandoff.nextLine(next: "Ch 2", availability: .onDevice, pages: 30)
            == "Next: Ch 2 · On device · 30 pages")
        #expect(ChapterHandoff.nextLine(next: nil, availability: .downloaded, pages: 10) == "No next chapter")
    }

    @Test func shortNamesUseTheChapterNumber() {
        #expect(ChapterHandoff.shortName(number: 41, name: "Chapter 41: The End") == "Ch 41")
        #expect(ChapterHandoff.shortName(number: 41.5, name: "Extra") == "Ch 41.5")
        #expect(ChapterHandoff.shortName(number: -1, name: "Oneshot") == "Oneshot")
        #expect(ChapterHandoff.finishedLine("Ch 40") == "Finished Ch 40")
    }
}

struct SleepTimerTests {
    private let start = Date(timeIntervalSince1970: 1_000_000)

    @Test func offByDefault() {
        let state = SleepTimerState()
        #expect(!state.isOn)
        #expect(state.remaining(at: start) == nil)
        #expect(!state.isDue(at: start.addingTimeInterval(99999)))
        #expect(state.status(at: start) == "Off")
    }

    @Test func firesOnceAtTheDeadline() {
        var state = SleepTimerState()
        state.set(minutes: 15, now: start)
        #expect(state.remaining(at: start) == 900)
        #expect(state.status(at: start.addingTimeInterval(60)) == "14 min left")
        #expect(state.status(at: start.addingTimeInterval(870)) == "Less than a minute left")
        let early = state.fire(at: start.addingTimeInterval(899))
        #expect(!early)
        let due = state.fire(at: start.addingTimeInterval(900))
        #expect(due)
        #expect(state.fired)
        #expect(state.remaining(at: start) == nil)
        // Only once.
        let again = state.fire(at: start.addingTimeInterval(2000))
        #expect(!again)
    }

    @Test func resumingStartsTheSameTimerAgain() {
        var state = SleepTimerState()
        state.set(minutes: 30, now: start)
        _ = state.fire(at: start.addingTimeInterval(1800))
        let later = start.addingTimeInterval(2000)
        state.resume(at: later)
        #expect(!state.fired)
        #expect(state.minutes == 30)
        #expect(state.remaining(at: later) == 1800)
    }

    @Test func turningOffClearsIt() {
        var state = SleepTimerState()
        state.set(minutes: 45, now: start)
        state.turnOff()
        #expect(!state.isOn)
        #expect(state.deadline == nil)
        state.set(minutes: 60, now: start)
        state.set(minutes: 0, now: start)
        #expect(!state.isOn)
        #expect(SleepTimerState.choices == [0, 15, 30, 45, 60])
    }
}

struct ReaderPanelLayoutTests {
    @Test func widthIsKeptWithinItsLimits() {
        // A landscape 13" iPad: 420 at most.
        #expect(ReaderPanelLayout.clampedWidth(600, total: 1366) == 420)
        #expect(ReaderPanelLayout.clampedWidth(100, total: 1366) == 260)
        #expect(ReaderPanelLayout.clampedWidth(333.4, total: 1366) == 333)
        // A portrait 11" iPad (834): the pages keep 55%, so 375 at most.
        #expect(ReaderPanelLayout.widest(total: 834) == 375)
        #expect(ReaderPanelLayout.clampedWidth(420, total: 834) == 375)
    }

    @Test func narrowWindowsHaveNoPanel() {
        // Split View: 0.45 of 507 is 228, less than the panel's narrowest.
        #expect(!ReaderPanelLayout.fits(total: 507))
        #expect(ReaderPanelLayout.fits(total: 600))
        #expect(!ReaderPanelLayout.shows(enabled: true, pad: true, open: true, total: 507))
    }

    @Test func panelNeedsTheSettingAnIPadAndOpen() {
        #expect(ReaderPanelLayout.shows(enabled: true, pad: true, open: true, total: 1024))
        #expect(!ReaderPanelLayout.shows(enabled: false, pad: true, open: true, total: 1024))
        #expect(!ReaderPanelLayout.shows(enabled: true, pad: false, open: true, total: 1024))
        #expect(!ReaderPanelLayout.shows(enabled: true, pad: true, open: false, total: 1024))
        #expect(ReaderPanelLayout.available(enabled: true, pad: true, total: 1024))
        #expect(!ReaderPanelLayout.available(enabled: true, pad: false, total: 1024))
    }
}

struct ReaderKeyActionTests {
    @Test func keysMapToReaderActions() {
        #expect(ReaderKeyAction.action(for: " ", rightToLeft: false) == .step(1))
        #expect(ReaderKeyAction.action(for: " ", shift: true, rightToLeft: false) == .step(-1))
        #expect(ReaderKeyAction.action(for: UIKeyCommand.inputDownArrow, rightToLeft: false) == .step(1))
        #expect(ReaderKeyAction.action(for: UIKeyCommand.inputUpArrow, rightToLeft: false) == .step(-1))
        #expect(ReaderKeyAction.action(for: UIKeyCommand.inputPageDown, rightToLeft: false) == .step(1))
        #expect(ReaderKeyAction.action(for: "]", rightToLeft: false) == .chapter(1))
        #expect(ReaderKeyAction.action(for: "[", rightToLeft: false) == .chapter(-1))
        #expect(ReaderKeyAction.action(for: UIKeyCommand.inputEscape, rightToLeft: false) == .close)
        #expect(ReaderKeyAction.action(for: "x", rightToLeft: false) == nil)
    }

    @Test func sideArrowsFollowTheReadingDirection() {
        #expect(ReaderKeyAction.action(for: UIKeyCommand.inputRightArrow, rightToLeft: false) == .step(1))
        #expect(ReaderKeyAction.action(for: UIKeyCommand.inputRightArrow, rightToLeft: true) == .step(-1))
        #expect(ReaderKeyAction.action(for: UIKeyCommand.inputLeftArrow, rightToLeft: true) == .step(1))
    }
}
