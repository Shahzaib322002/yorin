import Foundation
import Testing
@testable import MediaCore

/// SkyStream repositories read into the Yorin form (`docs/CLOUDSTREAM_SKYSTREAM.md`, "Adding a repository"). The
/// shared cases (`contracts/fixtures/skystream/cases.json`) run in MediaRuntimeTests (`SkyStreamFixtureTests`).
struct SkyStreamTests {
    private func object(_ text: String) throws -> [String: Any] {
        try #require(JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any])
    }

    @Test func repositoriesListsAndManifestsAreToldApart() {
        let repo = SkyStream.classify(
            url: "https://r.example.test/x/repo.json",
            body: Data(#"{"name":"R","pluginLists":["https://r.example.test/p.json"," dist/q.json","ftp://no"]}"#.utf8)
        )
        #expect(repo == .repository(
            name: "R",
            description: nil,
            lists: ["https://r.example.test/p.json", "https://r.example.test/x/dist/q.json"]
        ))
        #expect(SkyStream.classify(url: "https://r.example.test/p.json", body: Data(#"[{"packageName":"a.b"}]"#.utf8))
            == .list(count: 1))
        #expect(SkyStream.classify(url: "https://r.example.test/p.json", body: Data(#"[{"url":"x/A.cs3"}]"#.utf8))
            == .list(count: 1))
        #expect(SkyStream.classify(url: "https://r.example.test/m.json", body: Data(#"{"scrapers":[]}"#.utf8))
            == .nuvio)
        #expect(SkyStream.classify(url: "https://r.example.test/m.json", body: Data(#"[{"id":"a"}]"#.utf8)) == .nuvio)
        #expect(SkyStream.classify(url: "https://r.example.test/m.json", body: Data("not json".utf8)) == .nuvio)
        #expect(SkyStream.isCloudStreamLink(" CloudStreamRepo://r.example.test/repo.json"))
        #expect(!SkyStream.isCloudStreamLink("https://r.example.test/repo.json"))
    }

    @Test func categoriesMapToTypes() {
        #expect(SkyStream.types(categories: []) == [.movie, .tv])
        #expect(SkyStream.types(categories: ["Movie", "TV Series"]) == [.movie, .tv])
        #expect(SkyStream.types(categories: ["Asian-Drama"]) == [.tv])
        #expect(SkyStream.types(categories: ["k_drama", "Documentary"]) == [.tv])
        #expect(SkyStream.types(categories: ["FILM"]) == [.movie])
        #expect(SkyStream.types(categories: ["Anime", "Live"]) == nil)
    }

    @Test func idsKeepOnlySafeCharacters() {
        #expect(SkyStream.safeID("com.example.site") == "com.example.site")
        #expect(SkyStream.safeID("Feed Two!") == "FeedTwo")
        #expect(SkyStream.safeID("é-x_y") == "-x_y")
        #expect(SkyStream.safeID(String(repeating: "a", count: 150)).count == 100)
    }

    @Test func theYorinFormIsANuvioManifest() throws {
        let entries: [Any] = try [
            object("""
            {"packageName":"com.example.site","name":"Site","version":3,"baseUrl":"https://site.example.test",
             "authors":["A","B"],"languages":["en"],"categories":["Movie"],"iconUrl":"https://i.example.test/i.png",
             "description":"D","url":"https://r.example.test/dist/com.example.site.sky"}
            """),
            object(#"{"name":"CS","internalName":"CS","url":"https://r.example.test/CS.cs3"}"#),
            object(#"{"packageName":"com.example.anime","categories":["Anime"],"url":"https://r.example.test/a.sky"}"#),
            object(#"{"packageName":"com.example.nourl"}"#),
            object("""
            {"packageName":"com.example.bundle","name":"Bundle","url":"https://r.example.test/b.sky",
             "providers":[{"id":"one","name":"One","baseUrl":"https://one.example.test"},{"id":"Two 2"},{"name":"x"}]}
            """),
            object(#"{"packageName":"com.example.site","name":"Again","url":"https://r.example.test/again.sky"}"#),
            "junk",
        ]
        let text = try SkyStream.yorinForm(
            repoURL: "https://r.example.test/repo.json",
            name: nil,
            description: "Desc",
            entries: entries
        )
        let manifest = try NuvioManifest.parse(text)
        #expect(manifest.name == "r.example.test")
        #expect(manifest.description == "Desc")
        #expect(manifest.isSkyStream)
        #expect(manifest.providers.map(\.id) == ["com.example.site", "com.example.bundle.one", "com.example.bundle.Two2"])
        let site = manifest.providers[0]
        #expect(site.name == "Site" && site.version == "3" && site.author == "A, B")
        #expect(site.supportedTypes == [.movie])
        #expect(site.filename == "https://r.example.test/dist/com.example.site.sky")
        #expect(site.logo == "https://i.example.test/i.png")
        #expect(site.contentLanguage == ["en"])
        let injected = try object(#require(site.skystreamJSON))
        #expect(injected["url"] == nil && injected["baseUrl"] as? String == "https://site.example.test")
        #expect((injected["version"] as? NSNumber)?.intValue == 3)
        let one = try object(#require(manifest.providers[1].skystreamJSON))
        #expect(manifest.providers[1].name == "One" && manifest.providers[1].supportedTypes == [.movie, .tv])
        #expect(one["baseUrl"] as? String == "https://one.example.test" && one["providerId"] == nil)
        let two = try object(#require(manifest.providers[2].skystreamJSON))
        #expect(manifest.providers[2].name == "Two 2" && two["providerId"] as? String == "Two 2")
        #expect(two["name"] as? String == "Bundle")
    }

    @Test func repositoriesWithoutUsablePluginsFail() throws {
        let cs = try object(#"{"name":"CS","url":"https://r.example.test/CS.cs3","apiVersion":1}"#)
        let anime = try object(#"{"packageName":"a","categories":["Anime"],"url":"https://r.example.test/a.sky"}"#)
        let form = { (entries: [Any]) in
            try SkyStream.yorinForm(repoURL: "https://r.example.test/repo.json", name: "R", description: nil, entries: entries)
        }
        #expect(throws: NuvioManifestError.cloudStream) { try form([cs]) }
        #expect(throws: NuvioManifestError.noMediaPlugins) { try form([anime]) }
        #expect(throws: NuvioManifestError.cloudStream) { try form([cs, anime]) }
        #expect(throws: NuvioManifestError.invalid("the repository lists no plugins")) { try form([]) }
        #expect(NuvioManifestError.cloudStream.localizedDescription == "This is a CloudStream repository. CloudStream "
            + "extensions are Android code made for the CloudStream app, and Yorin can't run them. Yorin runs Nuvio "
            + "and SkyStream plugins.")
        #expect(NuvioManifestError.noMediaPlugins.localizedDescription
            == "This repository has no plugins for movies or TV shows")
    }

    @Test func loadingReadsListsAndKeepsNuvioManifests() async throws {
        let files: [String: String] = [
            "https://r.example.test/repo.json": #"{"name":"R","pluginLists":["a.json","b.json","c.json"]}"#,
            "https://r.example.test/a.json": #"[{"packageName":"p.one","url":"https://r.example.test/one.sky"}]"#,
            "https://r.example.test/b.json": #"{"not":"a list"}"#,
            "https://r.example.test/n/manifest.json": #"{"name":"N","scrapers":[{"id":"x","filename":"x.js"}]}"#,
            "https://r.example.test/bad.json": #"{"pluginLists":["missing.json"]}"#,
        ]
        let fetch: SkyStream.Fetch = { url in
            guard let body = files[url] else { throw URLError(.fileDoesNotExist) }
            return Data(body.utf8)
        }
        let repo = try await SkyStream.loadRepository("r.example.test/repo.json", fetch: fetch)
        #expect(repo.url == "https://r.example.test/repo.json")
        #expect(repo.manifest.name == "R" && repo.manifest.providers.map(\.id) == ["p.one"])
        let nuvio = try await SkyStream.loadRepository("https://r.example.test/n/", fetch: fetch)
        #expect(nuvio.manifest.format == nil && nuvio.text == files["https://r.example.test/n/manifest.json"])
        await #expect(throws: NuvioManifestError.cloudStream) {
            try await SkyStream.loadRepository("cloudstreamrepo://r.example.test/repo.json", fetch: fetch)
        }
        await #expect(throws: NuvioManifestError.self) {
            try await SkyStream.loadRepository("https://r.example.test/bad.json", fetch: fetch)
        }
        await #expect(throws: NuvioManifestError.self) {
            try await SkyStream.loadRepository("https://r.example.test/gone.json", fetch: fetch)
        }
    }

    @Test func gitHubPagesAndBundlesBecomeRepositories() async throws {
        #expect(SkyStream.gitHubCandidates("https://github.com/o/r") == [
            "https://raw.githubusercontent.com/o/r/HEAD/repo.json",
            "https://raw.githubusercontent.com/o/r/HEAD/manifest.json",
            "https://raw.githubusercontent.com/o/r/HEAD/mega_repo.json",
        ])
        #expect(SkyStream.gitHubCandidates("github.com/o/r.git/")?.first == "https://raw.githubusercontent.com/o/r/HEAD/repo.json")
        #expect(SkyStream.gitHubCandidates("https://github.com/o/r/tree/dev")?.first
            == "https://raw.githubusercontent.com/o/r/dev/repo.json")
        #expect(SkyStream.gitHubCandidates("https://github.com/o/r/blob/main/repo.json") == nil)
        #expect(SkyStream.gitHubCandidates("https://r.example.test/repo.json") == nil)

        let files: [String: String] = [
            "https://raw.githubusercontent.com/o/r/HEAD/manifest.json":
                #"{"name":"N","scrapers":[{"id":"x","filename":"x.js"}]}"#,
            "https://b.example.test/mega.json":
                #"{"name":"B","repos":["https://b.example.test/one/repo.json","two/manifest.json","https://b.example.test/gone.json"]}"#,
            "https://b.example.test/one/repo.json": #"{"name":"One","pluginLists":["list.json"]}"#,
            "https://b.example.test/one/list.json": #"[{"packageName":"p.one","url":"https://b.example.test/one.sky"}]"#,
            "https://b.example.test/two/manifest.json": #"{"name":"Two","scrapers":[{"id":"y","filename":"y.js"}]}"#,
            "https://b.example.test/empty.json": #"{"repos":[]}"#,
        ]
        let fetch: SkyStream.Fetch = { url in
            guard let body = files[url] else { throw URLError(.fileDoesNotExist) }
            return Data(body.utf8)
        }
        let page = try await SkyStream.loadRepositories("https://github.com/o/r", fetch: fetch)
        #expect(page.map(\.link) == ["https://raw.githubusercontent.com/o/r/HEAD/manifest.json"])
        #expect(try page.first?.result.get().manifest.name == "N")

        let bundle = try await SkyStream.loadRepositories("https://b.example.test/mega.json", fetch: fetch)
        #expect(bundle.map(\.link) == [
            "https://b.example.test/one/repo.json", "https://b.example.test/two/manifest.json",
            "https://b.example.test/gone.json",
        ])
        #expect(try bundle[0].result.get().manifest.providers.map(\.id) == ["p.one"])
        #expect(try bundle[1].result.get().manifest.name == "Two")
        #expect((try? bundle[2].result.get()) == nil)

        await #expect(throws: NuvioManifestError.self) {
            try await SkyStream.loadRepositories("https://github.com/o/missing", fetch: fetch)
        }
        await #expect(throws: NuvioManifestError.self) {
            try await SkyStream.loadRepositories("https://b.example.test/empty.json", fetch: fetch)
        }
    }

    @Test func theTitleHintEncodesAsTheRunGlobal() throws {
        let hint = SkyStreamTitle(title: "Example Movie", year: 2020, tmdbId: "1001")
        let data = try JSONEncoder().encode(hint)
        let object = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
        #expect(object["title"] as? String == "Example Movie")
        #expect((object["year"] as? NSNumber)?.intValue == 2020)
        #expect(object["tmdbId"] as? String == "1001")
        #expect(object["originalTitle"] == nil && object["imdbId"] == nil)
        #expect(!SkyStreamTitle(title: "  ").isUsable)
    }
}
