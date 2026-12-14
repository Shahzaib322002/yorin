import Testing
@testable import MangaCore

@Suite("ReaderStripLayout and ReaderPageTurn")
struct ReaderStripLayoutTests {
    @Test("Right to left turns forward with Left and back with Right")
    func rightToLeft() {
        #expect(ReaderPageTurn.step(.left, flow: .rightToLeft) == 1)
        #expect(ReaderPageTurn.step(.right, flow: .rightToLeft) == -1)
        #expect(ReaderPageTurn.step(.up, flow: .rightToLeft) == 0)
    }

    @Test("Left to right turns forward with Right")
    func leftToRight() {
        #expect(ReaderPageTurn.step(.right, flow: .leftToRight) == 1)
        #expect(ReaderPageTurn.step(.left, flow: .leftToRight) == -1)
        #expect(ReaderPageTurn.step(.down, flow: .leftToRight) == 0)
    }

    @Test("Vertical turns with Down and Up")
    func vertical() {
        #expect(ReaderPageTurn.step(.down, flow: .vertical) == 1)
        #expect(ReaderPageTurn.step(.up, flow: .vertical) == -1)
        #expect(ReaderPageTurn.step(.left, flow: .vertical) == 0)
    }

    @Test("Unknown pages are guessed tall until one is known")
    func guess() {
        let layout = ReaderStripLayout(width: 1000, viewHeight: 1000, pageCount: 3)
        #expect(layout.height(of: 0) == 2000)
        #expect(layout.totalHeight == 6000)
        var known = layout
        _ = known.setAspect(0.25, at: 1, keeping: 0)
        // The unknown ones now take the average of what is known.
        #expect(known.height(of: 1) == 4000)
        #expect(known.height(of: 0) == 4000)
    }

    @Test("The offset is clamped to the strip")
    func clamp() {
        var layout = ReaderStripLayout(width: 1000, viewHeight: 1000, pageCount: 2)
        _ = layout.setAspect(0.5, at: 0, keeping: 0)
        _ = layout.setAspect(0.5, at: 1, keeping: 0)
        #expect(layout.clamp(-50) == 0)
        #expect(layout.clamp(99999) == 3000)
        #expect(layout.isAtEnd(3000))
        #expect(!layout.isAtEnd(2000))
    }

    @Test("A press scrolls 60 percent of the window")
    func scroll() {
        var layout = ReaderStripLayout(width: 1000, viewHeight: 1000, pageCount: 2)
        _ = layout.setAspect(0.5, at: 0, keeping: 0)
        _ = layout.setAspect(0.5, at: 1, keeping: 0)
        #expect(layout.scrolled(from: 0, forward: true) == 600)
        #expect(layout.scrolled(from: 600, forward: false) == 0)
        #expect(layout.scrolled(from: 0, forward: false) == 0)
    }

    @Test("The page in the middle of the window is the current one")
    func current() {
        var layout = ReaderStripLayout(width: 1000, viewHeight: 1000, pageCount: 3)
        for index in 0 ..< 3 {
            _ = layout.setAspect(0.5, at: index, keeping: 0)
        }
        // Pages are 2000 tall: 0..<2000, 2000..<4000, 4000..<6000.
        #expect(layout.pageIndex(at: 0) == 0)
        #expect(layout.pageIndex(at: 1600) == 1)
        #expect(layout.pageIndex(at: 5000) == 2)
        // The middle of the window decides: 1400 + 500 is still on page 0.
        #expect(layout.pageIndex(at: 1400) == 0)
    }

    @Test("Visible pages are those touching the window")
    func visible() {
        var layout = ReaderStripLayout(width: 1000, viewHeight: 1000, pageCount: 4)
        for index in 0 ..< 4 {
            _ = layout.setAspect(0.5, at: index, keeping: 0)
        }
        #expect(layout.visible(at: 0) == 0 ..< 1)
        #expect(layout.visible(at: 1500) == 0 ..< 2)
        #expect(layout.visible(at: 1500, margin: 600) == 0 ..< 2)
        #expect(layout.visible(at: 1500, margin: 2000) == 0 ..< 3)
    }

    @Test("A page found above the window moves the offset so the picture stays")
    func keepsPicture() {
        var layout = ReaderStripLayout(width: 1000, viewHeight: 1000, pageCount: 3)
        // Pages 0 and 2 are guessed at 2000; the window is on page 1's top at 2000.
        _ = layout.setAspect(0.5, at: 1, keeping: 0)
        // Page 0 turns out 1000 tall instead of the guessed (average of known) 2000: the offset drops by 1000.
        let moved = layout.setAspect(1.0, at: 0, keeping: 2000)
        #expect(moved == 1000)
        // A page below the window changes nothing.
        let same = layout.setAspect(1.0, at: 2, keeping: 1000)
        #expect(same == 1000)
    }
}
