import Foundation
import Testing
@testable import MediaCore

struct EpisodeMapperTests {
    private static var expected: [String: Any] {
        (try? Fixtures.json("anizip/expected.json")) ?? [:]
    }

    private func items(_ key: String) -> [[String: Any]] {
        JSONValue.array(Self.expected[key]).compactMap(JSONValue.object)
    }

    private func mapper() throws -> EpisodeMapper {
        try EpisodeMapper(aniZipJSON: Fixtures.data("anizip/episodes.json"))
    }

    private func check(_ mapping: EpisodeMapping?, _ expect: Any?) {
        guard let expect = JSONValue.object(expect) else {
            #expect(mapping == nil)
            return
        }
        #expect(mapping?.key == JSONValue.string(expect["key"]))
        #expect(mapping?.entryEpisode == JSONValue.int(expect["entryEpisode"]))
        #expect(mapping?.absolute == JSONValue.int(expect["absolute"]))
        #expect(mapping?.tvdbSeason == JSONValue.int(expect["tvdbSeason"]))
        #expect(mapping?.tvdbEpisode == JSONValue.int(expect["tvdbEpisode"]))
        #expect(mapping?.isSpecial == JSONValue.bool(expect["isSpecial"]))
        #expect(mapping?.trackerEpisode == JSONValue.int(expect["trackerEpisode"]))
    }

    @Test func mapsAniZip() throws {
        let mapper = try mapper()
        #expect(mapper.episodeCount == JSONValue.int(Self.expected["episodeCount"]))
        for item in items("byEntry") {
            check(mapper.forEntry(JSONValue.int(item["entry"]) ?? 0), item["expect"])
        }
        for item in items("byAbsolute") {
            #expect(
                mapper.forAbsolute(JSONValue.int(item["absolute"]) ?? 0)?.entryEpisode
                    == JSONValue.int(item["entryEpisode"])
            )
        }
        for item in items("byTvdb") {
            check(
                mapper.forTvdb(
                    season: JSONValue.int(item["season"]) ?? 0,
                    episode: JSONValue.int(item["episode"]) ?? 0
                ),
                item["expect"]
            )
        }
        #expect(mapper.specials.map(\.key) == JSONValue.array(Self.expected["specials"]).compactMap(JSONValue.string))
        for item in items("resolveSourceNumber") {
            #expect(
                mapper.resolveSourceNumber(JSONValue.int(item["number"]) ?? 0) == JSONValue.int(item["entryEpisode"]),
                "\(item)"
            )
        }
    }

    @Test func prequelChainFallback() {
        for item in items("prequelFallback") {
            let entry = EpisodeMapper.entryFromAbsolute(
                JSONValue.int(item["number"]) ?? 0,
                prequelCounts: JSONValue.array(item["prequelCounts"]).compactMap(JSONValue.int),
                entryCount: JSONValue.int(item["entryCount"])
            )
            #expect(entry == JSONValue.int(item["entryEpisode"]), "\(item)")
        }
    }
}

struct AniSkipClientTests {
    private static var expected: [String: Any] {
        (try? Fixtures.json("aniskip/expected.json")) ?? [:]
    }

    private func segments(_ value: Any?) -> [SkipSegment] {
        JSONValue.array(value).compactMap(JSONValue.object).compactMap { item in
            guard let type = SkipType(rawValue: JSONValue.string(item["type"]) ?? "") else { return nil }
            return SkipSegment(
                type: type,
                startMs: JSONValue.int64(item["startMs"]) ?? 0,
                endMs: JSONValue.int64(item["endMs"]) ?? 0
            )
        }
    }

