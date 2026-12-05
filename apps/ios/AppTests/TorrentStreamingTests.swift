import Foundation
import MediaCore
import Testing
import YorinTorrentFFI
@testable import Tachiyomi

/// Torrent streaming in the app: the settings' defaults (on, behind the VPN rule), the gate with an injected VPN
/// check, the start refusals (no VPN, the one-time explanation not accepted), Settings search, the player chip's line,
/// and the Rust library linked into the app (MediaCore's StremioTorrentTests cover the parsing, ranking, picker states
/// and VPN rules).
@MainActor
@Suite(.serialized)
struct TorrentStreamingTests {
    @Test func settingsStartOnWithoutTheVPNRuleAndNoUpload() {
        let defaults = UserDefaults(suiteName: "torrent-tests-\(UUID().uuidString)")!
        let settings = TorrentSettings(defaults: defaults)
        #expect(settings.enabled, "on by default")
        #expect(!settings.requireVPN, "the VPN rule is opt-in")
        #expect(!settings.acknowledged, "the explanation shows on the first torrent picked")
        #expect(settings.uploadKbps == 0)
        #expect(settings.cacheGB == 2)
        // Values that aren't offered fall back to the defaults; a viewer's "off" stays off.
        defaults.set(7, forKey: TorrentSettings.Keys.uploadKbps)
        defaults.set(3, forKey: TorrentSettings.Keys.cacheGB)
        defaults.set(true, forKey: TorrentSettings.Keys.requireVPN)
        defaults.set(false, forKey: TorrentSettings.Keys.enabled)
        let read = TorrentSettings(defaults: defaults)
        #expect(!read.enabled)
        #expect(read.uploadKbps == 0)
        #expect(read.cacheGB == 2)
        #expect(read.requireVPN)
    }

    @Test func theGateFollowsTheSettingTheVPNAndTheExplanation() async throws {
        let settings = TorrentSettings.shared
        let streaming = TorrentStreaming.shared
        let (enabled, requireVPN, acknowledged) = (settings.enabled, settings.requireVPN, settings.acknowledged)
        let check = streaming.vpnCheck
        defer {
            settings.enabled = enabled
            settings.requireVPN = requireVPN
            settings.acknowledged = acknowledged
            streaming.vpnCheck = check
        }
        let torrent = StremioTorrent(infoHash: String(repeating: "0", count: 40), addonName: "Test")

        settings.enabled = false
        #expect(streaming.availability == .off)
        await #expect(throws: TorrentStreamingError.self) { try await streaming.start(torrent, episode: nil) }

        // The defaults: on, only with a VPN, and no VPN here.
        settings.enabled = true
        settings.requireVPN = true
        settings.acknowledged = true
        streaming.vpnCheck = { VPNDetector.Check(active: false, interface: nil) }
        #expect(streaming.availability == .needsVPN)
        do {
            _ = try await streaming.start(torrent, episode: nil)
            Issue.record("a torrent started without a VPN")
        } catch let error as TorrentStreamingError {
            #expect(error.localizedDescription.hasPrefix("Needs a VPN"))
        }

        streaming.vpnCheck = { VPNDetector.Check(active: true, interface: "utun4") }
        #expect(streaming.availability == .allowed)
        #expect(streaming.vpn.interface == "utun4")
        // Allowed, but the one-time explanation wasn't accepted: nothing starts.
        settings.acknowledged = false
        do {
            _ = try await streaming.start(torrent, episode: nil)
            Issue.record("a torrent started before the explanation was accepted")
        } catch let error as TorrentStreamingError {
            if case .notAcknowledged = error {} else {
                Issue.record("unexpected \(error)")
            }
        }

        settings.requireVPN = false
        streaming.vpnCheck = { VPNDetector.Check(active: false, interface: nil) }
        #expect(streaming.availability == .allowed)
    }

    @Test func seasonAndEpisodeOfASeriesID() {
        let episode = MediaDetailModel.episode(of: StremioRef(type: "series", id: "tt0944947:2:5"))
        #expect(episode?.season == 2 && episode?.number == 5)
        #expect(MediaDetailModel.episode(of: StremioRef(type: "series", id: "kitsu:123:5")) == nil)
        #expect(MediaDetailModel.episode(of: StremioRef(type: "movie", id: "tt0111161")) == nil)
    }

