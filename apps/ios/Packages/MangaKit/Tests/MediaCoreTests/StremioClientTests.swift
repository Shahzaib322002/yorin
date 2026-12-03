import Foundation
import Testing
@testable import MediaCore

struct StremioLibraryTests {
    private func series() throws -> StremioMeta {
        try #require(try StremioParser.meta(Fixtures.data("stremio/cinemeta_meta_series.json")))
    }

    private func movie() throws -> StremioMeta {
        try #require(try StremioParser.meta(Fixtures.data("stremio/cinemeta_meta_movie.json")))
    }

    @Test func entriesUseTypeSlashIdAndKind() throws {
        #expect(try StremioLibrary.entryURL(series()) == "series/tt0903747")
        #expect(try StremioLibrary.entryURL(movie()) == "movie/tt1375666")
        #expect(StremioLibrary.kind(forType: "series") == .tv)
        #expect(StremioLibrary.kind(forType: "movie") == .movie)
    }

    @Test func seriesEpisodesInSeasonOrderWithoutSpecials() throws {
        let episodes = try StremioLibrary.episodes(series())
        #expect(episodes.map(\.url) == [
            "series/tt0903747:1:1",
            "series/tt0903747:1:2",
            "series/tt0903747:1:3",
            "series/tt0903747:2:1",
        ])
        #expect(episodes.map(\.season) == [1, 1, 1, 2])
        #expect(episodes.first?.number == 1)
        #expect(episodes.first?.title == "Pilot")
        #expect(episodes.first?.rating == 7.7)
        #expect(episodes.first?.releasedMs != nil)
    }

    @Test func orderingFallsBackToRelease() {
        let meta = StremioMeta(id: "x", type: "series", name: "X", videos: [
            StremioVideo(id: "b", season: 1, episode: 2),
            StremioVideo(id: "d", season: 2, episode: 1),
            StremioVideo(id: "c", season: 1, episode: nil, releasedMs: 5),
            StremioVideo(id: "a", season: 1, episode: 1),
            StremioVideo(id: "s", season: 0, episode: 1),
        ])
        #expect(StremioLibrary.episodes(meta).map(\.url) == ["series/a", "series/b", "series/c", "series/d"])
    }

    @Test func aMovieIsOneEpisode() throws {
        let episodes = try StremioLibrary.episodes(movie())
        #expect(episodes.count == 1)
        #expect(episodes.first?.url == "movie/tt1375666")
        #expect(episodes.first?.number == 1)
        #expect(episodes.first?.season == nil)
        let noDefault = StremioMeta(id: "tt9", type: "movie", name: "Nine")
        #expect(StremioLibrary.episodes(noDefault).map(\.url) == ["movie/tt9"])
    }

    @Test func idsAndWebLinks() throws {
        #expect(StremioLibrary.imdbID(fromURL: "series/tt0944947") == "tt0944947")
        #expect(StremioLibrary.imdbID(fromURL: "series/tt0944947:1:2") == "tt0944947")
        #expect(StremioLibrary.imdbID(fromURL: "series/kitsu:1") == nil)
        #expect(StremioLibrary.webURL(entryURL: "series/tt0903747") == "https://www.imdb.com/title/tt0903747/")
        #expect(StremioLibrary.webURL(entryURL: "series/kitsu:1") == "https://web.stremio.com/#/detail/series/kitsu:1")
        let ids = try StremioLibrary.externalIDs(movie()).map { "\($0.key)=\($0.value)" }
        #expect(ids == ["imdb=tt1375666", "tmdb=27205", "stremio:movie=tt1375666"])
    }
}

struct StremioClientTests {
    private let base = "https://v3-cinemeta.strem.io/manifest.json"
    private let catalog = StremioCatalog(type: "movie", id: "top", name: "Popular")
    private let catalogURL = "https://v3-cinemeta.strem.io/catalog/movie/top.json"

    private func cacheDirectory() -> URL {
        FileManager.default.temporaryDirectory.appendingPathComponent("stremio-tests-\(UUID().uuidString)")
    }

