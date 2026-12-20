import MediaCore
import Testing

struct StremioAnimeKindTests {
    @Test func extensionWithOnlyAnimeTypes() {
        #expect(StremioAnimeKind.isAnime(id: "tt1", genres: [], extensionTypes: ["Anime", "animemovie", "OVA"]))
    }

    @Test func mixedExtensionDecidesNothing() {
        #expect(!StremioAnimeKind.isAnime(id: "tt1", genres: [], extensionTypes: ["Anime", "TvSeries"]))
        #expect(!StremioAnimeKind.isAnime(id: "tt1", genres: [], extensionTypes: []))
        #expect(!StremioAnimeKind.isAnime(id: "tt1", genres: [], extensionTypes: nil))
    }

    @Test func idPrefixes() {
        for id in ["kitsu:1", "mal:5", "anilist:9", "AniDB:3"] {
            #expect(StremioAnimeKind.isAnime(id: id, genres: []))
        }
        #expect(!StremioAnimeKind.isAnime(id: "tt0944947", genres: ["Drama"]))
    }

    @Test func genre() {
        #expect(StremioAnimeKind.isAnime(id: "tt1", genres: ["Action", "anime"]))
        #expect(!StremioAnimeKind.isAnime(id: "tt1", genres: ["Animation"]))
    }
}
