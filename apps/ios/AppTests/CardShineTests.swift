import CoreGraphics
import SwiftUI
import Testing
@testable import Tachiyomi

/// The in-app card light per grade, the pack effects' on-screen boost and the carousel's tilt room.
struct CardShineTests {
    @Test func shineStaysSoftAndGrowsWithTheGrade() {
        let common = CardShineStyle.style(.common)
        #expect(common.glare == 0 && common.foil.isEmpty && common.glints == 0)
        #expect(CardShineStyle.style(.uncommon).glare < CardShineStyle.style(.rare).glare)
        #expect(CardShineStyle.style(.rare).foil.isEmpty)
        #expect(!CardShineStyle.style(.epic).foil.isEmpty && CardShineStyle.style(.epic).glints == 0)
        #expect(CardShineStyle.style(.legendary).glints > 0)
        #expect(CardShineStyle.style(.secret).glare >= CardShineStyle.style(.legendary).glare)
        for grade in CardGrade.allCases {
            let style = CardShineStyle.style(grade)
            // Art stays readable: a soft glare, a faint tint and only a few glints.
            #expect(style.glare <= CardShineStyle.maxGlare)
            #expect(style.foilOpacity <= 0.15)
            #expect(style.glints <= 5)
        }
    }

    @Test func glintsStayInsideTheCard() {
        for index in 0 ..< 5 {
            let spot = CardShineStyle.glintSpot(index)
            #expect(spot.x - CardShineStyle.glintRadius >= 0.1 && spot.x + CardShineStyle.glintRadius <= 0.9)
            #expect(spot.y >= 0.1 && spot.y <= 0.9)
        }
    }

    @Test func packShineIsBoostedModestly() {
        #expect(CardShineStyle.packOpacity(0.4, effect: "holo_rainbow", grade: .common) == 0.4)
        #expect(abs(CardShineStyle.packOpacity(0.4, effect: "holo_rainbow", grade: .rare) - 0.5) < 0.0001)
        #expect(abs(CardShineStyle.packOpacity(0.4, effect: "foil_noise", grade: .legendary) - 0.52) < 0.0001)
        #expect(CardShineStyle.packOpacity(0.9, effect: "sparkle_burst", grade: .secret) == 0.9)
        #expect(CardShineStyle.packOpacity(0.5, effect: "ink_splash", grade: .secret) == 0.5)
    }

    @Test func glareFollowsTheTiltAndStopsStayInOrder() {
        let still = CardShineStyle.glarePosition(tilt: .zero, time: nil)
        #expect(still == 0.5)
        #expect(CardShineStyle.glarePosition(tilt: CGPoint(x: 1, y: 1), time: nil) > still)
        #expect(CardShineStyle.glarePosition(tilt: CGPoint(x: -1, y: -1), time: nil) < still)
        for center in [-0.3, 0, 0.5, 0.95, 1.4] as [CGFloat] {
            let stops = CardShineStyle.bandStops(center: center, width: 0.25, color: .white, peak: 0.3)
            let locations = stops.map(\.location)
            #expect(locations == locations.sorted())
            #expect(locations.allSatisfy { $0 >= 0 && $0 <= 1 })
        }
    }

    @Test func carouselLeavesRoomForTheTilt() {
        let width: CGFloat = 340
        #expect(CardCarousel.height(cardWidth: width) == width * 7 / 5 + 8 + 2 * CardCarousel.tiltRoom)
        #expect(CardCarousel.tiltRoom >= 16)
    }
}