    @Test func catalogsAreCachedAndServedStale() async throws {
        let directory = cacheDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let body = try Fixtures.data("stremio/cinemeta_catalog_movie_top.json")
        let clock = TestClock(0)
        let hour: Int64 = 60 * 60 * 1000
        let stub = StubMediaHTTP([catalogURL: MediaHTTPResponse(status: 200, body: body)])
        let client = StremioClient(http: stub, cacheDirectory: directory, now: { clock.now })
        #expect(try await client.catalog(manifestURL: base, catalog: catalog).count == 3)
        clock.now += 5 * hour
        #expect(try await client.catalog(manifestURL: base, catalog: catalog).count == 3)
        #expect(stub.requests.count == 1)
        // A new client reads the same disk cache.
        let offline = StubMediaHTTP([:])
        let later = StremioClient(http: offline, cacheDirectory: directory, now: { clock.now })
        clock.now += 2 * hour
        #expect(try await later.catalog(manifestURL: base, catalog: catalog).count == 3)
        #expect(offline.requests == [catalogURL])
        // The file name is a hash, not the URL.
        let files = try FileManager.default.contentsOfDirectory(atPath: directory.path)
        #expect(files == [StremioClient.cacheKey(catalogURL)])
        #expect(StremioClient.cacheKey(catalogURL).count == 64)
    }

    @Test func metasLiveADay() async throws {
        let directory = cacheDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = "https://v3-cinemeta.strem.io/meta/movie/tt1375666.json"
        let body = try Fixtures.data("stremio/cinemeta_meta_movie.json")
        let clock = TestClock(0)
        let stub = StubMediaHTTP([url: MediaHTTPResponse(status: 200, body: body)])
        let client = StremioClient(http: stub, cacheDirectory: directory, now: { clock.now })
        #expect(try await client.meta(manifestURL: base, type: "movie", id: "tt1375666")?.name == "Inception")
        clock.now += StremioClient.metaTtlMs - 1
        _ = try await client.meta(manifestURL: base, type: "movie", id: "tt1375666")
        #expect(stub.requests.count == 1)
        clock.now += 1
        _ = try await client.meta(manifestURL: base, type: "movie", id: "tt1375666")
        #expect(stub.requests.count == 2)
    }

