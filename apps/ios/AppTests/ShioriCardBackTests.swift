import Foundation
import Testing
import UIKit
@testable import Tachiyomi

/// CARD_SPEC §13–§15: album sections, the detail pager, the back's layout and the print sheet.
struct ShioriCardBackTests {
    private func card(
        _ id: String,
        season: Int = 1,
        serial: Int = 1,
        grade: CardGrade = .rare
    ) -> ShioriCard {
        var card = ShioriCardsTests.card(id, grade: grade, serial: serial, minutesAgo: Double(100 - serial))
        card.season = season
        return card
    }

    // MARK: Pager

    @Test func pagerWalksTheFilteredListWithoutWrapping() {
        let pager = CardPager(ids: ["a", "b", "c"])
        #expect(pager.index(of: "b") == 1)
        #expect(pager.index(of: "zzz") == 0)
        #expect(pager.index(of: nil) == 0)
        #expect(pager.next(1) == 2)
        #expect(pager.next(2) == 2)
        #expect(pager.previous(1) == 0)
        #expect(pager.previous(0) == 0)
        #expect(pager.label(2) == "3 of 3")
        #expect(CardPager(ids: ["a"]).label(0) == nil)
        #expect(CardPager(ids: []).next(0) == 0)
    }

    @Test func pagerFollowsTheAlbumOrderAndDeletes() throws {
        let cards = [card("old", serial: 1), card("new", serial: 2), card("s2", season: 2, serial: 3)]
        var filter = CardAlbumFilter()
        filter.grades = [.rare]
        let sorted = CardAlbum.apply(cards, filter: filter, sort: .newest)
        let sections = try CardAlbum.sections(sorted, zone: #require(TimeZone(identifier: "UTC")))
        #expect(sections.map(\.title) == ["Season 2 · 2027", "Season 1 · 2027"])
        let pager = CardPager(ids: sections.flatMap { $0.cards.map(\.id) })
        #expect(pager.ids == ["s2", "new", "old"])
        #expect(pager.ids[pager.next(pager.index(of: "new"))] == "old")
        #expect(pager.ids[pager.previous(pager.index(of: "new"))] == "s2")
        let middle = pager.afterRemoving("new")
        #expect(middle.pager.ids == ["s2", "old"])
        #expect(middle.current == "old")
        #expect(CardPager(ids: ["a", "b"]).afterRemoving("b").current == "a")
        #expect(CardPager(ids: ["a"]).afterRemoving("a").current == nil)
    }

    // MARK: Back (v1.2 "Pull back" + "Halo")

    @Test func backPaletteFollowsTheStoredGrade() {
        // The `G` table of card-backs.html, keyed by the stored grade (not the display rank).
        #expect(CardBackPalette.of(.common).accent == "#A9AFB8")
        #expect(CardBackPalette.of(.common).strength == 0.55)
        #expect(CardBackPalette.of(.uncommon).accent == "#62CDB8")
        #expect(CardBackPalette.of(.uncommon).strength == 0.72)
        #expect(CardBackPalette.of(.rare).metal == ["#F4F8FF", "#AFC4E0", "#4F6A92"])
        #expect(CardBackPalette.of(.epic).background.inner == "#21123A")
        #expect(CardBackPalette.of(.legendary).accent == "#E9C46A")
        #expect(CardBackPalette.of(.legendary).ink == "#F4E7C5")
        let mythic = CardBackPalette.of(.mythic)
        #expect(mythic.aurora && !mythic.stars)
        #expect(mythic.metal == ["#5FFFE0", "#8A7CFF", "#FF6CD0"])
        let shiori = CardBackPalette.of(.secret)
        #expect(shiori.stars && !shiori.aurora)
        #expect(shiori.metal.count == 4)
        // Only Mythic and Shiori carry extras; every grade has its own accent.
        #expect(CardGrade.allCases.filter { CardBackPalette.of($0).aurora } == [.mythic])
        #expect(CardGrade.allCases.filter { CardBackPalette.of($0).stars } == [.secret])
        #expect(Set(CardGrade.allCases.map { CardBackPalette.of($0).accent }).count == 7)
    }

    @Test func backContentShowsSeriesAndNumberWithTheNewRank() {
        let content = CardBackContent(grade: .legendary, series: "The Greatest Estate Developer", serial: 13)
        #expect(content.seriesLine == "THE GREATEST ESTATE DEVELOPER")
        #expect(content.numberLine == "№ 0013 · RANK A")
        #expect(CardBackContent(grade: .secret, series: "x", serial: 12345).numberLine == "№ 12345 · RANK SR")
        let blank = CardBackContent(grade: .common)
        #expect(blank.seriesLine == nil && blank.numberLine == nil)
        let face = CardBackFace(card: card("x", serial: 7, grade: .mythic))
        #expect(face.content.numberLine == "№ 0007 · RANK S")
    }

    @Test func backGeometryMatchesTheDesign() {
        #expect(CardBackDesign.size == CGSize(width: 750, height: 1050))
        #expect(CardBackDesign.haloRadius == 351)
        #expect(CardBackDesign.logoSize == 162)
        #expect(CardBackDesign.seriesSize == 11.25)
        let dots = CardBackDesign.ringDots()
        #expect(dots.count == 36)
        #expect(dots.filter { $0.1 == 2.4 }.count == 12)
        #expect(abs(dots[0].0.x - 525) < 0.001 && abs(dots[0].0.y - 440) < 0.001)
        let ticks = CardBackDesign.ringTicks()
        #expect(ticks.count == 48)
        #expect(abs(hypot(ticks[5].0.x - 375, ticks[5].0.y - 440) - 118) < 0.001)
        #expect(abs(hypot(ticks[5].1.x - 375, ticks[5].1.y - 440) - 134) < 0.001)
        // The seeded star field is the HTML's `rng(3)`: same stars every time, inside the card.
        let stars = CardBackDesign.stars()
        #expect(stars.count == 70)
        #expect(stars == CardBackDesign.stars())
        var random = CardBackDesign.Random(seed: 3)
        #expect(abs(random.next() - 50420.0 / 2_147_483_646) < 1e-12)
        #expect(stars.allSatisfy { CGRect(origin: .zero, size: CardBackDesign.size).contains($0.center) })
        #expect(CardBackArt.logoPath(size: 162) != nil)
    }

    @Test func renderedBackIsFiveBySevenWithTheGradeColour() throws {
        let face = CardBackFace(card: card("x", grade: .legendary))
        let image = CardBackRenderer.render(face, scale: 0.2)
        #expect(image.size == CGSize(width: 300, height: 420))
        let png = try #require(CardBackRenderer.png(face))
        let full = try #require(UIImage(data: png))
        #expect(full.size == CGSize(width: 1500, height: 2100))
        // The corner outside the 2.4 % radius is clear; the halo behind 栞 is warm (gold).
        let pixels = try #require(Self.rgba(image))
        #expect(pixels(0, 0).alpha == 0)
        let halo = pixels(150, 150)
        #expect(halo.alpha == 255 && halo.red > halo.blue)
    }

    /// RGBA reader for a rendered image.
    static func rgba(_ image: UIImage) -> ((Int, Int) -> (red: Int, green: Int, blue: Int, alpha: Int))? {
        guard let cg = image.cgImage else { return nil }
        let width = cg.width
        let height = cg.height
        var data = [UInt8](repeating: 0, count: width * height * 4)
        guard let ctx = CGContext(
            data: &data,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: width * 4,
            space: CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return nil }
        ctx.draw(cg, in: CGRect(x: 0, y: 0, width: width, height: height))
        let copy = data
        return { x, y in
            let index = (y * width + x) * 4
            return (Int(copy[index]), Int(copy[index + 1]), Int(copy[index + 2]), Int(copy[index + 3]))
        }
    }

    // MARK: Print sheet

    @Test func printSheetGeometry() throws {
        #expect(CardPrintSheet.cardPixels == CGSize(width: 745, height: 1043))
        #expect(CardPrintSheet.cardPixels.width * 7 == CardPrintSheet.cardPixels.height * 5)
        #expect(CardPrintSheet.pixels(millimetres: 10) == 118)
        #expect(CardPrintSheet.pagePixels == CGSize(width: 1844, height: 1279))
        #expect(abs(CardPrintSheet.pagePoints.width - 442.56) < 0.001)
        #expect(abs(CardPrintSheet.pagePoints.height - 306.96) < 0.001)
        #expect(CardPrintSheet.frontTrim.origin == CGPoint(x: 118, y: 118))
        #expect(CardPrintSheet.backTrim.origin == CGPoint(x: 981, y: 118))
        let page = CGRect(origin: .zero, size: CardPrintSheet.pagePixels)
        for trim in [CardPrintSheet.frontTrim, CardPrintSheet.backTrim] {
            let marks = CardPrintSheet.cropMarks(trim)
            #expect(marks.count == 8)
            for (start, end) in marks {
                #expect(page.contains(start) && page.contains(end))
                let length = hypot(end.x - start.x, end.y - start.y)
                #expect(abs(length - 59) < 0.001)
                let segment = CGRect(
                    x: min(start.x, end.x), y: min(start.y, end.y),
                    width: max(abs(end.x - start.x), 0.5), height: max(abs(end.y - start.y), 0.5)
                )
                #expect(!segment.intersects(CardPrintSheet.frontTrim.insetBy(dx: -23, dy: -23)))
                #expect(!segment.intersects(CardPrintSheet.backTrim.insetBy(dx: -23, dy: -23)))
                #expect(max(start.y, end.y) <= CardPrintSheet.captionBaseline - CardPrintSheet.captionSize)
            }
        }
        let image = UIGraphicsImageRenderer(size: CGSize(width: 50, height: 70)).image { _ in }
        let pdf = CardPrintSheet.pdf(front: image, back: image, caption: CardPrintSheet.caption(
            name: "Zoro",
            serial: "No. 0042"
        ))
        #expect(pdf.starts(with: Data("%PDF".utf8)))
        let provider = try #require(CGDataProvider(data: pdf as CFData))
        let document = try #require(CGPDFDocument(provider))
        #expect(document.numberOfPages == 1)
        let box = try #require(document.page(at: 1)?.getBoxRect(.mediaBox))
        #expect(abs(box.width - 442.56) < 0.01)
        #expect(abs(box.height - 306.96) < 0.01)
    }
}
