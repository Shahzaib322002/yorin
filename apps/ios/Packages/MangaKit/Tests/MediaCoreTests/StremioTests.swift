import Foundation
import Testing
@testable import MediaCore

/// Test helpers mirroring the Android `StremioFixtures`.
enum StremioTestData {
    static func manifestJSON(
        id: String = "org.example",
        resources: String = #"["stream"]"#,
        types: String = #"["movie","series"]"#,
        idPrefixes: String? = #"["tt"]"#,
        extra: String = ""
    ) -> String {
        let prefixes = idPrefixes.map { #","idPrefixes":"# + $0 } ?? ""
        return #"{"id":"\#(id)","name":"\#(id)","version":"1.0.0","resources":\#(resources),"types":\#(types)"#
            + prefixes + extra + "}"
    }

    static func manifest(_ json: String) throws -> StremioManifest {
        try #require(StremioManifest.parse(json))
    }

    static func fixtureManifest(_ name: String) throws -> StremioManifest {
        try #require(StremioManifest.parse(Fixtures.data("stremio/\(name)")))
    }

    static func addon(
        _ manifest: StremioManifest,
        url: String = "https://addon.example/manifest.json",
        enabled: Bool = true,
        position: Int = 0
    ) -> StremioAddonRef {
        StremioAddonRef(manifestURL: url, manifest: manifest, enabled: enabled, position: position)
    }
}

struct StremioManifestTests {
    @Test func cinemetaParsesWithCatalogsAndExtras() throws {
        let manifest = try StremioTestData.fixtureManifest("cinemeta_manifest.json")
        #expect(manifest.id == "com.linvo.cinemeta")
        #expect(manifest.resourceNames == ["catalog", "meta", "addon_catalog"])
        #expect(manifest.types == ["movie", "series"])
        #expect(manifest.idPrefixes == ["tt"])
        #expect(!manifest.raw.isEmpty)
        let top = try #require(manifest.catalogs.first { $0.key == "movie/top" })
        #expect(top.name == "Popular")
        #expect(top.supportsSearch)
        #expect(top.pagesWithSkip)
        #expect(top.isDiscoverable)
        #expect(top.genreOptions.first == "Action")
        let year = try #require(manifest.catalogs.first { $0.key == "movie/year" })
        #expect(year.required().map(\.name) == ["genre"])
        #expect(year.required(except: ["genre"]).isEmpty)
        #expect(!year.supportsSearch)
        #expect(!year.isDiscoverable)
        #expect(year.genreRequired)
        #expect(!manifest.configurable)
    }

    @Test func openSubtitlesServesSubtitlesOnly() throws {
        let manifest = try StremioTestData.fixtureManifest("opensubtitles_manifest.json")
        #expect(manifest.id == "org.stremio.opensubtitlesv3")
        #expect(manifest.serves(resource: "subtitles"))
        #expect(!manifest.serves(resource: "stream"))
        #expect(manifest.catalogs.isEmpty)
        #expect(manifest.answers(resource: "subtitles", type: "movie", id: "tt1375666"))
    }

    @Test func objectResourcesNarrowTypesAndPrefixes() throws {
        let manifest = try StremioTestData.manifest(StremioTestData.manifestJSON(
            resources: #"["catalog",{"name":"stream","types":["series"],"idPrefixes":["kitsu:"]}]"#,
            types: #"["movie","series","anime"]"#
        ))
        #expect(manifest.types(for: "stream") == ["series"])
        #expect(manifest.idPrefixes(for: "stream") == ["kitsu:"])
        #expect(manifest.idPrefixes(for: "catalog") == ["tt"])
        #expect(manifest.types(for: "meta") == nil)
        #expect(manifest.answers(resource: "stream", type: "series", id: "kitsu:1:2"))
        #expect(!manifest.answers(resource: "stream", type: "movie", id: "kitsu:1"))
        #expect(!manifest.answers(resource: "stream", type: "series", id: "tt123:1:1"))
        #expect(manifest.answers(resource: "catalog", type: "anime", id: nil))
        #expect(!manifest.answers(resource: "meta", type: "movie", id: "tt1"))
    }