    @Test func notFoundIsEmptyOtherErrorsThrow() async throws {
        let meta = "https://v3-cinemeta.strem.io/meta/series/tt0.json"
        let stream = "https://v3-cinemeta.strem.io/stream/series/tt0:1:1.json"
        let broken = "https://v3-cinemeta.strem.io/stream/series/tt0:1:2.json"
        let stub = StubMediaHTTP([
            meta: MediaHTTPResponse(status: 404, body: Data()),
            stream: MediaHTTPResponse(status: 404, body: Data()),
            broken: MediaHTTPResponse(status: 500, body: Data()),
        ])
        let client = StremioClient(http: stub, cacheDirectory: nil)
        #expect(try await client.meta(manifestURL: base, type: "series", id: "tt0") == nil)
        #expect(try await client.streams(manifestURL: base, type: "series", videoId: "tt0:1:1").isEmpty)
        await #expect(throws: StremioError.http(status: 500)) {
            try await client.streams(manifestURL: base, type: "series", videoId: "tt0:1:2")
        }
        await #expect(throws: (any Error).self) {
            try await client.catalog(manifestURL: base, catalog: catalog)
        }
    }

    @Test func streamsAreNeverCached() async throws {
        let directory = cacheDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = "https://v3-cinemeta.strem.io/stream/movie/tt1.json"
        let stub = StubMediaHTTP([
            url: MediaHTTPResponse(status: 200, body: Data(#"{"streams":[{"url":"https://x/a.m3u8"}]}"#.utf8)),
        ])
        let client = StremioClient(http: stub, cacheDirectory: directory)
        _ = try await client.streams(manifestURL: base, type: "movie", videoId: "tt1")
        #expect(try await client.streams(manifestURL: base, type: "movie", videoId: "tt1").count == 1)
        #expect(stub.requests.count == 2)
        #expect(!FileManager.default.fileExists(atPath: directory.path))
    }

    @Test func manifestFetch() async throws {
        let stub = try StubMediaHTTP([
            base: MediaHTTPResponse(status: 200, body: Fixtures.data("stremio/cinemeta_manifest.json")),
            "https://x.example/manifest.json": MediaHTTPResponse(status: 200, body: Data("<html>".utf8)),
        ])
        let client = StremioClient(http: stub, cacheDirectory: nil)
        #expect(try await client.manifest(url: base).id == "com.linvo.cinemeta")
        await #expect(throws: StremioError.notAnAddon) {
            try await client.manifest(url: "https://x.example/manifest.json")
        }
    }

    @Test func severalAddonsInOrderWithOutcomes() async throws {
        let manifest = try StremioTestData.manifest(StremioTestData.manifestJSON(id: "a"))
        let first = StremioTestData.addon(manifest, url: "https://a.example/manifest.json", position: 0)
        var failing = first
        failing.manifestURL = "https://down.example/manifest.json"
        failing.position = 1
        var second = first
        second.manifestURL = "https://b.example/manifest.json"
        second.position = 2
        let body = Data(#"{"streams":[{"url":"https://x/a.m3u8"},{"url":"https://x/b.mp4"}]}"#.utf8)
        let other = Data(#"{"streams":[{"url":"https://x/b.mp4"},{"url":"https://x/c.mp4"}]}"#.utf8)
        let stub = StubMediaHTTP([
            "https://a.example/stream/movie/tt1.json": MediaHTTPResponse(status: 200, body: body),
            "https://b.example/stream/movie/tt1.json": MediaHTTPResponse(status: 200, body: other),
        ])
        let client = StremioClient(http: stub, cacheDirectory: nil)
        let answer = await client.streams(from: [second, failing, first], type: "movie", videoId: "tt1")
        #expect(answer.result.streams.map(\.url) == ["https://x/a.m3u8", "https://x/b.mp4", "https://x/c.mp4"])
        #expect(answer.outcomes.map(\.addon.manifestURL) == [
            first.manifestURL, failing.manifestURL, second.manifestURL,
        ])
        #expect(answer.outcomes.map(\.succeeded) == [true, false, true])
        #expect(answer.outcomes[1].errorText != nil)
    }

    @Test func slowAddonsTimeOut() async throws {
        let client = StremioClient(http: SlowMediaHTTP(), cacheDirectory: nil, streamTimeout: .milliseconds(50))
        await #expect(throws: StremioError.timedOut) {
            try await client.streams(manifestURL: base, type: "movie", videoId: "tt1")
        }
        let value = try await StremioClient.withTimeout(.seconds(5)) { 42 }
        #expect(value == 42)
    }

    @Test func subtitlesMergeAcrossAddons() async throws {
        let body = try Fixtures.data("stremio/opensubtitles_subtitles.json")
        let subs = try StremioTestData.addon(
            StremioTestData.fixtureManifest("opensubtitles_manifest.json"),
            url: StremioDefaults.openSubtitlesURL,
            position: 0
        )
        var mirror = subs
        mirror.manifestURL = "https://mirror.example/manifest.json"
        mirror.position = 1
        let mirrorBody = Data(#"{"subtitles":[{"url":"https://m.example/1.srt","lang":"eng"}]}"#.utf8)
        let stub = StubMediaHTTP([
            "https://opensubtitles-v3.strem.io/subtitles/movie/tt1375666.json": MediaHTTPResponse(
                status: 200,
                body: body
            ),
            "https://mirror.example/subtitles/movie/tt1375666.json": MediaHTTPResponse(status: 200, body: mirrorBody),
        ])
        let client = StremioClient(http: stub, cacheDirectory: nil)
        let answer = await client.subtitles(from: [mirror, subs], type: "movie", videoId: "tt1375666")
        #expect(answer.subtitles.map(\.label) == ["English", "English 2", "English 3", "English 4"])
        #expect(answer.subtitles.last?.url == "https://m.example/1.srt")
    }
}

/// Never answers in time (cancellable).
private struct SlowMediaHTTP: MediaHTTP {
    func get(_: String, headers _: [String: String]) async throws -> MediaHTTPResponse {
        try await Task.sleep(for: .seconds(30))
        return MediaHTTPResponse(status: 200, body: Data())
    }
}

