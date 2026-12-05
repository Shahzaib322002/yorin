import Foundation
import Testing
@testable import Tachiyomi

/// The player's scrim, the mpv resize nudge and the Cloudflare page's loop guard.
@MainActor
struct PlayerSearchFixTests {
    @Test func scrimHasNoSeams() {
        for landscape in [false, true] {
            for height in [120.0, 242.0, 430.0, 1024.0] {
                let stops = PlayerScrim.stops(height: height, landscape: landscape)
                // Top dark, bottom darker, and the middle stops meet at one opacity: no band across the video.
                #expect(stops.first?.opacity == 0.7)
                #expect(stops.last?.opacity == 0.8)
                #expect(stops[1].opacity == PlayerScrim.middle && stops[2].opacity == PlayerScrim.middle)
                #expect(zip(stops, stops.dropFirst()).allSatisfy { $0.location <= $1.location })
                #expect(stops.first?.location == 0 && stops.last?.location == 1)
            }
        }
        // A 16:9 portrait video (~242 pt): the dim reaches from 70 pt to 80 pt from the bottom.
        let portrait = PlayerScrim.stops(height: 242, landscape: false)
        #expect(abs(portrait[1].location - 70 / 242) < 0.001)
        #expect(abs(portrait[2].location - (1 - 80 / 242)) < 0.001)
    }

    @Test func mpvNudgeIsTinyButReal() {
        let aspect = 16.0 / 9.0
        let nudged = MPVResize.nudgedAspect(aspect)
        #expect(nudged != aspect)
        #expect(abs(nudged - aspect) / aspect < 0.001)
        // Different after the %.6f formatting mpv gets.
        #expect(String(format: "%.6f", nudged) != String(format: "%.6f", aspect))
    }

    @Test func challengePageClosesItselfOncePerHostAMinute() {
        let guardian = ChallengeLoopGuard()
        let start = Date(timeIntervalSince1970: 1000)
        #expect(guardian.mayAutoClose(host: "a.test", now: start))
        // Asked again right after: the page stays open instead of looping.
        #expect(!guardian.mayAutoClose(host: "a.test", now: start.addingTimeInterval(5)))
        #expect(guardian.mayAutoClose(host: "b.test", now: start.addingTimeInterval(5)))
        #expect(guardian.mayAutoClose(host: "a.test", now: start.addingTimeInterval(61)))
    }
}
