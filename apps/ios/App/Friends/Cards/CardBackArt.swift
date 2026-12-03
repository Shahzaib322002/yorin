import CoreText
import SwiftUI
import UIKit

/// The card back's colours per stored grade: the `G` table of the approved design
/// (cards-v1.2 card-backs.html). `k` is the pattern's strength; Mythic adds an aurora and Shiori a
/// star field.
struct CardBackPalette: Equatable, Sendable {
    var accent: String
    var deep: String
    var light: String
    var background: (inner: String, outer: String)
    var ink: String
    var strength: CGFloat
    var metal: [String]
    var aurora = false
    var stars = false

    static func == (lhs: CardBackPalette, rhs: CardBackPalette) -> Bool {
        lhs.accent == rhs.accent && lhs.deep == rhs.deep && lhs.light == rhs.light
            && lhs.background == rhs.background && lhs.ink == rhs.ink && lhs.strength == rhs.strength
            && lhs.metal == rhs.metal && lhs.aurora == rhs.aurora && lhs.stars == rhs.stars
    }

    static func of(_ grade: CardGrade) -> CardBackPalette {
        switch grade {
        case .common:
            CardBackPalette(
                accent: "#A9AFB8", deep: "#5E646C", light: "#E6E9ED", background: ("#1A1C20", "#0B0C0E"),
                ink: "#E3E5E9", strength: 0.55, metal: ["#E6E9ED", "#A9AFB8", "#5E646C"]
            )
        case .uncommon:
            CardBackPalette(
                accent: "#62CDB8", deep: "#1F8574", light: "#D7FFF6", background: ("#0A231E", "#03100D"),
                ink: "#D5F3EC", strength: 0.72, metal: ["#D7FFF6", "#62CDB8", "#1F8574"]
            )
        case .rare:
            CardBackPalette(
                accent: "#AFC4E0", deep: "#5F7898", light: "#F4F8FF", background: ("#141C2B", "#070A10"),
                ink: "#E2EAF6", strength: 0.85, metal: ["#F4F8FF", "#AFC4E0", "#4F6A92"]
            )
        case .epic:
            CardBackPalette(
                accent: "#B88CF2", deep: "#7A3FB8", light: "#F2E4FF", background: ("#21123A", "#0D0817"),
                ink: "#E9DCFA", strength: 1, metal: ["#F2E4FF", "#B88CF2", "#C04FB0"]
            )
        case .legendary:
            CardBackPalette(
                accent: "#E9C46A", deep: "#A8741E", light: "#FFF1C2", background: ("#2C1F0A", "#120D05"),
                ink: "#F4E7C5", strength: 1, metal: ["#FFF1C2", "#E9C46A", "#A8741E"]
            )
        case .mythic:
            CardBackPalette(
                accent: "#9BE7E0", deep: "#7B6CFF", light: "#FFD1F2", background: ("#0E0E15", "#040406"),
                ink: "#E8F2F5", strength: 1, metal: ["#5FFFE0", "#8A7CFF", "#FF6CD0"], aurora: true
            )
        case .secret:
            CardBackPalette(
                accent: "#F6E7C8", deep: "#F2A7C8", light: "#FFFFFF", background: ("#1A1A44", "#070A1E"),
                ink: "#FBF4EA", strength: 1, metal: ["#FFFFFF", "#F6E0A8", "#F2A7C8", "#9AA8FF"], stars: true
            )
        }
    }
}

/// What a back shows: the grade's palette, and (for a real card) the series and "№ 0013 · RANK A".
struct CardBackContent: Hashable, Sendable {
    var grade: CardGrade
    var series: String?
    var serial: Int?

    /// "№ 0013 · RANK A"; just "RANK A" without a serial.
    var numberLine: String? {
        guard let serial else { return nil }
        return "№ \(CardSpec.paddedSerial(serial)) · RANK \(grade.rank)"
    }

    var seriesLine: String? {
        series.flatMap { $0.isEmpty ? nil : $0.uppercased() }
    }
}

/// The back's settings (DECISIONS "Card back"): pattern P1 "Pull back", layout L25 "Halo", title
/// ×1.25, logo ×1.35, pattern strength ×1, no stats. Coordinates in the design's 750 × 1050 space.
enum CardBackDesign {
    static let size = CGSize(width: 750, height: 1050)
    static let titleScale: CGFloat = 1.25
    static let logoScale: CGFloat = 1.35
    static let patternStrength: CGFloat = 1
    static let ringCenter = CGPoint(x: 375, y: 440)
    static let haloCenter = CGPoint(x: 375, y: 460)
    static let haloRadius: CGFloat = 260 * logoScale
    static let logoSize: CGFloat = 120 * logoScale
    static let seriesBaseline: CGFloat = 950
    static let seriesSize: CGFloat = 9 * titleScale
    static let numberBaseline: CGFloat = 970
    static let numberSize: CGFloat = 8
    /// The widest the series line may run before it shrinks.
    static let seriesMaxWidth: CGFloat = 640
    static let latticeTile: CGFloat = 56

    /// The design's seeded generator (`rng` in the HTML): Park–Miller, 0…1.
    struct Random {
        var seed: Int64

        mutating func next() -> CGFloat {
            seed = (seed * 16807) % 2_147_483_647
            return CGFloat(seed - 1) / 2_147_483_646
        }
    }

    struct Star: Equatable {
        var center: CGPoint
        var radius: CGFloat
        var opacity: CGFloat
    }

    /// The 70 stars of the Shiori back (`rng(3)`: depth, then x, then y per star).
    static func stars() -> [Star] {
        var random = Random(seed: 3)
        return (0 ..< 70).map { _ in
            let depth = random.next()
            let x = random.next() * size.width
            let y = random.next() * size.height
            return Star(center: CGPoint(x: x, y: y), radius: 0.5 + depth * 1.3, opacity: 0.2 + depth * 0.6)
        }
    }

    /// The ring's 36 dots (every third larger) and 48 ticks.
    static func ringDots() -> [(CGPoint, CGFloat)] {
        (0 ..< 36).map { index in
            let angle = CGFloat(index) * .pi / 18
            let point = CGPoint(x: ringCenter.x + 150 * cos(angle), y: ringCenter.y + 150 * sin(angle))
            return (point, index % 3 == 0 ? 2.4 : 1.3)
        }
    }

    static func ringTicks() -> [(CGPoint, CGPoint)] {
        (0 ..< 48).map { index in
            let angle = CGFloat(index) * .pi / 24
            return (
                CGPoint(x: ringCenter.x + 118 * cos(angle), y: ringCenter.y + 118 * sin(angle)),
                CGPoint(x: ringCenter.x + 134 * cos(angle), y: ringCenter.y + 134 * sin(angle))
            )
        }
    }
}

/// The back on screen, drawn live with a SwiftUI Canvas (the same drawing as the exports).
struct CardBackCanvas: View {
    let content: CardBackContent

    var body: some View {
        Canvas { context, size in
            context.withCGContext { ctx in
                CardBackArt.draw(content, in: ctx, size: size)
            }
        }
        .aspectRatio(CardSpec.aspect, contentMode: .fit)
    }
}