    @Test func buildsRequest() throws {
        let request = try #require(JSONValue.object(Self.expected["request"]))
        let malId = JSONValue.int(request["malId"]) ?? 0
        let episode = JSONValue.int(request["episode"]) ?? 0
        let duration = JSONValue.int64(request["durationMs"]) ?? 0
        #expect(AniSkipClient.url(malId: malId, episode: episode, durationMs: duration) == JSONValue
            .string(request["url"]))
        #expect(AniSkipClient.cacheKey(malId: malId, episode: episode) == JSONValue.string(request["cacheKey"]))
        #expect(AniSkipClient.cacheTtlMs == JSONValue.int64(request["cacheTtlMs"]))
    }

    @Test(arguments: ["found.json", "not-found.json"])
    func fetchesAndCaches(_ file: String) async throws {
        let request = try #require(JSONValue.object(Self.expected["request"]))
        let spec = try #require(JSONValue.object(JSONValue.object(Self.expected["responses"])?[file]))
        let url = try #require(JSONValue.string(request["url"]))
        let stub = try StubMediaHTTP([
            url: MediaHTTPResponse(status: JSONValue.int(spec["status"]) ?? 0, body: Fixtures.data("aniskip/\(file)")),
        ])
        let clock = TestClock(1_000_000)
        let client = AniSkipClient(http: stub, now: { clock.now })
        let malId = JSONValue.int(request["malId"]) ?? 0
        let episode = JSONValue.int(request["episode"]) ?? 0
        let duration = JSONValue.int64(request["durationMs"]) ?? 0

        let first = await client.skipTimes(malId: malId, episode: episode, durationMs: duration)
        #expect(first == segments(spec["segments"]))
        clock.now += AniSkipClient.cacheTtlMs - 1
        _ = await client.skipTimes(malId: malId, episode: episode, durationMs: duration)
        #expect(stub.requests.count == 1)
        clock.now += 1
        _ = await client.skipTimes(malId: malId, episode: episode, durationMs: duration)
        #expect(stub.requests == [url, url])
    }

    @Test func networkFailureIsEmptyAndNotCached() async {
        let stub = StubMediaHTTP([:])
        let client = AniSkipClient(http: stub, now: { 0 })
        #expect(await client.skipTimes(malId: 1, episode: 1, durationMs: 0).isEmpty)
        #expect(await client.skipTimes(malId: 1, episode: 1, durationMs: 0).isEmpty)
        #expect(stub.requests.count == 2)
    }
}

struct OpenSubtitlesAddonTests {
    private static var expected: [String: Any] {
        (try? Fixtures.json("opensubtitles/expected.json")) ?? [:]
    }

    @Test func buildsURLs() {
        for case let item as [String: Any] in JSONValue.array(Self.expected["urls"]) {
            let url = OpenSubtitlesAddon.url(
                imdbId: JSONValue.string(item["imdbId"]) ?? "",
                season: JSONValue.int(item["season"]),
                episode: JSONValue.int(item["episode"])
            )
            #expect(url == JSONValue.string(item["url"]))
        }
    }

    @Test func languageNames() {
        for case let pair as [Any] in JSONValue.array(Self.expected["languageNames"]) {
            #expect(MediaLanguage.displayName(JSONValue.string(pair[0])) == JSONValue.string(pair[1]), "\(pair[0])")
        }
    }

    @Test func fetchesSubtitles() async throws {
        let url = "https://opensubtitles-v3.strem.io/subtitles/series/tt0944947:1:2.json"
        let stub = try StubMediaHTTP([
            url: MediaHTTPResponse(status: 200, body: Fixtures.data("opensubtitles/response.json")),
        ])
        let refs = await OpenSubtitlesAddon(http: stub).subtitles(imdbId: "tt0944947", season: 1, episode: 2)
        let expected = JSONValue.array(Self.expected["subtitles"]).compactMap(JSONValue.object).map { item in
            SubtitleRef(
                url: JSONValue.string(item["url"]) ?? "",
                label: JSONValue.string(item["label"]) ?? "",
                lang: JSONValue.string(item["lang"])
            )
        }
        #expect(refs == expected)
        #expect(await OpenSubtitlesAddon(http: StubMediaHTTP([:])).subtitles(imdbId: "tt1").isEmpty)
    }
}