    @Test func legacyExtrasAreFolded() throws {
        let manifest = try StremioTestData.manifest(StremioTestData.manifestJSON(
            resources: #"["catalog"]"#,
            extra: #","catalogs":[{"type":"movie","id":"x","name":"X","genres":["A","B"],"#
                + #""extraSupported":["search","genre"],"extraRequired":["search"]}]"#
        ))
        let catalog = try #require(manifest.catalogs.first)
        #expect(catalog.supports("search"))
        #expect(catalog.required().map(\.name) == ["search"])
        #expect(catalog.genreOptions == ["A", "B"])
        // Search is required, but a search catalog may still require it.
        #expect(catalog.supportsSearch)
        #expect(!catalog.isDiscoverable)
    }

    @Test func sortExtraOptionsAreParsed() throws {
        let manifest = try StremioTestData.manifest(StremioTestData.manifestJSON(
            resources: #"["catalog"]"#,
            extra: #","catalogs":[{"type":"movie","id":"x","name":"X","extra":[{"name":"search"},{"name":"skip"},#
                + #"{"name":"sort","options":["Latest","Most viewed","Top rated","Longest"]}]},#
                + #"{"type":"movie","id":"y","name":"Y","extra":[{"name":"search"}]}]"#
        ))
        let sorted = try #require(manifest.catalogs.first { $0.id == "x" })
        #expect(sorted.sortOptions == ["Latest", "Most viewed", "Top rated", "Longest"])
        #expect(sorted.supportsSearch)
        let plain = try #require(manifest.catalogs.first { $0.id == "y" })
        #expect(plain.sortOptions.isEmpty)
    }

    @Test func behaviourHints() throws {
        let manifest = try StremioTestData.manifest(StremioTestData.manifestJSON(
            extra: #","behaviorHints":{"configurable":true,"configurationRequired":true}"#
        ))
        #expect(manifest.configurable)
        #expect(manifest.configurationRequired)
    }

    @Test func notAnAddon() {
        #expect(StremioManifest.parse("<html></html>") == nil)
        #expect(StremioManifest.parse(#"{"name":"x","resources":["stream"]}"#) == nil)
        #expect(StremioManifest.parse(#"{"id":"x","resources":["stream"]}"#) == nil)
        #expect(StremioManifest.parse(#"{"id":"x","name":"x","resources":[]}"#) == nil)
    }

    @Test func noPrefixesMeansAnyIdAndNoTypesMeansAnyType() throws {
        let manifest = try StremioTestData.manifest(StremioTestData.manifestJSON(types: "[]", idPrefixes: nil))
        #expect(manifest.answers(resource: "stream", type: "channel", id: "yt:abc"))
    }