struct TvDiscoverRowsTests {
    private func cinemeta() throws -> StremioAddonRef {
        try StremioTestData.addon(
            StremioTestData.fixtureManifest("cinemeta_manifest.json"),
            url: StremioDefaults.cinemetaURL
        )
    }

    private func other() throws -> StremioAddonRef {
        try StremioTestData.addon(
            StremioTestData.manifest(StremioTestData.manifestJSON(
                id: "org.other",
                resources: #"["catalog","meta"]"#,
                extra: #","catalogs":[{"type":"movie","id":"trending","name":"Trending"},"#
                    + #"{"type":"series","id":"search","name":"Search","extra":[{"name":"search","isRequired":true}]}]"#
            )),
            url: "https://other.example/manifest.json",
            position: 1
        )
    }

    @Test func cinemetaGivesFixedRowsOthersOneRowPerPlainCatalog() throws {
        let rows = try TvDiscoverRows.catalogRows([other(), cinemeta()], year: 2026)
        #expect(rows.map(\.id) == [
            "popular_movies", "popular_series", "top_movies", "top_series", "new_movies", "new_series",
            "catalog:org.other/movie/trending",
        ])
        #expect(rows.first { $0.id == "new_movies" }?.extras == ["genre": "2026"])
        #expect(TvDiscoverRows.genreOptions(rows).first == "Action")
        let available = TvDiscoverRows.available(rows, hasGenres: true)
        #expect(Array(available.prefix(3)) == ["featured", "continue", "recommended"])
        let afterNew = try #require(available.firstIndex(of: "new_series")) + 1
        #expect(available[afterNew] == "genres")
        #expect(available.last == "catalog:org.other/movie/trending")
    }

    @Test func withoutCinemetaOnlyAddonRowsAndDisabledGiveNone() throws {
        let other = try other()
        #expect(TvDiscoverRows.catalogRows([other], year: 2026).map(\.id) == ["catalog:org.other/movie/trending"])
        var disabled = other
        disabled.enabled = false
        #expect(TvDiscoverRows.catalogRows([disabled], year: 2026).isEmpty)
    }

    @Test func storedOrderWinsNewRowsJoinTheirNeighbour() {
        let available = ["featured", "continue", "popular_movies", "genres", "catalog:a/movie/x"]
        #expect(TvDiscoverRows.visible(stored: [], hidden: [], available: available) == available)
        let stored = ["genres", "featured", "popular_movies", "gone"]
        #expect(
            TvDiscoverRows.ordered(stored: stored, available: available)
                == ["genres", "catalog:a/movie/x", "featured", "continue", "popular_movies"]
        )
        #expect(!TvDiscoverRows.visible(stored: stored, hidden: ["continue"], available: available)
            .contains("continue"))
    }

    @Test func siblingAndRowIds() throws {
        let cinemeta = try cinemeta()
        let top = try #require(cinemeta.manifest.catalogs.first { $0.key == "movie/top" })
        #expect(TvDiscoverRows.sibling(cinemeta, of: top)?.key == "series/top")
        #expect(TvDiscoverRows.rowId(manifestID: TvDiscoverRows.cinemetaID, catalog: top) == "popular_movies")
        let lastVideos = try #require(cinemeta.manifest.catalogs.first { $0.id == "last-videos" })
        #expect(TvDiscoverRows.rowId(manifestID: TvDiscoverRows.cinemetaID, catalog: lastVideos) == nil)
        #expect(TvDiscoverRows.rowId(manifestID: "org.x", catalog: top) == "catalog:org.x/movie/top")
    }
}

