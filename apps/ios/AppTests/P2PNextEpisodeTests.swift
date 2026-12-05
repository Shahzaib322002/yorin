import Foundation
import MangaData
import MediaCore
import Testing
@testable import Tachiyomi

/// P2P from one episode to the next in the player (docs/MEDIA_PLAN.md, "P2P: next episode, start deadline,
/// retries"): the next episode starts on the provider and kind the last one played on, every P2P start gets the
/// torrent deadline, and a torrent without peers is retried once, then Seeder's next ones, then other sources.
/// In `TorrentStreamingTests` (serialized: they share the torrent settings). No real swarm: offers start through a
/// stub.
extension TorrentStreamingTests {
    /// Runs `body` with torrents on, accepted, no VPN rule and unknown free space; restores the settings after.
    private func withTorrentsOn(_ body: () async throws -> Void) async rethrows {
        let settings = TorrentSettings.shared
        let streaming = TorrentStreaming.shared
        let (enabled, requireVPN, acknowledged) = (settings.enabled, settings.requireVPN, settings.acknowledged)
        let freeSpace = streaming.freeSpace
        defer {
            settings.enabled = enabled
            settings.requireVPN = requireVPN
            settings.acknowledged = acknowledged
            streaming.freeSpace = freeSpace
        }
        settings.enabled = true
        settings.requireVPN = false
        settings.acknowledged = true
        streaming.freeSpace = { nil }
        try await body()
    }

    private func torrent(
        _ char: Character,
        _ quality: String,
        addon: String = "Seeder",
        size: Int64? = nil
    ) -> StremioTorrent {
        StremioTorrent(
            infoHash: String(repeating: char, count: 40),
            filename: "Show.S01E0X.\(quality).WEB-DL-NTb.mkv",
            videoSize: size,
            quality: quality,
            addonName: addon
        )
    }

    private func model(_ session: PlaybackSession) -> (PlayerModel, FakePlaybackEngine) {
        let engine = FakePlaybackEngine()
        let player = PlayerSettings(defaults: UserDefaults(suiteName: "p2p-next-\(UUID().uuidString)")!)
        let model = PlayerModel(session: session, engine: engine, settings: player)
        model.autoTimers = false
        model.proxyURL = nil
        model.mirrorHealth = SharedMirrorHealth()
        model.streamMemory = StreamMemory(defaults: nil)
        return (model, engine)
    }

    private func waitUntil(_ done: () -> Bool) async {
        for _ in 0 ..< 10000 where !done() {
            await Task.yield()
        }
    }

    /// The owner's case: E1 played on a Seeder 1080p torrent; Next (and autoplay, which calls the same) starts E2
    /// on Seeder's 1080p torrent, not the web stream that ranks first otherwise, with the torrent deadline.
    @Test func theNextEpisodeStartsOnTheSameTorrentioKindAndQuality() async {
        await withTorrentsOn {
            let streaming = TorrentStreaming.shared
            let four = streaming.offers([torrent("d", "2160p")], episode: (1, 2))
            let full = streaming.offers([torrent("e", "1080p")], episode: (1, 2))
            let web = MediaStream(
                url: "https://example.com/castle.m3u8",
                quality: "1080p",
                label: "Castle",
                container: .hls
            )
            let episodes = [
                PlayerEpisode(id: 1, number: 1, title: "One", season: 1),
                PlayerEpisode(id: 2, number: 2, title: "Two", season: 1),
            ]
            let session = PlaybackSession(
                title: "Show",
                kind: .tv,
                episodes: episodes,
                startEpisodeID: 1,
                resolve: { episode in episode.id == 1 ? [web] : [web] + four + full },
                store: nil
            )
            let (model, _) = model(session)
            var started: [(url: String, deadline: Double)] = []
            model.startOffer = { [weak model] url in
                started.append((url, model?.lastStartDeadline ?? 0))
                // Stays "starting" (no swarm here).
                try await Task.sleep(for: .seconds(30))
                throw CancellationError()
            }
            await model.play(episode: episodes[0])
            // E1 played on Seeder's 1080p torrent.
            model.lastPlayedTrait = StreamTrait(
                provider: "Seeder",
                isP2P: true,
                resolution: 1080,
                releaseGroup: "ntb"
            )
            #expect(model.nextEpisode?.id == 2)
            model.playUpNextNow()
            await waitUntil { !started.isEmpty }
            #expect(started.map(\.url) == [full[0].url])
            #expect(started.first?.deadline == PlayerModel.torrentStartSeconds, "the torrent deadline, not 20 s")
            #expect(model.startDeadline(for: model.activeStream) == 100)
            #expect(model.torrentLoadingLine == "Getting torrent info…")
            #expect(model.streams.prefix(3).map(\.stream.url) == [full[0].url, four[0].url, web.url])
            model.loadToken += 1
        }
    }

