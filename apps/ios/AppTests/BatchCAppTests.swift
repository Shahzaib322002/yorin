import Foundation
import MediaCore
import Testing
@testable import Tachiyomi

/// "Download from…" ordering and the Continue watching hides as the app keeps them.
@MainActor
struct DownloadChoiceTests {
    private let web = MediaStream(url: "https://a.example/1.mp4", label: "Add-on A")
    private let other = MediaStream(url: "https://b.example/2.mp4", label: "Add-on B")
    private let torbox = MediaStream(url: "yorin-torbox://abc:1", label: "TorBox · Seeder", container: .mp4)
    private let realdebrid = MediaStream(url: "yorin-realdebrid://abc:1", label: "Real-Debrid · Seeder", container: .mp4)
    private let magnet = MediaStream(url: "magnet:?xt=urn:btih:abc", label: "Seeder")
    private let preferences = StreamPreferences(kind: nil, rememberedLabel: nil, quality: nil, supportsMKV: false)

    @Test func pickedStreamGoesFirstAndTorrentsNever() {
        let order = MediaDownloadCenter.candidates(
            [web, other, torbox, realdebrid, magnet],
            picked: torbox,
            remembered: nil,
            preferences: preferences
        )
        #expect(order.first == torbox)
        #expect(!order.contains(magnet))
        #expect(Set(order.map(\.url)) == Set([web, other, torbox, realdebrid].map(\.url)))
    }

    @Test func rememberedSourceLeadsLaterEpisodes() {
        let order = MediaDownloadCenter.candidates(
            [web, other],
            picked: nil,
            remembered: "Add-on B",
            preferences: preferences
        )
        #expect(order.first == other)
    }

    @Test func onlyTorrentsExplainsItself() {
        let order = MediaDownloadCenter.candidates([magnet], picked: nil, remembered: nil, preferences: preferences)
        #expect(order.isEmpty)
        #expect(DownloadSources.unavailable([magnet]) == .onlyTorrents(1))
        let failure = MediaDownloadPreparer.Failure.unavailable(.onlyTorrents(1))
        #expect(failure.errorDescription?.contains("Torrents play peer to peer") == true)
    }

    @Test func downloadSourceMemory() throws {
        let defaults = try #require(UserDefaults(suiteName: "download-source-\(UUID().uuidString)"))
        let memory = DownloadSourceMemory(defaults: defaults)
        #expect(memory.label(mediaID: 4) == nil)
        memory.remember("Add-on A", mediaID: 4)
        #expect(DownloadSourceMemory(defaults: defaults).label(mediaID: 4) == "Add-on A")
        memory.forget(mediaID: 4)
        #expect(memory.label(mediaID: 4) == nil)
    }

    @Test func continueWatchingHidesPersist() throws {
        let defaults = try #require(UserDefaults(suiteName: "continue-hides-\(UUID().uuidString)"))
        let store = ContinueWatchingStore(defaults: defaults)
        store.undo(1)
        #expect(store.hides.hiddenAt.isEmpty)
        var hides = store.hides
        hides.hide(9, at: 100)
        #expect(hides.isHidden(9, lastWatched: 50))
        #expect(!hides.isHidden(9, lastWatched: 150))
    }
}