    @Test func bundledDefaultsParse() {
        let addons = StremioDefaults.addons
        #expect(addons.map(\.manifestURL) == [StremioDefaults.cinemetaURL, StremioDefaults.openSubtitlesURL])
        #expect(addons.map(\.position) == [0, 1])
        #expect(addons.map(\.manifest.id) == ["com.linvo.cinemeta", "org.stremio.opensubtitlesv3"])
        #expect(addons.filter(\.isBuiltIn).count == 2)
    }
}

struct StremioRoutesTests {
    @Test func installLinksBecomeManifestURLs() {
        #expect(
            StremioRoutes.normalizeInstallLink("stremio://v3-cinemeta.strem.io/manifest.json")
                == "https://v3-cinemeta.strem.io/manifest.json"
        )
        #expect(
            StremioRoutes.normalizeInstallLink("https://addon.example/abc123/")
                == "https://addon.example/abc123/manifest.json"
        )
        #expect(StremioRoutes.normalizeInstallLink("addon.example") == "https://addon.example/manifest.json")
        #expect(
            StremioRoutes.normalizeInstallLink("  http://192.168.1.2:7000/manifest.json  ")
                == "http://192.168.1.2:7000/manifest.json"
        )
        #expect(
            StremioRoutes.normalizeInstallLink("https://addon.example/manifest.json?key=1")
                == "https://addon.example/manifest.json?key=1"
        )
        #expect(
            StremioRoutes.normalizeInstallLink("https://addon.example/conf?key=1")
                == "https://addon.example/conf/manifest.json?key=1"
        )
    }

    @Test func badLinksAreRefused() {
        #expect(StremioRoutes.normalizeInstallLink("") == nil)
        #expect(StremioRoutes.normalizeInstallLink("   ") == nil)
        #expect(StremioRoutes.normalizeInstallLink("ftp://addon.example") == nil)
        #expect(StremioRoutes.normalizeInstallLink("https://") == nil)
    }

    @Test func resourcesHangOffTheBase() {
        let manifest = "https://addon.example/conf%7B1%7D/manifest.json"
        #expect(StremioRoutes.transportBase(manifestURL: manifest) == "https://addon.example/conf%7B1%7D")
        #expect(
            StremioRoutes.transportBase(manifestURL: "https://a.example/manifest.json?key=1") == "https://a.example"
        )
        #expect(
            StremioRoutes.meta(manifestURL: manifest, type: "series", id: "tt0903747")
                == "https://addon.example/conf%7B1%7D/meta/series/tt0903747.json"
        )
        #expect(
            StremioRoutes.stream(manifestURL: manifest, type: "series", videoId: "tt0903747:1:2")
                == "https://addon.example/conf%7B1%7D/stream/series/tt0903747:1:2.json"
        )
        let catalog = StremioCatalog(type: "movie", id: "top", name: "Popular")
        #expect(
            StremioRoutes.catalog(
                manifestURL: manifest,
                catalog: catalog,
                extras: [("search", "the office & co"), ("skip", "100"), ("genre", "")]
            ) == "https://addon.example/conf%7B1%7D/catalog/movie/top/search=the%20office%20%26%20co&skip=100.json"
        )
        #expect(StremioRoutes.configureURL(manifestURL: manifest) == "https://addon.example/conf%7B1%7D/configure")
        #expect(
            StremioRoutes.url(base: "https://addon.example", resource: "meta", type: "movie", id: "a/b")
                == "https://addon.example/meta/movie/a%2Fb.json"
        )
    }

    @Test func subtitleRequestsCarryKnownHints() {
        #expect(
            StremioRoutes.subtitles(
                manifestURL: "https://opensubtitles-v3.strem.io/manifest.json",
                type: "movie",
                videoId: "tt1375666",
                hints: StremioFileHints(filename: "Inception (2010).mkv", videoSize: 123)
            ) == "https://opensubtitles-v3.strem.io/subtitles/movie/tt1375666/"
                + "videoSize=123&filename=Inception%20%282010%29.mkv.json"
        )
        #expect(
            StremioRoutes.subtitles(manifestURL: "https://o.example/manifest.json", type: "series", videoId: "tt1:1:2")
                == "https://o.example/subtitles/series/tt1:1:2.json"
        )
    }
}

struct StremioSelectionTests {
    private struct Installed {
        var all: [StremioAddonRef]
        var cinemeta: StremioAddonRef
        var subs: StremioAddonRef
        var kitsu: StremioAddonRef
        var tt: StremioAddonRef
    }

    private func addons() throws -> Installed {
        let cinemeta = try StremioTestData.addon(
            StremioTestData.fixtureManifest("cinemeta_manifest.json"),
            url: StremioDefaults.cinemetaURL,
            position: 0
        )
        let subs = try StremioTestData.addon(
            StremioTestData.fixtureManifest("opensubtitles_manifest.json"),
            url: StremioDefaults.openSubtitlesURL,
            position: 1
        )
        let kitsu = try StremioTestData.addon(
            StremioTestData.manifest(StremioTestData.manifestJSON(
                id: "kitsu",
                types: #"["series","anime"]"#,
                idPrefixes: #"["kitsu:"]"#
            )),
            url: "https://kitsu.example/manifest.json",
            position: 3
        )
        let tt = try StremioTestData.addon(
            StremioTestData.manifest(StremioTestData.manifestJSON(id: "tt")),
            url: "https://tt.example/manifest.json",
            position: 2
        )
        return Installed(all: [kitsu, cinemeta, tt, subs], cinemeta: cinemeta, subs: subs, kitsu: kitsu, tt: tt)
    }

