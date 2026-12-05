import Foundation
@testable import MediaCore
import Testing

/// `contracts/fixtures/stremio-anime` and the rules of `docs/stremio-anime.md`, as the desktop and Android tests check
/// them: Kitsu mappings, id precedence, add-on capability, request ids and Sub/Dub from release text.
struct AnimeStremioTests {
    private func manifest(_ json: String) throws -> StremioManifest {
        try #require(StremioManifest.parse(json))
    }

    private func kitsu(_ name: String) throws -> AnimeStremio.KitsuEntry? {
        try AnimeStremio.parseKitsuMapping(Fixtures.data("stremio-anime/\(name)"))
    }

    @Test func kitsuMappingsParse() throws {
        let series = try #require(try kitsu("kitsu_mapping_anilist_series.json"))
        #expect(series == AnimeStremio.KitsuEntry(id: 46474, subtype: "TV", episodeCount: 28))
        #expect(try kitsu("kitsu_mapping_anilist_season2.json")?.id == 45857)
        #expect(try kitsu("kitsu_mapping_anilist_movie.json")?.isMovie == true)
        #expect(try kitsu("kitsu_mapping_empty.json") == nil)
        #expect(AnimeStremio.parseKitsuMapping(Data("<html>".utf8)) == nil)
        #expect(
            AnimeStremio.kitsuMappingURL(site: .anilist, id: 154_587)
                == "https://kitsu.io/api/edge/mappings?filter%5BexternalSite%5D=anilist%2Fanime"
                + "&filter%5BexternalId%5D=154587&include=item"
                + "&fields%5Bmappings%5D=externalSite,externalId,item&fields%5Banime%5D=subtype,episodeCount"
        )
        #expect(AnimeStremio.kitsuMappingURL(site: .mal, id: 1).contains("myanimelist%2Fanime"))
    }

    @Test func idPrecedenceAndPerSeasonRefs() throws {
        let aniZipData = try Fixtures.data("stremio-anime/anizip_season2.json")
        let aniZip = AnimeStremioBridge.parse(aniZipJSON: aniZipData)
        let mapper = try EpisodeMapper(aniZipJSON: aniZipData)
        let known = AnimeStremio.Known(anilist: 145_064)
        let (ids, movie) = try AnimeStremio.ids(
            known: known,
            kitsu: kitsu("kitsu_mapping_anilist_season2.json"),
            aniZip: aniZip
        )
        #expect(ids == AnimeStremioBridge.IDs(kitsu: 45857, mal: 51009, imdb: "tt12343534"))
        #expect(!movie)
        #expect(AnimeStremioBridge.videoRefs(ids, entryEpisode: 1, mapper: mapper, movie: false).map(\.url) == [
            "series/kitsu:45857:1", "anime/kitsu:45857:1",
            "series/mal:51009:1", "anime/mal:51009:1",
            "series/tt12343534:2:1", "anime/tt12343534:2:1",
        ])
        let other = AnimeStremio.KitsuEntry(id: 1, subtype: "TV")
        #expect(AnimeStremio.ids(known: known, kitsu: other, aniZip: aniZip).ids.kitsu == 1)
        #expect(AnimeStremio.ids(known: known, kitsu: nil, aniZip: aniZip).ids.kitsu == 45857)
        #expect(AnimeStremio.ids(known: AnimeStremio.Known(kitsu: 7), kitsu: other, aniZip: aniZip).ids.kitsu == 1)
        #expect(AnimeStremio.ids(known: AnimeStremio.Known(kitsu: 7), kitsu: nil, aniZip: aniZip).ids.kitsu == 7)
        let film = try AnimeStremio.ids(known: AnimeStremio.Known(), kitsu: kitsu("kitsu_mapping_anilist_movie.json"), aniZip: nil)
        #expect(film.movie)
        #expect(AnimeStremioBridge.videoRefs(film.ids, entryEpisode: 1, mapper: nil, movie: true).first?.url
            == "movie/kitsu:11614")
    }

    @Test func capabilityAndDefaults() throws {
        let streams = try #require(StremioManifest.parse(Fixtures.data("stremio-anime/stream_addon_manifest.json")))
        #expect(AnimeStremio.support(streams) == .kitsu)
        #expect(AnimeStremio.usedForAnime(streams))
        let imdbOnly = try manifest(
            #"{"id":"x.imdb","name":"IMDb","types":["movie","series"],"idPrefixes":["tt"],"resources":["stream"]}"#
        )
        #expect(AnimeStremio.support(imdbOnly) == .imdbOnly)
        #expect(AnimeStremio.usedForAnime(imdbOnly))
        let cinemeta = try manifest(
            #"{"id":"c","name":"Cinemeta","types":["movie","series"],"idPrefixes":["tt"],"resources":["catalog","meta"]}"#
        )
        #expect(AnimeStremio.support(cinemeta) == .none)
        #expect(!AnimeStremio.usedForAnime(cinemeta))
    }

    @Test func eachAddonIsAskedForTheIdItTakes() throws {
        let aniZipData = try Fixtures.data("stremio-anime/anizip_season2.json")
        let ids = try AnimeStremio.ids(
            known: AnimeStremio.Known(anilist: 145_064),
            kitsu: kitsu("kitsu_mapping_anilist_season2.json"),
            aniZip: AnimeStremioBridge.parse(aniZipJSON: aniZipData)
        ).ids
        let refs = try AnimeStremioBridge.videoRefs(
            ids, entryEpisode: 3, mapper: EpisodeMapper(aniZipJSON: aniZipData), movie: false
        )
        let addons = try [
            StremioAddonRef(
                manifestURL: "https://a0.example/manifest.json",
                manifest: #require(StremioManifest.parse(Fixtures.data("stremio-anime/stream_addon_manifest.json"))),
                position: 0
            ),
            StremioAddonRef(
                manifestURL: "https://a1.example/manifest.json",
                manifest: manifest(
                    #"{"id":"x.anime","name":"A","types":["anime"],"resources":[{"name":"stream","types":["anime"],"idPrefixes":["kitsu"]}]}"#
                ),
                position: 1
            ),
            StremioAddonRef(
                manifestURL: "https://a2.example/manifest.json",
                manifest: manifest(
                    #"{"id":"x.imdb","name":"I","types":["series"],"idPrefixes":["tt"],"resources":["stream"]}"#
                ),
                position: 2
            ),
        ]
        #expect(AnimeStremioBridge.requests(addons, refs: refs).map { "\($0.addon.manifest.id) \($0.ref.url)" } == [
            "test.example.streams series/kitsu:45857:3",
            "x.anime anime/kitsu:45857:3",
            "x.imdb series/tt12343534:2:3",
        ])
    }

    @Test func releaseKinds() throws {
        let cases = try JSONValue.array(Fixtures.json("stremio-anime/release-kinds.json")["cases"])
        #expect(cases.count > 10)
        for item in cases {
            let item = try #require(JSONValue.object(item))
            let text = try #require(JSONValue.string(item["text"]))
            let got = AnimeStremio.audio(text: text, title: JSONValue.string(item["title"]))
            #expect(got.rawValue == JSONValue.string(item["kind"]), "\(text)")
        }
        #expect(AnimeStremio.Audio.both.kind(asked: .sub) == .sub)
        #expect(AnimeStremio.Audio.both.kind(asked: nil) == .dub)
        #expect(AnimeStremio.Audio.sub.kind(asked: .dub) == .sub)
    }

    @Test func classifiedStreamsCarryTheirKind() {
        let result = StremioStreamResult(playable: [
            StremioPlayable(stream: MediaStream(url: "https://x/1.mkv", label: "T"), detail: "Show - 01 [Dual Audio]"),
            StremioPlayable(stream: MediaStream(url: "https://x/2.mkv", label: "T"), detail: "Show - 01 English Dub"),
            StremioPlayable(stream: MediaStream(url: "https://x/3.mkv", label: "T"), detail: "[GroupA] Show - 01"),
        ])
        let kinds = AnimeStremio.classified(result, title: "Show", asked: .sub).playable.map(\.stream.kind)
        #expect(kinds == [.sub, .dub, .sub])
    }

    @Test func cinemetaSearchNeedsTheExactTitleAndYear() {
        let json = Data("""
        {"metas":[{"id":"tt0000001","name":"Overgeared Origins","releaseInfo":"2024-"},
        {"id":"tt0000002","name":"Overgeared","releaseInfo":"2019"},
        {"id":"tt0000003","imdb_id":"tt0000003","name":"overgeared","releaseInfo":"2024-"}]}
        """.utf8)
        #expect(AnimeStremio.cinemetaIMDb(searchJSON: json, titles: ["Overgeared"], year: 2024) == "tt0000003")
        #expect(AnimeStremio.cinemetaIMDb(searchJSON: json, titles: ["Overgeared"], year: 2023) == nil)
        #expect(AnimeStremio.cinemetaIMDb(searchJSON: json, titles: ["Overgeared"], year: nil) == nil)
        #expect(AnimeStremio.cinemetaSearchURL(title: "Re:Zero 2", movie: false)?.absoluteString
            == "https://v3-cinemeta.strem.io/catalog/series/top/search=Re%3AZero%202.json")
    }
}
