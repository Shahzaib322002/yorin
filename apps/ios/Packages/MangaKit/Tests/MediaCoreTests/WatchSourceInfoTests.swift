import MediaCore
import Testing

struct WatchSourceInfoTests {
    @Test func iconPicksFirstUsableAddress() {
        #expect(WatchSourceInfo.icon(from: [nil, "", "  ", "not a url", "https://x.test/a.png", "https://y.test/b.png"])
            == "https://x.test/a.png")
        #expect(WatchSourceInfo.icon(from: ["ftp://x.test/a.png", "javascript:alert(1)", "http://"]) == nil)
        #expect(WatchSourceInfo.icon(from: [" https://x.test/a.png "]) == "https://x.test/a.png")
        #expect(WatchSourceInfo.icon(from: ["file:///tmp/icon.png"]) == "file:///tmp/icon.png")
        #expect(WatchSourceInfo.icon(from: []) == nil)
    }

    @Test func everyKindHasASymbol() {
        let symbols = WatchSourceKind.allCases.map(\.symbolName)
        #expect(Set(symbols).count == symbols.count)
        #expect(!symbols.contains(""))
    }

    @Test func matchesAStreamLabelToItsSource() {
        let sources = [
            WatchSourceInfo(name: "AnimeUnity", kind: .cloudStream, iconURL: "https://x.test/au.png"),
            WatchSourceInfo(name: "Seeder", kind: .stremio),
        ]
        #expect(WatchSourceInfo.match(provider: "animeunity", in: sources)?.kind == .cloudStream)
        #expect(WatchSourceInfo.match(provider: "Seeder · P2P", in: sources)?.name == "Seeder")
        #expect(WatchSourceInfo.match(provider: nil, in: sources) == nil)
        #expect(WatchSourceInfo.match(provider: "Other", in: sources) == nil)
    }

    @Test func playingLabelAndSpokenForm() {
        let info = WatchSourceInfo(name: "AnimeUnity", kind: .cloudStream)
        #expect(info.playingLabel == "AnimeUnity · CloudStream")
        #expect(info.playingSpoken == "Playing from AnimeUnity, CloudStream")
        let plain = WatchSourceInfo(name: "Local copy", kind: nil)
        #expect(plain.playingLabel == "Local copy")
        #expect(plain.playingSpoken == "Playing from Local copy")
    }

    @Test func unknownProviderStillShowsItsName() {
        let shown = WatchSourceInfo.playing(provider: "Mystery · P2P", in: [])
        #expect(shown == WatchSourceInfo(name: "Mystery", kind: nil))
        #expect(WatchSourceInfo.playing(provider: "", in: []) == nil)
    }

    @Test func prefetchListKeepsUsableIconsOnceInOrder() {
        let urls = WatchSourceInfo.prefetchURLs([
            "https://a.example/1.png", nil, "", "not a url", "https://b.example/2.png", " https://a.example/1.png ",
            "ftp://c.example/3.png",
        ])
        #expect(urls == ["https://a.example/1.png", "https://b.example/2.png"])
    }
}