    @Test func answeringNeedsResourceTypeAndPrefix() throws {
        let fixture = try addons()
        #expect(StremioSelection
            .answering(fixture.all, resource: "stream", type: "series", id: "tt0903747:1:1") == [fixture.tt])
        #expect(StremioSelection
            .answering(fixture.all, resource: "stream", type: "series", id: "kitsu:11:3") == [fixture.kitsu])
        #expect(StremioSelection.answering(fixture.all, resource: "stream", type: "movie", id: "kitsu:11").isEmpty)
        #expect(StremioSelection
            .answering(fixture.all, resource: "subtitles", type: "movie", id: "tt1375666") == [fixture.subs])
        #expect(StremioSelection.metaAddon(fixture.all, type: "series", id: "tt0903747") == fixture.cinemeta)
        #expect(StremioSelection.metaAddon(fixture.all, type: "series", id: "kitsu:1") == nil)
    }

    @Test func disabledAndNeedsSetupNeverAnswerAndOrderIsPosition() throws {
        let tt = try addons().tt
        var second = tt
        second.manifestURL = "https://b.example/manifest.json"
        second.position = 0
        var disabled = tt
        disabled.enabled = false
        let lost = StremioAddonRef(manifestURL: "stremio-secret://tt.example/abcd", manifest: tt.manifest, position: 0)
        #expect(lost.needsSetup)
        #expect(
            StremioSelection.answering([tt, second, disabled, lost], resource: "stream", type: "movie", id: "tt1")
                == [second, tt]
        )
    }

    @Test func discoverAndSearchCatalogs() throws {
        let fixture = try addons()
        #expect(
            StremioSelection.discoverCatalogs(fixture.cinemeta).map(\.key)
                == ["movie/top", "series/top", "movie/imdbRating", "series/imdbRating"]
        )
        #expect(StremioSelection.searchCatalogs(fixture.all).map(\.catalog.key) == ["movie/top", "series/top"])
    }
}

struct StremioSecretsTests {
    @Test func configuredURLsAreSecrets() {
        #expect(!StremioSecrets.isSecret(manifestURL: StremioDefaults.cinemetaURL, configurable: false))
        #expect(!StremioSecrets.isSecret(manifestURL: "https://a.example/stremio/manifest.json", configurable: false))
        #expect(StremioSecrets.isSecret(
            manifestURL: "https://a.example/eyJ0b2tlbiI6IjEyMzQ1Njc4OTAifQ/manifest.json",
            configurable: false
        ))
        #expect(StremioSecrets.isSecret(manifestURL: "https://a.example/en/manifest.json", configurable: true))
        #expect(!StremioSecrets.isSecret(manifestURL: "https://a.example/manifest.json", configurable: true))
        #expect(StremioSecrets.isSecret(manifestURL: "https://a.example/manifest.json?apikey=1", configurable: false))
    }

    @Test func placeholderHidesTheURL() {
        let url = "https://a.example/secret-token/manifest.json"
        let placeholder = StremioSecrets.placeholderKey(for: url)
        #expect(placeholder.hasPrefix("stremio-secret://a.example/"))
        #expect(!placeholder.contains("secret-token"))
        // 8 bytes as hex.
        #expect(placeholder.count == "stremio-secret://a.example/".count + 16)
        #expect(placeholder == StremioSecrets.placeholderKey(for: url))
        #expect(StremioSecrets.isPlaceholder(placeholder))
        #expect(!StremioSecrets.isPlaceholder(url))
        #expect(StremioSecrets.host(placeholder) == "a.example")
    }
}