    /// Play reaches the add-ons' torrents after every web stream; a torrent asks for the explanation first.
    @Test func listedTorrentsPlayLastAndAskFirst() async {
        let settings = TorrentSettings.shared
        let (enabled, acknowledged) = (settings.enabled, settings.acknowledged)
        defer {
            settings.enabled = enabled
            settings.acknowledged = acknowledged
        }
        settings.enabled = true
        settings.acknowledged = false
        let torrent = StremioTorrent(
            infoHash: String(repeating: "a", count: 40),
            quality: "1080p",
            addonName: "Example",
            seeders: 12
        )
        let offers = TorrentStreaming.shared.offers([torrent], episode: nil)
        #expect(offers.count == 1 && TorrentStreaming.isOffer(offers[0].url))
        #expect(TorrentStreaming.shared.torrent(for: offers[0].url)?.seeders == 12)
        let web = MediaStream(url: "https://example.com/a.m3u8", quality: "720p", label: "Web", container: .hls)
        let session = PlaybackSession(
            title: "Show",
            episodes: [PlayerEpisode(id: 1, number: 1, title: "One")],
            startEpisodeID: 1,
            resolve: { _ in offers + [web] },
            store: nil
        )
        let player = PlayerSettings(defaults: UserDefaults(suiteName: "torrent-player-\(UUID().uuidString)")!)
        let model = PlayerModel(session: session, engine: FakePlaybackEngine(), settings: player)
        model.autoTimers = false
        model.proxyURL = nil
        model.mirrorHealth = SharedMirrorHealth()
        model.streamMemory = StreamMemory(defaults: nil)
        #expect(model.rank(offers + [web]).map(\.stream.url) == [web.url, offers[0].url])
        await model.load(offers[0], atMs: 0)
        #expect(model.torrentConsent?.stream.url == offers[0].url)
        #expect(model.activeOfferURL == offers[0].url)
        // Declined with nothing else to try: the dead end says why.
        model.answerTorrentConsent(false)
        #expect(model.torrentConsent == nil)
        settings.enabled = false
        #expect(TorrentStreaming.shared.offers([torrent], episode: nil).isEmpty, "none while torrents are off")
    }

    @Test func settingsSearchFindsTorrentStreaming() {
        for query in ["torrent", "Torrent", "P2P", "p2p", "magnet", "VPN", "peer-to-peer", "seeding"] {
            let found = SettingsView.pageMatches(query)
            #expect(found.contains { $0.title == "Torrent streaming" && $0.page == .torrentStreaming }, "\(query)")
        }
        #expect(SettingsView.pageMatches("vpn").map(\.title).contains("Only with a VPN"))
        #expect(SettingsView.pageMatches("torrent cache").map(\.title) == ["Torrent cache"])
        #expect(SettingsView.pageMatches("").isEmpty)
        #expect(SettingsView.pageMatches("subtitle style").isEmpty)
    }

    @Test func theChipLine() {
        var status = TorrentStreamStatus(
            phase: .streaming,
            peers: 12,
            seeders: 3,
            downBps: 3_400_000,
            have: 0,
            length: 100
        )
        let speed = ByteCountFormatter.string(fromByteCount: 3_400_000, countStyle: .file)
        #expect(status.line == "12 peers · \(speed)/s")
        status.peers = 1
        #expect(status.line.hasPrefix("1 peer ·"))
        status.phase = .findingPeers
        #expect(status.line == "Finding peers…")
        status.phase = .paused
        status.vpnLost = true
        #expect(status.line == "VPN lost: paused")
        status = TorrentStreamStatus(phase: .failed, peers: 0, seeders: 0, downBps: 0, have: 0, length: 0, error: "x")
        #expect(status.line == "x")
    }

    /// The owner's bug: a picked 4K P2P row that can't fit on the phone. Nothing starts; Seeder's next torrent that
    /// fits is tried (it gets no peers: once more, then other sources), the failover notice says why and stays; when
    /// nothing is left the dead end shows the reason instead of an endless spinner.
    @Test func aTorrentThatDoesntFitFailsAtOnceAndTheDeadEndSaysWhy() async {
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
        streaming.freeSpace = { 8_100_000_000 }
        let big = StremioTorrent(
            infoHash: String(repeating: "b", count: 40),
            videoSize: 18_000_000_000,
            quality: "2160p",
            addonName: "Seeder"
        )
        let small = StremioTorrent(
            infoHash: String(repeating: "c", count: 40),
            videoSize: 1_000_000_000,
            quality: "1080p",
            addonName: "Seeder"
        )
        #expect(streaming.spaceProblem(big)?.hasPrefix("Not enough free space for this video (18.0 GB, 8.1 GB free)")
            == true)
        #expect(streaming.spaceProblem(small) == nil)
        await #expect(throws: TorrentStreamingError.self) { try await streaming.start(big, episode: nil) }

