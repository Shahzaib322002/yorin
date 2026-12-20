import Foundation
@testable import SourceRuntime
import Testing

/// Aniyomi extensions on this iPhone as in-process add-ons: the same ids, catalogs, metas and streams as Yorin
/// Server's AniyomiAddons.kt.
struct LocalAniyomiAddonsTests {
    private static let pkg = "app.yorin.example.aniyomi"
    private static let ext = LocalInstalledExtension(
        pkgName: pkg, name: "Aniyomi: Example Anime", versionName: "14.3", versionCode: 3, libVersion: 14, lang: "all",
        sources: [
            LocalSourceInfo(id: "11", name: "Example Anime", lang: "en", supportsLatest: true, pkgName: pkg, baseUrl: nil),
            LocalSourceInfo(id: "12", name: "Example Anime", lang: "ja", supportsLatest: false, pkgName: pkg, baseUrl: nil),
        ],
        family: "anime"
    )

    private func addons(_ answers: [String: String]) -> (LocalAniyomiAddons, LocalExtensionTests.FakeHost) {
        let host = LocalExtensionTests.FakeHost(answers)
        return (LocalAniyomiAddons(host: host) { [Self.ext] }, host)
    }

    private func object(_ reply: LocalAniyomiAddons.Reply) throws -> [String: Any] {
        try JSONSerialization.jsonObject(with: reply.body) as? [String: Any] ?? [:]
    }

    @Test func idsRoundTrip() {
        let id = LocalAniyomiAddons.encode(pkg: Self.pkg, sourceID: "11", url: "/anime/1?x=ü")
        #expect(id.hasPrefix("aniyomi:\(Self.pkg):11:"))
        #expect(!id.contains("=") && !id.contains("+") && !id.contains("/"))
        let decoded = LocalAniyomiAddons.decode(pkg: Self.pkg, id: id)
        #expect(decoded?.sourceID == "11")
        #expect(decoded?.url == "/anime/1?x=ü")
        #expect(LocalAniyomiAddons.decode(pkg: "other", id: id) == nil)
        #expect(LocalAniyomiAddons.decode(pkg: Self.pkg, id: "aniyomi:\(Self.pkg):x1:AA") == nil)
    }

    @Test func manifestHasACatalogPerSourceAndKind() async throws {
        let (addons, _) = addons([:])
        let manifest = try await object(addons.handle(LocalAniyomiAddons.manifestURL(pkg: Self.pkg)))
        #expect(manifest["id"] as? String == "app.yorin.aniyomi.\(Self.pkg)")
        #expect(manifest["version"] as? String == "14.3.0")
        #expect(manifest["types"] as? [String] == ["series"])
        let catalogs = manifest["catalogs"] as? [[String: Any]] ?? []
        #expect(catalogs.map { $0["id"] as? String } == ["11-popular", "11-latest", "11-search", "12-popular", "12-search"])
        #expect(catalogs.first?["name"] as? String == "Example Anime (EN): Popular")
        let missing = await addons.handle(LocalAniyomiAddons.manifestURL(pkg: "nope"))
        #expect(missing.status == 404)
    }

    @Test func catalogMetaAndStreams() async throws {
        let (addons, host) = addons([
            "anime.search": #"{"result":{"animes":[{"url":"/anime/7","title":"Found","thumbnailUrl":"http://x/c.jpg"}],"hasNextPage":false}}"#,
            "anime.details": #"{"result":{"url":"/anime/7","title":"Show 7","description":"A show.","genre":"Action, Comedy","seasonNumber":-1}}"#,
            "anime.episodes": #"{"result":[{"url":"/watch/7-2","name":"Episode 2","episodeNumber":2,"dateUpload":1767225600000},{"url":"/watch/7-1","name":"Episode 1","episodeNumber":-1}]}"#,
            "anime.videos": #"{"result":[{"url":"http://cdn/7/1080.m3u8","quality":"1080p","headers":{"referer":"http://site/","X-Example-Stream":"1"},"subtitles":[{"url":"http://cdn/7.en.vtt","lang":"English"}]},{"url":"","quality":"none","headers":{}}]}"#,
        ])
        let base = "yorin-local://aniyomi/\(Self.pkg)"
        let catalog = try await object(addons.handle("\(base)/catalog/series/11-search/search=a%20b&skip=0.json"))
        let metas = catalog["metas"] as? [[String: Any]] ?? []
        #expect(metas.count == 1)
        #expect(host.calls.first?.1["query"] as? String == "a b")
        let id = try #require(metas.first?["id"] as? String)
        #expect(LocalAniyomiAddons.decode(pkg: Self.pkg, id: id)?.url == "/anime/7")

        let meta = try await object(addons.handle("\(base)/meta/series/\(id).json"))["meta"] as? [String: Any]
        #expect(meta?["name"] as? String == "Show 7")
        #expect(meta?["genres"] as? [String] == ["Action", "Comedy"])
        let videos = meta?["videos"] as? [[String: Any]] ?? []
        #expect(videos.map { $0["episode"] as? Int } == [2, 1])
        #expect(videos.map { $0["season"] as? Int } == [1, 1])
        #expect(videos.first?["released"] as? String == "2026-01-01T00:00:00Z")

        let episode = try #require(videos.first?["id"] as? String)
        let streams = try await object(addons.handle("\(base)/stream/series/\(episode).json"))["streams"] as? [[String: Any]]
        #expect(streams?.count == 1)
        let hints = streams?.first?["behaviorHints"] as? [String: Any]
        #expect(hints?["notWebReady"] as? Bool == true)
        let request = (hints?["proxyHeaders"] as? [String: Any])?["request"] as? [String: String]
        #expect(request == ["Referer": "http://site/", "X-Example-Stream": "1"])
        let subtitles = streams?.first?["subtitles"] as? [[String: Any]]
        #expect(subtitles?.first?["lang"] as? String == "eng")
    }

    @Test func languageCodes() {
        #expect(LocalAniyomiAddons.languageCode("en") == "eng")
        #expect(LocalAniyomiAddons.languageCode("spa") == "spa")
        #expect(LocalAniyomiAddons.languageCode("Spanish (Latin America)") == "spa")
        #expect(LocalAniyomiAddons.languageCode("Klingonese") == "Klingonese")
    }
}
