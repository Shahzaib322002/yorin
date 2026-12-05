import Foundation
import Testing
@testable import MediaCore

/// Nuvio-format plugin repositories and streams against the shared fixtures (`contracts/fixtures/nuvio`,
/// `docs/NUVIO_PLUGINS.md`). Running the providers is in MediaRuntimeTests (`NuvioFixtureTests`).
struct NuvioTests {
    private func cases() throws -> [String: Any] {
        try Fixtures.json("nuvio/cases.json")
    }

    @Test func theManifestReadsAsTheCasesSay() throws {
        let cases = try cases()
        let want = try #require(cases["manifest"] as? [String: Any])
        let manifestURL = try NuvioManifest.manifestURL(#require(cases["repoLink"] as? String))
        #expect(manifestURL == cases["manifestUrl"] as? String)
        let manifest = try NuvioManifest.parse(Fixtures.data("nuvio/repo/manifest.json"))
        #expect(manifest.name == want["name"] as? String)
        #expect(manifest.version == want["version"] as? String)
        #expect(manifest.providers.map(\.id) == want["providerIds"] as? [String])
        for (id, url) in want["providerUrls"] as? [String: String] ?? [:] {
            let entry = try #require(manifest.providers.first { $0.id == id })
            #expect(NuvioManifest.providerURL(manifestURL: manifestURL, filename: entry.filename) == url)
        }
        let list = { (key: String) in want[key] as? [String] ?? [] }
        for p in manifest.providers {
            #expect(!p.enabled == list("offByRepository").contains(p.id), "\(p.id)")
            #expect(p.disabled(on: "desktop") == list("notOnDesktop").contains(p.id), "\(p.id)")
            let phones = p.disabled(on: "ios") || p.disabled(on: "android")
            #expect(phones == list("notOnPhones").contains(p.id), "\(p.id)")
            #expect(p.wantsSeries == list("series").contains(p.id), "\(p.id)")
            #expect(!p.supports(.tv) == list("moviesOnly").contains(p.id), "\(p.id)")
        }
    }

    @Test func linksBecomeManifestURLs() throws {
        #expect(try NuvioManifest.manifestURL("https://repo.example.test/plugins/")
            == "https://repo.example.test/plugins/manifest.json")
        #expect(try NuvioManifest.manifestURL("https://repo.example.test/plugins")
            == "https://repo.example.test/plugins/manifest.json")
        #expect(try NuvioManifest.manifestURL("https://repo.example.test/x/manifest.json#top")
            == "https://repo.example.test/x/manifest.json")
        #expect(try NuvioManifest.manifestURL("repo.example.test/p?ref=main")
            == "https://repo.example.test/p/manifest.json?ref=main")
        #expect(try NuvioManifest.manifestURL("https://github.com/someone/plugins/blob/main/manifest.json")
            == "https://raw.githubusercontent.com/someone/plugins/main/manifest.json")
        #expect(throws: NuvioManifestError.scheme) { try NuvioManifest.manifestURL("ftp://repo.example.test/m.json") }
    }

    @Test func providerFilesResolveAgainstTheManifest() {
        let m = "https://repo.example.test/plugins/manifest.json"
        #expect(NuvioManifest.providerURL(manifestURL: m, filename: "providers/a.js")
            == "https://repo.example.test/plugins/providers/a.js")
        #expect(NuvioManifest.providerURL(manifestURL: m, filename: "/providers/a.js")
            == "https://repo.example.test/plugins/providers/a.js")
        #expect(NuvioManifest.providerURL(
            manifestURL: "https://repo.example.test/p/manifest.json?token=1",
            filename: "a.js"
        )
            == "https://repo.example.test/p/a.js")
        #expect(NuvioManifest.providerURL(manifestURL: m, filename: "https://cdn.example.test/b.js")
            == "https://cdn.example.test/b.js")
        #expect(NuvioManifest.providerURL(manifestURL: m, filename: "file:///etc/passwd") == nil)
        #expect(NuvioManifest.providerURL(manifestURL: m, filename: "../../secret.js") == nil)
    }

    @Test func manifestsParseLeniently() throws {
        let m = try NuvioManifest.parse("""
        {"name":"Repo","version":"1.0.0","scrapers":[
            {"id":"a","name":"A","filename":"providers/a.js","supportedTypes":["movie","series"],
             "supportedFormats":["mkv"],"disabledPlatforms":["ios"]},
            {"id":"b","name":"B","supportedPlatforms":["android"]},
            {"id":"a","name":"Again","filename":"x.js"},
            {"id":"bad id!","name":"X","filename":"x.js"},
            {"id":"c","name":"C","filename":"c.js","enabled":false}
        ]}
        """)
        #expect(m.providers.map(\.id) == ["a", "b", "c"])
        let a = m.providers[0]
        #expect(a.wantsSeries && a.supports(.tv) && a.supports(.movie))
        #expect(a.mediaTypeArgument(.tv) == "series")
        #expect(a.formats == ["mkv"])
        #expect(a.disabled(on: "ios") && !a.disabled(on: "android"))
        #expect(m.providers[1].filename == "b.js")
        #expect(m.providers[1].disabled(on: "ios"))
        #expect(!m.providers[2].enabled)
        #expect(try NuvioManifest.parse(#"[{"id":"x"}]"#).providers.map(\.id) == ["x"])
        #expect(throws: NuvioManifestError.self) { try NuvioManifest.parse(#"{"name":"no list"}"#) }
    }

    @Test func streamsNormaliseLeniently() throws {
        let hash = "0123456789abcdef0123456789abcdef01234567"
        let streams = try NuvioStreams.normalize(json: """
        [null, 42, "https://a.example.test/x.mp4",
         {"name":"A","url":"https://cdn.example.test/a.m3u8","quality":"1080p",
          "headers":{"Referer":"https://site.example.test/","Range":"bytes=0-","X-N":5}},
         {"url":"https://cdn.example.test/b.mp4",
          "behaviorHints":{"proxyHeaders":{"request":{"Origin":"https://o.example.test"}}}},
         {"url":"magnet:?xt=urn:btih:\(hash.uppercased())&tr=udp%3A%2F%2Ftracker.example.test%3A80","fileIdx":2},
         {"infoHash":"\(hash)"},
         {"url":"javascript:alert(1)"}, {"url":"file:///etc/passwd"}, {"name":"no url"},
         {"name":"Good","title":"[object Object]","url":{"url":"https://cdn.example.test/good.mp4"}}]
        """)
        #expect(streams.count == 5)
        #expect(streams[0].headers == ["Referer": "https://site.example.test/", "X-N": "5"])
        #expect(streams[1].headers == ["Origin": "https://o.example.test"])
        #expect(streams[2].infoHash == hash)
        #expect(streams[2].url == "magnet:?xt=urn:btih:\(hash)&so=2")
        #expect(streams[2].sources == ["tracker:udp://tracker.example.test:80"])
        #expect(streams[3].url == "magnet:?xt=urn:btih:\(hash)")
        #expect(streams[4].url == "https://cdn.example.test/good.mp4" && streams[4].title == nil)
        #expect(throws: NuvioStreamsError.self) { try NuvioStreams.normalize(json: "{}") }
    }

    @Test func qualityAndSize() {
        #expect(NuvioStreams.qualityLabel("1080p") == "1080p")
        #expect(NuvioStreams.qualityLabel("4K HDR") == "2160p")
        #expect(NuvioStreams.qualityLabel("720") == "720p")
        #expect(NuvioStreams.qualityLabel("Auto") == nil)
        #expect(NuvioStreams.sizeBytes("1.5 GB") == 1_610_612_736)
        #expect(NuvioStreams.sizeBytes("700MB") == 734_003_200)
        #expect(NuvioStreams.sizeBytes("12345") == 12345)
        #expect(NuvioStreams.sizeBytes("big") == nil)
    }

    @Test func pluginStreamsPlayLikeAddonStreams() {
        let stream = NuvioStream(
            url: "https://cdn.example.test/a.m3u8",
            name: "Provider A",
            title: "Example Movie (2020)\nServer 1",
            quality: "1080",
            size: "1.4 GB",
            headers: ["Referer": "https://embed.example.test/"]
        )
        let result = NuvioStreams.result([stream], providerName: "Plugin")
        let playable = result.playable[0]
        #expect(playable.stream.quality == "1080p")
        #expect(playable.stream.label == "Plugin")
        #expect(playable.stream.headers["Referer"] == "https://embed.example.test/")
        #expect(playable.detail?.contains("1.4 GB") == true)
        #expect(playable.videoSize == 1_503_238_553)
        #expect(result.torrents.isEmpty)
    }

    @Test func pluginTorrentsAreKeptApart() {
        let hash = "0123456789abcdef0123456789abcdef01234567"
        let stream = NuvioStream(url: "magnet:?xt=urn:btih:\(hash)", quality: "4K", infoHash: hash, seeders: 42)
        let result = NuvioStreams.result([stream], providerName: "Plugin")
        #expect(result.playable.isEmpty)
        #expect(result.hiddenTorrents == 1)
        #expect(result.torrents.first?.infoHash == hash)
        #expect(result.torrents.first?.seeders == 42)
        #expect(result.torrents.first?.quality == "2160p")
    }
}
