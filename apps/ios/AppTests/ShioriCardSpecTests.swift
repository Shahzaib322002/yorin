import Foundation
import Testing
import UIKit
@testable import Tachiyomi

/// Shiori Cards v1.2: display ranks, the 5:7 geometry, the card number's layout and legacy art.
struct ShioriCardSpecTests {
    // MARK: Ranks

    @Test func storedGradesMapToDisplayRanks() {
        let mapping = Dictionary(uniqueKeysWithValues: CardGrade.allCases.map { ($0.rawValue, $0.rank) })
        #expect(mapping == ["C": "E", "U": "D", "R": "C", "E": "B", "L": "A", "M": "S", "S": "SR"])
        // Stored codes, decoding and order are unchanged.
        #expect(CardGrade.allCases.map(\.rawValue) == ["C", "U", "R", "E", "L", "M", "S"])
        #expect(CardGrade(rawValue: "L") == .legendary)
        #expect(CardGrade.common < CardGrade.secret)
        #expect(CardGrade(rank: "sr") == .secret)
        #expect(CardGrade(rank: "C") == .rare)
        #expect(CardGrade(rank: "Z") == nil)
        #expect(CardGrade.legendary.name == "Rank A")
        #expect(CardGrade.allCases.map(\.rankHex) == [
            "#AAB0B8", "#55B99D", "#538DCB", "#A968D8", "#D6B774", "#CDDCE7", "#F0E8DE",
        ])
        #expect(CardAlbumSort.grade.title == "Rank")
    }

    // MARK: Card number

    @Test func cardNumbersPadToFourDigitsWithoutTruncating() {
        #expect(CardSpec.cardNumber(3) == "No. 0003")
        #expect(CardSpec.cardNumber(42) == "No. 0042")
        #expect(CardSpec.cardNumber(12345) == "No. 12345")
        #expect(CardSpec.cardNumber(1_000_000) == "No. 1000000")
        #expect(CardSpec.paddedSerial(0) == "0000")
    }

    // MARK: Geometry

    @Test func geometryIsFiveBySevenAndScalesUniformly() {
        #expect(CardSpec.size == CGSize(width: 1500, height: 2100))
        #expect(abs(CardSpec.aspect - 5.0 / 7.0) < 1e-9)
        #expect(CardSpec.height(forWidth: 300) == 420)
        #expect(CardSpec.cornerRadius(width: 1500) == 36)
        #expect(abs(CardSpec.cornerRadius(width: 300) - 7.2) < 0.0001)
        #expect(CardSpec.cardId.rect == CGRect(x: 75, y: 1953, width: 420, height: 84))
        #expect(CardSpec.cardId.maxLineWidth == 408)
        #expect(CardSpec.cardIdExclusion.contains(CardSpec.cardId.rect))
        #expect(CardSpec.printExclusion.contains(CardSpec.print.rect))
        #expect(CardSpec.metadata.fontSize == 42 && CardSpec.metadata.minFontSize == 32)
        #expect(CardSpec.metadata.fill == "#F2EEE8")
        #expect(CardSpec.metadata.strokeWidth <= 1.5)
    }

    @Test func bundledFontMeasuresRealCardNumbers() {
        #expect(CardMetadataFont.isBundledFontAvailable)
        let font = CardMetadataFont.font(size: 42)
        #expect(font.fontName == CardMetadataFont.postScriptName)
        // Tabular numerals: every digit has the same advance.
        let widths = (0 ... 9).map { CardMetadataFont.width("\($0)", size: 42) }
        #expect(Set(widths.map { ($0 * 100).rounded() }).count == 1)
    }

    // MARK: Legacy art

    @Test func legacyArtIsAspectFittedNotStretched() {
        let canvas = CardSpec.size
        // 1024 × 1536 (2:3) → full height, 50 px either side for the blurred backdrop.
        let legacy = CardSpec.fitRect(CGSize(width: 1024, height: 1536), in: canvas)
        #expect(legacy == CGRect(x: 50, y: 0, width: 1400, height: 2100))
        #expect(abs(legacy.width / legacy.height - 1024.0 / 1536.0) < 0.0001)
        #expect(CardLegacyBackdrop.needed(for: CGSize(width: 1024, height: 1536)))
        // A wider-than-5:7 image fits the width instead.
        let wide = CardSpec.fitRect(CGSize(width: 1000, height: 1000), in: canvas)
        #expect(wide == CGRect(x: 0, y: 300, width: 1500, height: 1500))
        // A 5:7 image fills the card and needs no backdrop.
        #expect(CardSpec.fitRect(CGSize(width: 1000, height: 1400), in: canvas) == CGRect(origin: .zero, size: canvas))
        #expect(!CardLegacyBackdrop.needed(for: CGSize(width: 1500, height: 2100)))
        #expect(CardSpec.isCardShaped(CGSize(width: 1024, height: 1434)))
    }

    @Test func legacyEditRendersWithBackdropAndNumber() throws {
        let pack = try #require(CardPack.bundled)
        var card = ShioriCardsTests.card("c1", grade: .epic)
        card.effects = []
        card.frameStatusCode = "ready"
        card.framePath = "c1.png"
        card.frameStyleCode = "edit"
        card.serial = 3
        let face = CardFace(card: card, zone: .gmt)
        #expect(face.serial == "No. 0003")
        // A 2:3 red image: the side bars come from its blurred, darkened copy, not transparency.
        let red = UIGraphicsImageRenderer(size: CGSize(width: 64, height: 96)).image { context in
            UIColor.red.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 64, height: 96))
        }
        let image = CardRenderer.render(face, art: nil, customFrame: red.cgImage, pack: pack, scale: 0.2)
        #expect(image.size == CGSize(width: 300, height: 420))
        let pixels = try #require(ShioriCardBackTests.rgba(image))
        let bar = pixels(3, 210)
        #expect(bar.alpha == 255 && bar.red > 80 && bar.red < 200 && bar.green < 40)
        let middle = pixels(150, 210)
        #expect(middle.red > 240)
    }
}