struct StremioParserTests {
    @Test func catalogReadsAsPosters() throws {
        let items = try StremioParser.catalog(Fixtures.data("stremio/cinemeta_catalog_movie_top.json"))
        #expect(items.count == 3)
        let first = try #require(items.first)
        #expect(first.type == "movie")
        #expect(first.id.hasPrefix("tt"))
        #expect(first.poster != nil)
        #expect(!first.genres.isEmpty)
        #expect(first.ref.url == "movie/\(first.id)")
        #expect(first.year == 2026)
        // An empty rating string reads as none.
        #expect(first.imdbRating == nil)
        #expect(items[1].imdbRating == 8.4)
    }

    @Test func seriesMetaHasVideos() throws {
        let meta = try #require(try StremioParser.meta(Fixtures.data("stremio/cinemeta_meta_series.json")))
        #expect(meta.id == "tt0903747")
        #expect(meta.name == "Breaking Bad")
        #expect(meta.type == "series")
        #expect(meta.imdbID == "tt0903747")
        #expect(meta.tmdbID == 1396)
        #expect(meta.imdbRating == 9.5)
        #expect(meta.year == 2008)
        #expect(!meta.cast.isEmpty)
        #expect(meta.country == "United States")
        #expect(meta.awards != nil)
        let pilot = try #require(meta.videos.first { $0.id == "tt0903747:1:1" })
        #expect(pilot.title == "Pilot")
        #expect(pilot.season == 1)
        #expect(pilot.episode == 1)
        #expect(pilot.rating == 7.7)
        #expect(pilot.thumbnail == "https://episodes.metahub.space/tt0903747/1/1/w780.jpg")
        #expect(pilot.releasedMs == 1_200_891_600_000)
        #expect(pilot.overview != nil)
    }

    @Test func movieMeta() throws {
        let meta = try #require(try StremioParser.meta(Fixtures.data("stremio/cinemeta_meta_movie.json")))
        #expect(meta.isMovie)
        #expect(meta.movieVideoId == "tt1375666")
        #expect(meta.defaultVideoId == "tt1375666")
        #expect(meta.tmdbID == 27205)
        #expect(!meta.directors.isEmpty)
        #expect(meta.runtime == "148 min")
        #expect(meta.released != nil)
        #expect(meta.trailers == ["cdx31ak4KbQ", "JE9z-gy4De4", "Jvurpf91omw"])
        #expect(meta.trailerURLs.first == "https://www.youtube.com/watch?v=cdx31ak4KbQ")
    }

    @Test func brokenBodiesReadAsNothing() {
        #expect(StremioParser.catalog(Data("not json".utf8)).isEmpty)
        #expect(StremioParser.meta(Data(#"{"meta":{}}"#.utf8)) == nil)
        #expect(StremioParser.streams(Data(#"{"streams":[{"name":"x"}]}"#.utf8)).isEmpty)
        #expect(StremioParser.catalog(Data(#"{"metas":[{"id":"tt1"},{"name":"no id"}]}"#.utf8)).isEmpty)
    }

    @Test func refsSplitAtTheFirstSlash() {
        #expect(StremioRef.parse("series/tt1:1:2") == StremioRef(type: "series", id: "tt1:1:2"))
        #expect(StremioRef.parse("channel/yt/abc") == StremioRef(type: "channel", id: "yt/abc"))
        #expect(StremioRef.parse("nope") == nil)
        #expect(StremioRef.parse("/x") == nil)
        #expect(StremioRef.parse("x/") == nil)
    }
}

