import Testing
@testable import MediaCore

/// `contracts/fixtures/cloudstream-anime` "modes" (Android `CloudStreamModesTest` and desktop
/// `tests/cloudstream_anime.rs` check the same cases), then a few cases of its own.
struct CloudStreamModesTests {
    @Test func everyFixtureCase() throws {
        let cases = try JSONValue.array(Fixtures.json("cloudstream-anime/cases.json")["modes"])
        #expect(cases.count >= 10)
        for value in cases {
            let item = JSONValue.object(value) ?? [:]
            let types = (item["types"] as? [Any])?.compactMap(JSONValue.string)
            let expected = CloudStreamModes.Serves(
                anime: JSONValue.bool(item["anime"]),
                moviesTV: JSONValue.bool(item["moviesTV"])
            )
            let name = JSONValue.string(item["name"]) ?? ""
            #expect(CloudStreamModes.serves(extensionTypes: types) == expected, "\(name)")
        }
    }

    @Test func animeOnlyIsAnime() {
        #expect(CloudStreamModes.serves(extensionTypes: ["Anime", "AnimeMovie", "OVA"]) == .init(
            anime: true,
            moviesTV: false
        ))
    }

    @Test func movieAndTVStayInMoviesTV() {
        #expect(CloudStreamModes.serves(extensionTypes: ["Movie", "TvSeries"]) == .init(anime: false, moviesTV: true))
        #expect(CloudStreamModes.serves(extensionTypes: ["Live", "Torrent"]) == .init(anime: false, moviesTV: true))
    }

    @Test func mixedIsBoth() {
        #expect(CloudStreamModes.serves(extensionTypes: ["Anime", "Movie"]) == .init(anime: true, moviesTV: true))
    }

    @Test func unknownTypesStayInMoviesTV() {
        #expect(CloudStreamModes.serves(extensionTypes: nil) == .init(anime: false, moviesTV: true))
        #expect(CloudStreamModes.serves(extensionTypes: []) == .init(anime: false, moviesTV: true))
    }

    @Test func searchUsesTheSameRule() {
        #expect(UnifiedSearch.section(forCatalogType: "movie", extensionTypes: ["ova"]) == .anime)
        #expect(UnifiedSearch.section(forCatalogType: "movie", extensionTypes: ["OVA", "Movie"]) == .movies)
    }
}
