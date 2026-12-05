import Foundation
import MangaData
import MediaCore
import Testing
@testable import Tachiyomi

/// A Stremio title detected as anime (`docs/stremio-anime-detect.md`): stored as anime when not in the library,
/// "Move to Anime" when it is, and the kind survives the next meta refresh.
@MainActor
struct StremioAnimeTests {
    private let ids = AnimeDetect.IDs(anilistID: 212_888, malID: 64340, kitsuID: nil, via: .anilist, score: 100)
    private let meta = StremioMeta(
        id: "tt43691353",
        type: "series",
        name: "Overgeared",
        releaseInfo: "2026–",
        genres: ["Animation"],
        country: "Japan",
        imdbID: "tt43691353",
        videos: [StremioVideo(id: "tt43691353:1:1", title: "Episode 1", season: 1, episode: 1)]
    )
    private let target = MediaTarget(
        sourceID: MediaRecord.stremioSourceID,
        url: "series/tt43691353",
        title: "Overgeared",
        kind: .tv
    )

    private func stored(_ database: AppDatabase, favorite: Bool) async throws -> MediaDetailModel {
        let result = try await StremioEntryStore.store(meta, target: target, database: database)
        let id = try #require(result.media.id)
        if favorite {
            try await database.setMediaFavorite(mediaID: id, true)
        }
        let model = MediaDetailModel(target: target)
        model.media = try await database.media(id: id)
        return model
    }

    @Test func notInLibraryBecomesAnime() async throws {
        let database = try AppDatabase.inMemory()
        let model = try await stored(database, favorite: false)
        #expect(model.mediaKind == .tv)
        await model.receive(ids, database: database)
        #expect(model.mediaKind == .anime)
        #expect(model.animeSuggestion == nil)
        #expect(model.linkedAniListID == 212_888)
        let id = try #require(model.media?.id)
        let external = try await database.externalIDs(mediaID: id)
        #expect(external["anilist"] == "212888")
        #expect(external["mal"] == "64340")
        #expect(external["imdb"] == "tt43691353")
        // The next meta refresh keeps it anime.
        let again = try await StremioEntryStore.store(meta, target: target, database: database)
        #expect(again.media.kind == .anime)
    }

    @Test func inLibraryOffersMoveToAnime() async throws {
        let database = try AppDatabase.inMemory()
        let model = try await stored(database, favorite: true)
        await model.receive(ids, database: database)
        #expect(model.mediaKind == .tv)
        #expect(model.animeSuggestion == ids)
        #expect(try await database.mediaLibrary(kinds: [.anime]).isEmpty)
        await model.moveToAnime(database: database)
        #expect(model.mediaKind == .anime)
        #expect(model.animeSuggestion == nil)
        #expect(try await database.mediaLibrary(kinds: [.anime]).count == 1)
    }

    @Test func animeSourcesOnlyForTheFirstSeason() async throws {
        let database = try AppDatabase.inMemory()
        let model = try await stored(database, favorite: false)
        #expect(!model.asksAnimeSources(season: 1))
        await model.receive(ids, database: database)
        #expect(model.asksAnimeSources(season: 1))
        #expect(model.asksAnimeSources(season: nil))
        #expect(!model.asksAnimeSources(season: 2))
    }
}

/// The subtitle languages filter the player's lists once the viewer saved them (`docs/subtitle-languages.md`).
@MainActor
struct SubtitleLanguagesChosenTests {
    @Test func chosenOnlyOnceSaved() throws {
        let defaults = try #require(UserDefaults(suiteName: "subtitle-langs-\(UUID().uuidString)"))
        let settings = PlayerSettings(defaults: defaults)
        #expect(!settings.subtitleLanguagesChosen)
        settings.subtitleLanguages = ["en", "et"]
        #expect(settings.subtitleLanguagesChosen)
        #expect(PlayerSettings(defaults: defaults).subtitleLanguages == ["en", "et"])
    }
}
