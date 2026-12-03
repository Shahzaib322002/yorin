import Foundation
import MediaCore
import Testing
@testable import Tachiyomi

/// Offline-first playback and the batch 5 failover rules.
extension PlayerModelTests {
    static let local = MediaStream(
        url: "file:///downloads/media-episode-1-1/video.mp4",
        label: MediaDownloadCenter.localLabel,
        container: .mp4
    )

    @Test func aDownloadedCopyPlaysWithoutAskingTheSource() async {
        let model = makeModel(streams: [1: [MediaStream(url: "https://a.test/one.m3u8")]]) { session in
            session.localCopy = { id in id == 1 ? Self.local : nil }
        }
        model.isCellular = { true }
        await model.start()
        // No source lookup and no cellular prompt: it works in airplane mode.
        #expect(counter.count(1) == 0)
        #expect(model.cellularPrompt == nil)
        #expect(engine.loads.map(\.url) == [Self.local.url])
        engine.emit(.playing(true))
        // A downloaded copy never becomes the title's remembered stream.
        #expect(model.streamMemory.label(mediaID: model.session.mediaID) == nil)
    }

    @Test func aBrokenDownloadFallsBackToTheSourceOnce() async {
        let model = makeModel(streams: [1: [MediaStream(url: "https://a.test/one.m3u8", label: "Online")]]) {
            $0.localCopy = { _ in Self.local }
        }
        await model.start()
        engine.emit(.failed("file is damaged"))
        await settle { engine.loads.count == 2 }
        #expect(counter.count(1) == 1)
        #expect(engine.loads.last?.url == "https://a.test/one.m3u8")
        #expect(model.toast == "Trying Online…")
        // Asked once per load: the next failure is the dead end.
        engine.emit(.failed("403"))
        await settle { model.isDeadEnd }
        #expect(model.isDeadEnd)
        #expect(counter.count(1) == 1)
    }

    @Test func otherAddonsAreAskedWhenEveryStreamFailed() async {
        let model = makeModel(streams: [1: [MediaStream(url: "https://a.test/one.m3u8")]]) {
            $0.fallback = { _ in
                [
                    MediaStream(url: "https://a.test/one.m3u8"),
                    MediaStream(url: "https://addon.test/x.mp4", label: "Add-on"),
                ]
            }
        }
        await model.start()
        engine.emit(.failed("403"))
        await settle { engine.loads.count == 2 }
        #expect(engine.loads.map(\.url) == ["https://a.test/one.m3u8", "https://addon.test/x.mp4"])
        #expect(model.streams.count == 2)
    }

    @Test func aSourceWithNoStreamsAsksTheFallbackBeforeTheDeadEnd() async {
        let model = makeModel(streams: [:]) {
            $0.fallback = { _ in [MediaStream(url: "https://addon.test/x.mp4")] }
        }
        await model.start()
        #expect(engine.loads.map(\.url) == ["https://addon.test/x.mp4"])
        #expect(!model.isDeadEnd)
    }

    @Test func aStallMovesOnAtThePosition() async {
        let list = [MediaStream(url: "https://a.test/one.m3u8"), MediaStream(url: "https://b.test/two.m3u8")]
        let model = makeModel(streams: [1: list])
        await model.start()
        engine.emit(.ready(durationMs: 1_440_000))
        engine.emit(.playing(true))
        engine.positionMs = 300_000
        engine.emit(.buffering(true))
        model.stallExpired()
        await settle { engine.loads.count == 2 }
        #expect(engine.loads.last == .init(url: "https://b.test/two.m3u8", startMs: 300_000))
        // Buffering that ended is no stall.
        engine.emit(.buffering(false))
        model.stallExpired()
        #expect(engine.loads.count == 2)
    }

    @Test func deadMirrorsGoLastAndThePlayedStreamIsRemembered() async {
        let list = [
            MediaStream(url: "https://dead.test/a.m3u8", label: "A"),
            MediaStream(url: "https://ok.test/b.m3u8", label: "B"),
        ]
        let model = makeModel(streams: [1: list]) { $0.mediaID = 7 }
        model.mirrorHealth.recordFailure(url: "https://dead.test/x")
        model.mirrorHealth.recordFailure(url: "https://dead.test/y")
        await model.start()
        #expect(engine.loads.first?.url == "https://ok.test/b.m3u8")
        engine.emit(.playing(true))
        #expect(model.streamMemory.label(mediaID: 7) == "B")
        // A failure marks the host.
        engine.emit(.failed("gone"))
        #expect(model.mirrorHealth.isDead(url: "https://ok.test/b.m3u8") == false)
        model.mirrorHealth.recordFailure(url: "https://ok.test/c")
        #expect(model.mirrorHealth.isDead(url: "https://ok.test/b.m3u8"))
    }

    @Test func leavingAWatchedEpisodeIsReported() async {
        let left = LeftEpisodes()
        let model = makeModel(streams: [
            1: [MediaStream(url: "https://a.test/1.m3u8")],
            2: [MediaStream(url: "https://a.test/2.m3u8")],
        ]) { session in
            session.callbacks.onEpisodeLeft = { episode, watched in left.list.append((episode.id, watched)) }
        }
        await model.start()
        model.watchedFired = true
        await model.play(episode: Self.episodes[1])
        model.close()
        #expect(left.list.map(\.0) == [1, 2])
        #expect(left.list.map(\.1) == [true, false])
    }
}

@MainActor
final class LeftEpisodes {
    var list: [(Int64, Bool)] = []
}
