import Foundation
import Testing
@testable import MediaCore

/// Opt-in torrent streaming: parsing add-on torrents, ranking them after web streams, the gate, the picker's states
/// and the VPN check (the desktop's yorin-torrent rules, on iOS).
struct StremioTorrentTests {
    static let sintel = "08ada5a7a6183aae1e09d831df6748d566095a10"

    private static let body = #"""
    {"streams":[
      {"name":"P2P\n2160p","title":"Show.S01E02.2160p.mkv\n👤 12 💾 9.1 GB",
       "infoHash":"08ADA5A7A6183AAE1E09D831DF6748D566095A10","fileIdx":3,
       "sources":["tracker:udp://tracker.example.org:1337/announce",
         "dht:08ada5a7a6183aae1e09d831df6748d566095a10"],
       "behaviorHints":{"filename":"Show.S01E02.2160p.mkv","bingeGroup":"p2p-2160","videoSize":9771000000}},
      {"name":"Magnet 720p","title":"Release 720p\nSeeders: 40",
       "url":"magnet:?xt=urn:btih:BCW2LJ5GDA5K4HQJ3AY56Z2I2VTASWQQ&dn=Sintel%20(2010)&tr=udp%3A%2F%2Fa.example%3A1%2Fannounce"
      },
      {"name":"Broken","infoHash":"nope"},
      {"name":"Web 720p","title":"Web\n1.1 GB","url":"https://cdn.example/a/720.mp4"}
    ]}
    """#

    private func mapped(_ addon: String = "Add-on") -> StremioStreamResult {
        StremioStreams.map(StremioParser.streams(Data(Self.body.utf8)), addonName: addon)
    }

    @Test func infoHashAndMagnetStreamsBecomeTorrents() throws {
        let result = mapped()
        #expect(result.hiddenTorrents == 3, "every torrent stream is counted, the broken one too")
        #expect(result.torrents.count == 2)
        // Torrents never reach what autoplay, failover and downloads use.
        #expect(result.streams.map(\.url) == ["https://cdn.example/a/720.mp4"])

        let pack = try #require(result.torrents.first)
        #expect(pack.infoHash == Self.sintel)
        #expect(pack.fileIdx == 3)
        #expect(pack.sources.first == "tracker:udp://tracker.example.org:1337/announce")
        #expect(pack.filename == "Show.S01E02.2160p.mkv")
        #expect(pack.quality == "2160p")
        #expect(pack.seeders == 12)
        #expect(pack.container == .mkv)
        #expect(pack.bingeGroup == "p2p-2160")
        #expect(pack.addonName == "Add-on")
        #expect(pack.detailLine == "Show.S01E02.2160p.mkv · 👤 12 💾 9.1 GB · MKV")

        let magnet = try #require(result.torrents.last)
        #expect(magnet.infoHash == Self.sintel, "base32 magnets are converted to hex")
        #expect(magnet.fileIdx == nil)
        #expect(magnet.sources == ["tracker:udp://a.example:1/announce"])
        #expect(magnet.name == "Sintel (2010)")
        #expect(magnet.quality == "720p")
        #expect(magnet.seeders == 40)
        #expect(magnet.container == .mkv, "no file name: played as MKV (mpv)")
        #expect(magnet.detailLine == "Release 720p · Seeders: 40 · MKV")
    }

    @Test func magnetsAndHashes() {
        #expect(TorrentMagnet.normalizeInfoHash("urn:btih:" + Self.sintel.uppercased()) == Self.sintel)
        #expect(TorrentMagnet.normalizeInfoHash("BCW2LJ5GDA5K4HQJ3AY56Z2I2VTASWQQ") == Self.sintel)
        #expect(TorrentMagnet.normalizeInfoHash(String(repeating: "g", count: 40)) == nil)
        #expect(TorrentMagnet.normalizeInfoHash("abc") == nil)
        let magnet = "magnet:?xt=urn:btih:\(Self.sintel)&dn=A+B&tr=udp%3A%2F%2Fx%3A1&tr=https%3A%2F%2Fy%2Fannounce"
        #expect(TorrentMagnet.infoHash(ofMagnet: magnet) == Self.sintel)
        #expect(TorrentMagnet.trackers(ofMagnet: magnet) == ["udp://x:1", "https://y/announce"])
        #expect(TorrentMagnet.displayName(ofMagnet: magnet) == "A B")
        #expect(TorrentMagnet.infoHash(ofMagnet: "https://example.com/?xt=urn:btih:\(Self.sintel)") == nil)
        #expect(TorrentMagnet.seeders("1080p 👤 7 ⚙️ x") == 7)
        #expect(TorrentMagnet.seeders("S: 15") == nil)
        #expect(TorrentMagnet.seeders("seeds 15") == 15)
        #expect(TorrentMagnet.seeders("nothing") == nil)
        let sized = StremioTorrent(infoHash: Self.sintel, filename: "a.mp4", videoSize: 1_500_000_000, addonName: "A")
        #expect(sized.container == .mp4)
        // The size in the device's locale ("1.5 GB", "1,5 GB").
        let size = ByteCountFormatter.string(fromByteCount: 1_500_000_000, countStyle: .file)
        #expect(sized.detailLine == "\(size) · MP4")
    }

    @Test func mergeDropsRepeatedTorrents() {
        let merged = StremioStreams.merge([mapped("One"), mapped("Two")])
        // Repeats aren't counted again: the two listed torrents plus each add-on's broken one (it can't be listed).
        #expect(merged.hiddenTorrents == 4)
        // Same hash, different file index: two streams; the magnet repeats the first add-on's.
        #expect(merged.torrents.map(\.addonName) == ["One", "One"])
        #expect(merged.torrents.map(\.key) == ["\(Self.sintel):3", "\(Self.sintel):-"])
    }

    @Test func debridStreamsRankBetweenWebAndP2P() {
        let web = { (addon: String, quality: String) in
            StremioPlayable(stream: MediaStream(url: "https://\(addon)/\(quality)", quality: quality, label: addon))
        }
        let torrent = { (addon: String, quality: String, seeders: Int?) in
            StremioTorrent(
                infoHash: Self.sintel,
                fileIdx: Int(quality.dropLast()),
                quality: quality,
                addonName: addon,
                seeders: seeders
            )
        }
        let groups = StremioStreamGroups.groups(
            playable: [web("Mixed", "720p")],
            torrents: [torrent("Mixed", "720p", 100)],
            torbox: [torrent("Mixed", "1080p", 1)],
            realDebrid: [torrent("Mixed", "2160p", 50)]
        )
        let mixed = groups[0].picks
        #expect(mixed.map(\.isTorrent) == [false, false, false, true], "web, TorBox, Real-Debrid, then P2P")
        #expect(mixed.map(\.quality) == ["720p", "1080p", "2160p", "720p"])
        guard case .torbox = mixed[1], case .realDebrid = mixed[2] else {
            Issue.record("expected TorBox then Real-Debrid picks")
            return
        }
        #expect(StreamPicker.facts(mixed[1], anime: false).kind == .debrid)
        #expect(StreamPicker.facts(mixed[2], anime: false).kind == .debrid)
        #expect(StreamPicker.facts(mixed[3], anime: false).kind == .p2p)
    }

    @Test func webStreamsRankAboveTorrents() {
        let web = { (addon: String, quality: String) in
            StremioPlayable(stream: MediaStream(url: "https://\(addon)/\(quality)", quality: quality, label: addon))
        }
        let torrent = { (addon: String, quality: String, seeders: Int?) in
            StremioTorrent(
                infoHash: Self.sintel,
                fileIdx: Int(quality.dropLast()),
                quality: quality,
                addonName: addon,
                seeders: seeders
            )
        }
        // "Torrents Only" comes first in add-on order and has the best quality; it still goes last.
        let groups = StremioStreamGroups.groups(
            playable: [web("Mixed", "720p"), web("Web", "480p"), web("Mixed", "1080p")],
            torrents: [
                torrent("Torrents Only", "2160p", 5),
                torrent("Mixed", "2160p", 1),
                torrent("Mixed", "720p", 100),
                torrent("Mixed", "2160p", 50),
            ]
        )
        #expect(groups.map(\.name) == ["Mixed", "Web", "Torrents Only"])
        let mixed = groups[0].picks
        #expect(mixed.map(\.isTorrent) == [false, false, true, true, true], "web streams before every torrent")
        #expect(mixed.map(\.quality) == ["1080p", "720p", "2160p", "2160p", "720p"])
        guard case let .torrent(best) = mixed[2] else {
            Issue.record("expected a torrent")
            return
        }
        #expect(best.seeders == 50, "same quality: most seeders first")
        #expect(groups[0].qualities == "1080p · 720p · 2160p")
        #expect(groups[2].hasTorrents && !groups[2].hasWeb)
        // Without torrents (off or blocked) the groups are the web ones only.
        #expect(StremioStreamGroups.groups(playable: [web("Web", "480p")], torrents: []).map(\.name) == ["Web"])
    }

    @Test func theGate() {
        #expect(TorrentAvailability.gate(enabled: false, requireVPN: true, vpnActive: true) == .off)
        #expect(TorrentAvailability.gate(enabled: false, requireVPN: false, vpnActive: false) == .off)
        #expect(TorrentAvailability.gate(enabled: true, requireVPN: true, vpnActive: false) == .needsVPN)
        #expect(TorrentAvailability.gate(enabled: true, requireVPN: true, vpnActive: true) == .allowed)
        #expect(TorrentAvailability.gate(enabled: true, requireVPN: false, vpnActive: false) == .allowed)
    }

    @Test func pickerStatesOffBlockedAndOn() {
        let result = mapped()
        let off = TorrentPickerState(result, availability: .off)
        #expect(off.torrents.isEmpty)
        #expect(off.hiddenLine == "3 torrent streams hidden")

        let blocked = TorrentPickerState(result, availability: .needsVPN)
        #expect(blocked.torrents.isEmpty)
        #expect(blocked.hiddenLine == "3 torrent streams hidden: connect a VPN to play them")

        let on = TorrentPickerState(result, availability: .allowed)
        #expect(on.torrents.count == 2)
        #expect(on.hiddenLine == "1 torrent stream hidden", "the one without a valid hash")

        // RD shows an add row for every hash when connected; only account-downloaded hashes are RD ⚡.
        let realdebrid = TorrentPickerState(
            result, availability: .allowed, realDebridCached: [Self.sintel], realDebridEnabled: true
        )
        #expect(realdebrid.torrents.count == 1, "the RD-downloaded hash is not duplicated as P2P")
        #expect(realdebrid.realDebrid.count == 2)
        #expect(realdebrid.realDebridCached == [Self.sintel])
        #expect(realdebrid.hiddenLine == "1 torrent stream hidden")
        // A hash ready in both services is listed once as TorBox; the other hash can still be added to RD.
        let both = TorrentPickerState(
            result,
            availability: .allowed,
            torBoxCached: [Self.sintel],
            torBoxEnabled: true,
            realDebridCached: [Self.sintel],
            realDebridEnabled: true
        )
        #expect(both.torbox.count == 2)
        #expect(both.realDebrid.count == 1)
        #expect(!both.realDebrid.contains { $0.infoHash == Self.sintel })
        #expect(both.hiddenLine == "1 torrent stream hidden")

        let none = StremioStreamResult()
        #expect(TorrentPickerState(none, availability: .off).hiddenLine == nil)
        #expect(TorrentPickerState(none, availability: .needsVPN).hiddenLine == nil)
        #expect(TorrentPickerState(none, availability: .allowed).hiddenLine == nil)
        // Only broken torrents: blocked keeps the plain line (nothing to unlock).
        var broken = StremioStreamResult()
        broken.hiddenTorrents = 2
        #expect(TorrentPickerState(broken, availability: .needsVPN).hiddenLine == "2 torrent streams hidden")
    }

    @Test func vpnDetectionFromScopedProxySettings() {
        // CFNetworkCopySystemProxySettings() shapes, as iOS returns them.
        let noVPN: [String: Any] = [
            "HTTPEnable": 0,
            "__SCOPED__": ["en0": ["HTTPEnable": 0], "pdp_ip0": ["HTTPEnable": 0]],
        ]
        let check = VPNDetector.check(proxySettings: noVPN)
        #expect(!check.active)
        #expect(check.interface == nil)

        let wireGuard: [String: Any] = ["__SCOPED__": ["en0": 1, "pdp_ip0": 1, "utun4": 1]]
        #expect(VPNDetector.check(proxySettings: wireGuard) == VPNDetector.Check(active: true, interface: "utun4"))
        let ikev2: [String: Any] = ["__SCOPED__": ["ipsec0": 1, "en0": 1]]
        #expect(VPNDetector.check(proxySettings: ikev2).interface == "ipsec0")
        let l2tp: [String: Any] = ["__SCOPED__": ["ppp0": 1]]
        #expect(VPNDetector.check(proxySettings: l2tp).active)
        let openVPN: [String: Any] = ["__SCOPED__": ["tun0": 1, "en0": 1]]
        #expect(VPNDetector.check(proxySettings: openVPN).interface == "tun0")
        let tap: [String: Any] = ["__SCOPED__": ["TAP1": 1]]
        #expect(VPNDetector.check(proxySettings: tap).active)

        // Look-alikes and missing data are not a VPN.
        let lookalikes: [String: Any] = ["__SCOPED__": ["en0": 1, "bridge100": 1, "awdl0": 1, "llw0": 1]]
        #expect(!VPNDetector.check(proxySettings: lookalikes).active)
        #expect(!VPNDetector.check(proxySettings: ["HTTPEnable": 1]).active)
        #expect(!VPNDetector.check(proxySettings: nil).active)
        #expect(!VPNDetector.check(proxySettings: ["__SCOPED__": "garbage"]).active)
    }

    @Test func debugFixtureHasAPlayableTorrent() throws {
        let response = try #require(StremioFixture.response(for: "https://fixture.yorin.invalid/stream/movie/tt1.json"))
        let result = StremioStreams.map(StremioParser.streams(response.body), addonName: "Test Streams")
        #expect(result.torrents.map(\.infoHash) == [Self.sintel, "0000000000000000000000000000000000000002"])
        #expect(result.torrents.first?.container == .mp4)
    }

    /// Seeder's own line for "Way of the Warrior Kid" in 4K (no `videoSize`): the size comes from its text, and a
    /// phone with 8.1 GB free can't take it (the engine's 1 GiB margin).
    @Test func aTorrentThatDoesntFitIsKnownBeforeItStarts() throws {
        let body = #"""
        {"streams":[{"name":"Seeder\n4k DV | HDR",
          "title":"Way of the Warrior Kid 2026 2160p WEB-DL DV HDR H265-FLUX\n👤 222 💾 18.24 GB ⚙️ EXT",
          "infoHash":"06cb569f6e68727a7bdb66d47db47687202f9df3","fileIdx":0,
          "behaviorHints":{"filename":"Way.of.the.Warrior.Kid.2026.2160p.DV.HDR.H.265-FLUX.mkv"}}]}
        """#
        let torrent = try #require(StremioStreams.map(StremioParser.streams(Data(body.utf8)), addonName: "Seeder")
            .torrents.first)
        #expect(torrent.videoSize == nil)
        let size = try #require(TorrentSpace.size(of: torrent))
        #expect(size == Int64(18.24 * 1024 * 1024 * 1024))
        let free: Int64 = 8_100_000_000
        #expect(!TorrentSpace.fits(size, free: free))
        #expect(TorrentSpace.tooBigLine(size: size, free: free) == "Too big · needs 19.6 GB, 8.1 GB free")
        #expect(TorrentSpace.message(size: 23_400_000_000, free: free)
            == "Not enough free space for this video (23.4 GB, 8.1 GB free). Free up space or pick a smaller file.")

        // The margin stays free; `videoSize` wins over the text; unknown sizes or free space never block.
        let gib: Int64 = 1024 * 1024 * 1024
        #expect(TorrentSpace.fits(2 * gib, free: 3 * gib))
        #expect(!TorrentSpace.fits(2 * gib + 1, free: 3 * gib))
        #expect(TorrentSpace.fits(nil, free: 1))
        #expect(TorrentSpace.fits(80 * gib, free: nil))
        var sized = torrent
        sized.videoSize = 1_000
        #expect(TorrentSpace.size(of: sized) == 1_000)
        #expect(TorrentSpace.sizeInText("👤 12 💾 980.52 MB ⚙️ UIndex") == Int64(980.52 * 1024 * 1024))
        #expect(TorrentSpace.sizeInText("Release 1080p") == nil)
    }
}