    /// Continue with last source on Seeder (P2P offers are labelled "Seeder · P2P"): its torrent starts instead
    /// of "Seeder couldn't play it"; no peers → once more → the next Seeder torrent → the third → the lock
    /// closes to Where to watch. Every start gets the torrent deadline.
    @Test func noPeersRetriesThenTheNextTorrentioTorrentUpToThree() async {
        await withTorrentsOn {
            let offers = TorrentStreaming.shared.offers(
                [torrent("f", "1080p"), torrent("g", "720p"), torrent("h", "480p"), torrent("i", "360p")],
                episode: (1, 1)
            )
            let comet = TorrentStreaming.shared.offers([torrent("j", "1080p", addon: "Comet")], episode: (1, 1))
            let web = MediaStream(
                url: "https://example.com/castle2.m3u8",
                quality: "1080p",
                label: "Castle",
                container: .hls
            )
            var session = PlaybackSession(
                title: "Show",
                kind: .tv,
                episodes: [PlayerEpisode(id: 1, number: 1, title: "One", season: 1)],
                startEpisodeID: 1,
                resolve: { _ in [web] + offers + comet },
                store: nil
            )
            session.lockedSource = "Seeder"
            var failedSource: String?
            session.callbacks.onSourceFailed = { _, source in failedSource = source }
            let (model, engine) = model(session)
            var started: [(url: String, deadline: Double)] = []
            model.startOffer = { [weak model] url in
                started.append((url, model?.lastStartDeadline ?? 0))
                throw TorrentStreamingError.failed("No peers found for this torrent")
            }
            await model.start()
            await waitUntil { model.closeRequested }
            #expect(started.map(\.url) == [offers[0].url, offers[0].url, offers[1].url, offers[2].url])
            #expect(started.allSatisfy { $0.deadline == 100 })
            #expect(failedSource == "Seeder")
            #expect(engine.loads.isEmpty, "never another source while locked")
            #expect(!started.contains { $0.url == comet[0].url })
        }
    }

    /// A movie picked on a P2P torrent (rule 4): no peers → retry → the add-on's next torrent; after the add-on is
    /// done, the web stream with the readable notice, and other P2P torrents aren't started on their own.
    @Test func aPickedMovieTorrentRetriesThenFallsBackToWeb() async {
        await withTorrentsOn {
            let offers = TorrentStreaming.shared.offers([torrent("k", "1080p"), torrent("l", "720p")], episode: nil)
            let comet = TorrentStreaming.shared.offers([torrent("m", "1080p", addon: "Comet")], episode: nil)
            let web = MediaStream(
                url: "https://example.com/castle3.m3u8",
                quality: "1080p",
                label: "Castle",
                container: .hls
            )
            var session = PlaybackSession(
                title: "Movie",
                kind: .movie,
                episodes: [PlayerEpisode(id: 1, number: 1, title: "Movie")],
                startEpisodeID: 1,
                resolve: { _ in [web] + offers + comet },
                store: nil
            )
            session.pinnedStreamURL = offers[0].url
            let (model, engine) = model(session)
            var started: [String] = []
            var notices: [String] = []
            model.startOffer = { [weak model] url in
                started.append(url)
                if let toast = model?.toast {
                    notices.append(toast)
                }
                throw TorrentStreamingError.failed("No peers found for this torrent")
            }
            await model.start()
            await waitUntil { !engine.loads.isEmpty }
            #expect(started == [offers[0].url, offers[0].url, offers[1].url])
            #expect(notices == ["No peers yet · retrying…", "Trying the next Seeder stream…"])
            #expect(engine.loads.map(\.url) == [web.url])
            #expect(model.toast == "P2P failed: No peers found for this torrent · trying Castle…")
            #expect(model.lastStartDeadline == 20, "the web stream keeps its own deadline")
            // The web stream fails: Comet's torrent isn't started on its own.
            engine.emit(.failed("HTTP 404"))
            #expect(model.isDeadEnd)
            #expect(!started.contains(comet[0].url))
        }
    }

    /// A torrent that can't fit is skipped for the next episode's first pick, even from the carried provider.
    @Test func theNextEpisodeNeverStartsATorrentThatDoesntFit() async {
        await withTorrentsOn {
            TorrentStreaming.shared.freeSpace = { 8_000_000_000 }
            let big = TorrentStreaming.shared.offers([torrent("n", "1080p", size: 18_000_000_000)], episode: (1, 2))
            let small = TorrentStreaming.shared.offers([torrent("o", "720p", size: 1_000_000_000)], episode: (1, 2))
            let session = PlaybackSession(
                title: "Show",
                kind: .tv,
                episodes: [PlayerEpisode(id: 2, number: 2, title: "Two", season: 1)],
                startEpisodeID: 2,
                resolve: { _ in big + small },
                store: nil
            )
            let (model, _) = model(session)
            model.carriedTrait = StreamTrait(provider: "Seeder", isP2P: true, resolution: 1080)
            var started: [String] = []
            model.startOffer = { url in
                started.append(url)
                try await Task.sleep(for: .seconds(30))
                throw CancellationError()
            }
            // The start waits on the stub: it runs on its own.
            Task { await model.start() }
            await waitUntil { !started.isEmpty }
            #expect(started == [small[0].url])
            model.loadToken += 1
        }
    }
}