        let offers = streaming.offers([big, small], episode: nil)
        let web = MediaStream(
            url: "https://example.com/castle.m3u8",
            quality: "1080p",
            label: "Castle",
            container: .hls
        )
        var session = PlaybackSession(
            title: "Way of the Warrior Kid",
            episodes: [PlayerEpisode(id: 1, number: 1, title: "Movie")],
            startEpisodeID: 1,
            resolve: { _ in offers + [web] },
            store: nil
        )
        // Picked in Where to watch.
        session.pinnedStreamURL = offers[0].url
        let engine = FakePlaybackEngine()
        let player = PlayerSettings(defaults: UserDefaults(suiteName: "torrent-space-\(UUID().uuidString)")!)
        let model = PlayerModel(session: session, engine: engine, settings: player)
        model.autoTimers = false
        model.proxyURL = nil
        model.mirrorHealth = SharedMirrorHealth()
        model.streamMemory = StreamMemory(defaults: nil)
        // The small one gets no peers (no real swarm in tests); the big one goes through the real start (refused).
        var started: [String] = []
        model.startOffer = { url in
            started.append(url)
            if url == offers[0].url {
                return try await StreamOffers.start(offer: url)
            }
            throw TorrentStreamingError.failed("No peers found for this torrent")
        }
        await model.play(episode: session.episodes[0])
        // The picked torrent didn't start; Seeder's next one (fits) was tried, then again, then the web stream
        // with the reason on screen.
        #expect(model.triedStreams.contains(offers[0].url))
        while engine.loads.isEmpty {
            await Task.yield()
        }
        #expect(started == [offers[0].url, offers[1].url, offers[1].url])
        #expect(engine.loads.map(\.url) == [web.url])
        let reason = "P2P failed: No peers found for this torrent"
        #expect(model.toast?.hasPrefix(reason) == true)
        #expect(model.toast?.hasSuffix("· trying Castle…") == true)
        model.flash("Subtitles: English")
        #expect(model.toast?.hasPrefix("P2P failed") == true, "plain flashes don't cover the notice")

        // The web stream fails too: no torrent starts again on its own, and the dead end shows the reason, not a
        // spinner.
        engine.emit(.failed("HTTP 404"))
        #expect(model.isDeadEnd)
        #expect(!model.showsSpinner)
        #expect(started.count == 3)
        guard case let .failed(message) = model.phase else {
            Issue.record("no dead end")
            return
        }
        #expect(message == "None of the streams would play. HTTP 404")
        #expect(model.toast == nil, "the dead end says it; the notice goes")
    }

    @Test func theLoadingLineWhileATorrentOpens() {
        #expect(TorrentStreamStatus.loadingLine(nil) == "Getting torrent info…")
        var status = TorrentStreamStatus(phase: .findingPeers, peers: 0, seeders: 0, downBps: 0, have: 0, length: 0)
        #expect(TorrentStreamStatus.loadingLine(status) == "Getting torrent info…")
        status.length = 2_000_000_000
        status.peers = 2
        let size = ByteCountFormatter.string(fromByteCount: 2_000_000_000, countStyle: .file)
        #expect(TorrentStreamStatus.loadingLine(status) == "Finding peers (2)… · \(size)")
        status.phase = .streaming
        status.peers = 12
        status.have = 80_000_000
        #expect(TorrentStreamStatus.loadingLine(status) == "Buffering 4% of \(size) · 12 peers")
        status.phase = .failed
        status.error = "No peers found for this torrent"
        #expect(TorrentStreamStatus.loadingLine(status) == "No peers found for this torrent")
    }

    @Test func theRustLibraryIsLinked() {
        let capacity = 256
        var out = [CChar](repeating: 0, count: capacity)
        let id = yorin_torrent_open("not a hash", -1, nil, nil, 0, 0, nil, &out, capacity)
        #expect(id == 0)
        let message = out.withUnsafeBufferPointer { String(cString: $0.baseAddress!) }
        #expect(message.contains("info hash"))
        #expect(!yorin_torrent_status(987_654, nil, nil, 0))
    }
}