struct AnimeStremioBridgeTests {
    private static let aniZip = #"""
    {"episodeCount":12,
     "mappings":{"anilist_id":154587,"kitsu_id":46474,"mal_id":52991,"imdb_id":"tt22248376","thetvdb_id":424536},
     "episodes":{
       "1":{"seasonNumber":1,"episodeNumber":1,"absoluteEpisodeNumber":1},
       "2":{"seasonNumber":1,"episodeNumber":2,"absoluteEpisodeNumber":2},
       "S1":{"seasonNumber":0,"episodeNumber":1}
     }}
    """#

    private func ids() throws -> AnimeStremioBridge.IDs {
        try #require(AnimeStremioBridge.parse(aniZipJSON: Data(Self.aniZip.utf8)))
    }

    @Test func mappingsGiveKitsuMalAndImdbRefs() throws {
        let ids = try ids()
        #expect(ids == AnimeStremioBridge.IDs(kitsu: 46474, mal: 52991, imdb: "tt22248376"))
        let refs = AnimeStremioBridge.videoRefs(ids, entryEpisode: 2, tvdbSeason: 1, tvdbEpisode: 2, movie: false)
        #expect(refs.map(\.url) == [
            "series/kitsu:46474:2", "anime/kitsu:46474:2",
            "series/mal:52991:2", "anime/mal:52991:2",
            "series/tt22248376:1:2", "anime/tt22248376:1:2",
        ])
    }

    @Test func moviesUseBareIdsAndUnmappedEpisodesSkipImdb() throws {
        let ids = try ids()
        #expect(
            AnimeStremioBridge.videoRefs(ids, entryEpisode: 1, tvdbSeason: nil, tvdbEpisode: nil, movie: true)
                .map(\.url) == ["movie/kitsu:46474", "movie/mal:52991", "movie/tt22248376"]
        )
        let unmapped = AnimeStremioBridge.videoRefs(
            ids,
            entryEpisode: 9,
            tvdbSeason: nil,
            tvdbEpisode: nil,
            movie: false
        )
        #expect(!unmapped.contains { $0.id.hasPrefix("tt") })
        let special = AnimeStremioBridge.videoRefs(ids, entryEpisode: 1, tvdbSeason: 0, tvdbEpisode: 1, movie: false)
        #expect(!special.contains { $0.id.hasPrefix("tt") })
        #expect(AnimeStremioBridge.parse(aniZipJSON: Data("{}".utf8)) == nil)
    }

    @Test func eachAddonGetsTheFirstIdItAnswers() throws {
        let refs = try AnimeStremioBridge.videoRefs(
            ids(),
            entryEpisode: 2,
            tvdbSeason: 1,
            tvdbEpisode: 2,
            movie: false
        )
        let kitsu = try StremioTestData.addon(
            StremioTestData.manifest(StremioTestData.manifestJSON(
                id: "kitsu",
                types: #"["anime"]"#,
                idPrefixes: #"["kitsu:"]"#
            )),
            url: "https://kitsu.example/manifest.json",
            position: 1
        )
        let tt = try StremioTestData.addon(
            StremioTestData.manifest(StremioTestData.manifestJSON(id: "tt")),
            url: "https://tt.example/manifest.json",
            position: 0
        )
        #expect(AnimeStremioBridge.firstAnswered(by: kitsu, refs: refs) == StremioRef(
            type: "anime",
            id: "kitsu:46474:2"
        ))
        #expect(AnimeStremioBridge.firstAnswered(by: tt, refs: refs) == StremioRef(
            type: "series",
            id: "tt22248376:1:2"
        ))
        let requests = AnimeStremioBridge.requests([kitsu, tt], refs: refs)
        #expect(requests.map(\.addon.manifest.id) == ["tt", "kitsu"])
        #expect(AnimeStremioBridge.anyAnswers([kitsu, tt], refs: refs))
        let subtitlesOnly = try StremioTestData.addon(StremioTestData.fixtureManifest("opensubtitles_manifest.json"))
        #expect(!AnimeStremioBridge.anyAnswers([subtitlesOnly], refs: refs))
    }

    @Test func mapperGivesTvdbNumbering() throws {
        let mapper = try EpisodeMapper(aniZipJSON: Data(Self.aniZip.utf8))
        let refs = try AnimeStremioBridge.videoRefs(ids(), entryEpisode: 2, mapper: mapper, movie: false)
        #expect(refs.contains(StremioRef(type: "series", id: "tt22248376:1:2")))
    }
}