struct StremioStreamsTests {
    private static let body = #"""
    {"streams":[
      {"name":"Add-on\n720p","title":"Show S01E02\n1.1 GB","url":"https://cdn.example/a/720.mp4",
       "behaviorHints":{"bingeGroup":"addon-720","notWebReady":true,
         "proxyHeaders":{"request":{"Referer":"https://site.example/","User-Agent":"UA"}}}},
      {"name":"Add-on 4K","url":"https://cdn.example/b/master.m3u8"},
      {"name":"Add-on","title":"Release.1080p.WEB","url":"https://cdn.example/c/stream",
       "behaviorHints":{"filename":"Release.1080p.WEB.mkv","videoSize":2000,"videoHash":"abc"},
       "subtitles":[{"id":"1","url":"https://subs.example/en.srt","lang":"eng"}]},
      {"title":"Official trailer","ytId":"dQw4w9WgXcQ"},
      {"title":"Watch on the site","externalUrl":"https://site.example/watch/1"},
      {"name":"Torrent 1080p","infoHash":"aaaa","fileIdx":1},
      {"name":"Torrent","infoHash":"bbbb"},
      {"name":"Magnet","url":"magnet:?xt=urn:btih:cccc"},
      {"name":"Nothing usable"}
    ]}
    """#

    private func mapped(_ addon: String = "Add-on") -> StremioStreamResult {
        StremioStreams.map(StremioParser.streams(Data(Self.body.utf8)), addonName: addon)
    }

    @Test func engineIdsGetAnIMDbRefForOtherProviders() {
        let episode = StremioRef(type: "series", id: "cs3:ext:aHR0cHM6Ly94:1:4")
        #expect(StremioLibrary.imdbRef(for: episode, imdb: "tt1", season: nil, number: 1)
            == StremioRef(type: "series", id: "tt1:1:4"))
        let bare = StremioRef(type: "series", id: "cs3:ext:aHR0cHM6Ly94")
        #expect(StremioLibrary.imdbRef(for: bare, imdb: "tt1", season: 2, number: 3)
            == StremioRef(type: "series", id: "tt1:2:3"))
        #expect(StremioLibrary.imdbRef(
            for: StremioRef(type: "movie", id: "cs3:e:x"),
            imdb: "tt1",
            season: nil,
            number: 1
        )
            == StremioRef(type: "movie", id: "tt1"))
        #expect(StremioLibrary.imdbRef(for: bare, imdb: nil, season: 1, number: 1) == nil)
        #expect(StremioLibrary.imdbRef(
            for: StremioRef(type: "series", id: "tt9:1:1"),
            imdb: "tt1",
            season: 1,
            number: 1
        ) == nil)
        #expect(StremioLibrary.imdbRef(
            for: StremioRef(type: "series", id: "kitsu:5:1"),
            imdb: "tt1",
            season: 1,
            number: 1
        ) == nil)
    }

    @Test func engineMetaIdsAreStoredAsExternalIDs() throws {
        let json = #"{"meta":{"id":"cs3:ext:aHR0cHM6Ly94","type":"series","name":"Tulsa King","imdb_id":"tt18063646","moviedb_id":153312,"releaseInfo":"2022"}}"#
        let meta = try #require(try StremioParser.meta(Data(json.utf8)))
        let ids = Dictionary(StremioLibrary.externalIDs(meta).map { ($0.key, $0.value) }) { first, _ in first }
        #expect(ids["imdb"] == "tt18063646")
        #expect(ids["tmdb"] == "153312")
        let bare = try #require(try StremioParser
            .meta(Data(#"{"meta":{"id":"cs3:e:x","type":"movie","name":"X"}}"#.utf8)))
        let none = Dictionary(StremioLibrary.externalIDs(bare).map { ($0.key, $0.value) }) { first, _ in first }
        #expect(none["imdb"] == nil && none["tmdb"] == nil)
    }

    @Test func engineOnlyIdsAreTheOnesNeedingALookup() {
        #expect(StremioLibrary.hasEngineOnlyID(StremioRef(type: "series", id: "cs3:ext:abc:1:2")))
        #expect(!StremioLibrary.hasEngineOnlyID(StremioRef(type: "series", id: "tt1:1:2")))
        #expect(!StremioLibrary.hasEngineOnlyID(StremioRef(type: "series", id: "kitsu:5:1")))
    }

    private static let search = Data("""
    {"metas":[
      {"id":"tt0000001","type":"series","name":"Tulsa King","releaseInfo":"2022–","moviedb_id":153312},
      {"id":"tt0000002","type":"movie","name":"The Bad Guys","releaseInfo":"2022"},
      {"id":"tt0000003","type":"movie","name":"Other","year":"1999"}]}
    """.utf8)

    @Test func cinemetaMatchAcceptsOnlyAnExactishTitle() {
        let hit = StremioLibrary.cinemetaMatch(searchJSON: Self.search, name: "tulsa  KING", year: 2023, movie: false)
        #expect(hit?.imdb == "tt0000001")
        #expect(hit?.tmdb == 153_312)
        // The year may be off by one, not two; a year is required.
        #expect(StremioLibrary.cinemetaMatch(searchJSON: Self.search, name: "Tulsa King", year: 2021, movie: false)?
            .imdb == "tt0000001")
        #expect(StremioLibrary
            .cinemetaMatch(searchJSON: Self.search, name: "Tulsa King", year: 2024, movie: false) == nil)
        #expect(StremioLibrary
            .cinemetaMatch(searchJSON: Self.search, name: "Tulsa King", year: nil, movie: false) == nil)
        // The type must agree, and the name must be equal after normalizing ("The", punctuation, "&").
        #expect(StremioLibrary
            .cinemetaMatch(searchJSON: Self.search, name: "Tulsa King", year: 2022, movie: true) == nil)
        #expect(StremioLibrary.cinemetaMatch(searchJSON: Self.search, name: "Bad Guys!", year: 2022, movie: true)?
            .imdb == "tt0000002")
        #expect(StremioLibrary
            .cinemetaMatch(searchJSON: Self.search, name: "Tulsa King 2", year: 2022, movie: false) == nil)
        #expect(StremioLibrary.normalizedTitle("Fast & Furious") == StremioLibrary.normalizedTitle("fast and furious"))
    }

    @Test func partialFlagIsDecodedAndAbsentMeansComplete() {
        let partial = Data(#"{"partial":true,"streams":[{"url":"https://a.test/1.mp4"}]}"#.utf8)
        let full = Data(#"{"streams":[{"url":"https://a.test/1.mp4"}]}"#.utf8)
        #expect(StremioParser.isPartial(partial))
        #expect(!StremioParser.isPartial(full))
        #expect(!StremioParser.isPartial(Data(#"{"partial":false,"streams":[]}"#.utf8)))
        let result = StremioStreams.map(StremioParser.streams(partial), addonName: "A", isPartial: true)
        #expect(result.isPartial)
        #expect(StremioStreams.merge([mapped(), result]).isPartial)
        #expect(!mapped().isPartial)
    }

    @Test func urlsPlayLinksAreLinksTorrentsAreCounted() {
        let result = mapped()
        #expect(result.hiddenTorrents == 3)
        #expect(result.streams.map(\.url) == [
            "https://cdn.example/b/master.m3u8",
            "https://cdn.example/c/stream",
            "https://cdn.example/a/720.mp4",
        ])
        #expect(Set(result.streams.compactMap(\.label)) == ["Add-on"])
        #expect(result.trailers == [
            StremioLink(
                title: "Official trailer",
                url: "https://www.youtube.com/watch?v=dQw4w9WgXcQ",
                addonName: "Add-on"
            ),
        ])
        #expect(result.externalLinks.map(\.url) == ["https://site.example/watch/1"])
        #expect(StremioStreams.hiddenTorrentsText(result.hiddenTorrents) == "3 torrent streams hidden")
        #expect(StremioStreams.hiddenTorrentsText(1) == "1 torrent stream hidden")
        #expect(StremioStreams.hiddenTorrentsText(0) == nil)
    }

    @Test func headersBingeGroupHintsAndSubtitlesComeAlong() throws {
        let playable = mapped().playable
        let mp4 = try #require(playable.first { $0.stream.url.hasSuffix("720.mp4") })
        #expect(mp4.stream.headers == ["Referer": "https://site.example/", "User-Agent": "UA"])
        #expect(mp4.bingeGroup == "addon-720")
        #expect(mp4.stream.quality == "720p")
        #expect(mp4.stream.container == .mp4)
        #expect(mp4.detail == "Show S01E02 · 1.1 GB")
        #expect(mp4.detailLine == "Show S01E02 · 1.1 GB · MP4")
        #expect(mp4.fileHints == nil)
        let mkv = try #require(playable.first { $0.stream.url.hasSuffix("/stream") })
        #expect(mkv.stream.container == .mkv)
        #expect(mkv.stream.quality == "1080p")
        #expect(mkv.fileHints == StremioFileHints(filename: "Release.1080p.WEB.mkv", videoSize: 2000, videoHash: "abc"))
        #expect(mkv.stream.subtitles.map(\.label) == ["English"])
        #expect(playable.first { $0.stream.url.hasSuffix(".m3u8") }?.stream.quality == "2160p")
    }

    @Test func qualityAndContainer() {
        #expect(StremioStreams.quality("Movie UHD HDR") == "2160p")
        #expect(StremioStreams.quality("x_1080p") == nil)
        #expect(StremioStreams.quality("nothing") == nil)
        #expect(StremioStreams.container(url: "https://x/play?id=1", filename: "a.mp4") == .mp4)
        #expect(StremioStreams.container(url: "https://x/a.m3u8", filename: "a.mkv") == .hls)
        #expect(StremioStreams.container(url: "https://x/play", filename: nil) == .unknown)
    }

    @Test func bingeGroupGoesFirst() {
        let playable = mapped().playable
        let preferred = StremioStreams.preferGroup(playable, bingeGroup: "addon-720")
        #expect(preferred.first?.bingeGroup == "addon-720")
        #expect(preferred.count == playable.count)
        #expect(StremioStreams.preferGroup(playable, bingeGroup: nil) == playable)
    }

    @Test func mergeKeepsAddonOrderAndDropsDuplicates() {
        let merged = StremioStreams.merge([mapped("One"), mapped("Two")])
        #expect(merged.playable.count == 3)
        #expect(merged.streams.allSatisfy { $0.label == "One" })
        #expect(merged.trailers.count == 1)
        #expect(merged.hiddenTorrents == 6)
    }

    @Test func subtitlesAreNumberedPerLanguage() throws {
        let subtitles = try StremioParser.subtitles(Fixtures.data("stremio/opensubtitles_subtitles.json"))
        let refs = StremioStreams.subtitleRefs(subtitles + subtitles)
        #expect(refs.count == 3)
        #expect(refs.first?.lang == "eng")
        #expect(refs.map(\.label) == ["English", "English 2", "English 3"])
    }

    @Test func debugFixtureStreams() throws {
        let response = try #require(StremioFixture.response(for: "https://fixture.yorin.invalid/stream/movie/tt1.json"))
        #expect(response.status == 200)
        let result = StremioStreams.map(StremioParser.streams(response.body), addonName: "Test Streams")
        #expect(result.playable.count == 4)
        #expect(result.playable.first?.bingeGroup == "fixture-dead")
        #expect(result.playable[1].stream.container == .hls)
        #expect(result.playable[1].bingeGroup == "fixture-hls")
        #expect(result.playable.contains { $0.stream.headers["User-Agent"] == "Yorin" })
        #expect(result.trailers.count == 1)
        #expect(result.externalLinks.count == 1)
        #expect(result.hiddenTorrents == 2)
        #expect(StremioFixture.response(for: "https://fixture.yorin.invalid/stream/movie/kitsu:1.json")?.status == 404)
        #expect(StremioFixture.response(for: "https://other.example/manifest.json") == nil)
        #expect(StremioManifest.parse(StremioFixture.manifestJSON)?.name == "Test Streams")
    }
}
