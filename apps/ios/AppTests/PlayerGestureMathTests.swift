import CoreGraphics
import Foundation
import MediaCore
import Testing
@testable import Tachiyomi

struct PlayerGestureMathTests {
    @Test func tapZonesSplitTheWidth() {
        #expect(PlayerTapZone.zone(x: 10, width: 300) == .left)
        #expect(PlayerTapZone.zone(x: 150, width: 300) == .center)
        #expect(PlayerTapZone.zone(x: 290, width: 300) == .right)
        #expect(PlayerTapZone.zone(x: 10, width: 0) == .center)
    }

    @Test func centreTapsActAtOnce() {
        var tracker = DoubleTapSeekTracker(step: 10)
        #expect(tracker.tap(.center, at: 0) == .toggleControls)
        #expect(tracker.tap(.center, at: 0.1) == .toggleControls)
    }

    @Test func sideTapsStackWhileTheStreakLasts() {
        var tracker = DoubleTapSeekTracker(step: 10)
        #expect(tracker.tap(.left, at: 0) == .pendingSingle)
        #expect(tracker.tap(.left, at: 0.2) == .seek(totalSeconds: -10))
        // Later taps in the streak may come further apart.
        #expect(tracker.tap(.left, at: 0.8) == .seek(totalSeconds: -20))
        #expect(tracker.tap(.left, at: 1.4) == .seek(totalSeconds: -30))
        // Too late: a new first tap.
        #expect(tracker.tap(.left, at: 3) == .pendingSingle)
    }

    @Test func switchingSidesStartsOver() {
        var tracker = DoubleTapSeekTracker(step: 5)
        _ = tracker.tap(.right, at: 0)
        #expect(tracker.tap(.right, at: 0.1) == .seek(totalSeconds: 5))
        #expect(tracker.tap(.left, at: 0.2) == .pendingSingle)
        #expect(tracker.tap(.left, at: 0.3) == .seek(totalSeconds: -5))
    }

    @Test func aLoneSideTapTogglesAfterTheWindow() {
        var tracker = DoubleTapSeekTracker(step: 10)
        _ = tracker.tap(.right, at: 5)
        #expect(!tracker.isAlone(tapTime: 5, at: 5.1))
        #expect(tracker.isAlone(tapTime: 5, at: 5.31))
        _ = tracker.tap(.right, at: 5.2)
        #expect(!tracker.isAlone(tapTime: 5, at: 5.5))
    }

    @Test func levelsFollowVerticalDrags() {
        #expect(PlayerGestureMath.level(from: 0.5, translation: -150, height: 400) == 1)
        #expect(abs(PlayerGestureMath.level(from: 0.5, translation: 30, height: 400) - 0.4) < 0.0001)
        #expect(PlayerGestureMath.level(from: 0.2, translation: 600, height: 400) == 0)
    }

    @Test func scrubbingCoversTwoMinutesAcrossTheWidth() {
        let duration: Int64 = 1_440_000
        #expect(PlayerGestureMath.scrubTarget(startMs: 60000, translation: 200, width: 400, durationMs: duration)
            == 120_000)
        #expect(PlayerGestureMath.scrubTarget(startMs: 10000, translation: -400, width: 400, durationMs: duration)
            == 0)
        // A short clip: the whole clip across the width, clamped to its end.
        #expect(PlayerGestureMath.scrubTarget(startMs: 5000, translation: 400, width: 400, durationMs: 12000)
            == 12000)
    }

    @Test func zoomAndAxis() {
        #expect(PlayerGestureMath.clampZoom(0.5) == 1)
        #expect(PlayerGestureMath.clampZoom(5) == 4)
        #expect(PlayerGestureMath.isHorizontal(CGPoint(x: 10, y: 3)))
        #expect(!PlayerGestureMath.isHorizontal(CGPoint(x: 3, y: -10)))
    }

    @Test func formatsTimesAndSeekLabels() {
        #expect(PlayerGestureMath.time(245_000) == "4:05")
        #expect(PlayerGestureMath.time(754_000) == "12:34")
        #expect(PlayerGestureMath.time(3_723_000) == "1:02:03")
        #expect(PlayerGestureMath.time(-5) == "0:00")
        #expect(PlayerGestureMath.seekLabel(-20) == "−20s")
        #expect(PlayerGestureMath.seekLabel(10) == "+10s")
    }

    @Test func episodeLabels() {
        let episode = PlayerEpisode(id: 1, number: 5, title: "The Duel", season: 1)
        #expect(episode.subtitle == "S1·E5 · The Duel")
        #expect(PlayerEpisode(id: 2, number: 6, title: "Episode 6").subtitle == "E6")
        #expect(PlayerEpisode(id: 3, number: 6.5, title: "").shortLabel == "E6.5")
    }

    @Test func qualitiesComeOnePerHeightHighestFirst() {
        let text = """
        #EXTM3U
        #EXT-X-STREAM-INF:BANDWIDTH=800000,RESOLUTION=640x360
        360.m3u8
        #EXT-X-STREAM-INF:BANDWIDTH=2800000,RESOLUTION=1280x720
        720.m3u8
        #EXT-X-STREAM-INF:BANDWIDTH=3000000,RESOLUTION=1280x720
        720b.m3u8
        """
        let options = PlayerQuality.options(from: HLSMasterParser.parse(text, baseURL: "https://cdn.test/m.m3u8"))
        #expect(options.map(\.label) == ["Auto", "720p", "360p"])
        #expect(options[1].bandwidth == 3_000_000)
    }

    @Test func subtitleMarkupBecomesAttributes() {
        let text = SubtitleText.attributed("<i>Hey</i> you")
        #expect(String(text.characters) == "Hey you")
        #expect(text.runs.first?.inlinePresentationIntent == .emphasized)
    }
}
