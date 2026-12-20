import Foundation
import MangaData
import MediaRuntime
import Testing
@testable import Tachiyomi

/// AniList-backed anime pages (`docs/anilist-search.md`): urls, episode counts, the stored detail, the source episode
/// pick, stream labels, Match with AniList's ranking and the "Watching from" keys.
struct AniListTitleTests {
    let frieren = CatalogMedia(
        id: 154_587,
        idMal: 52991,
        romaji: "Sousou no Frieren",
        english: "Frieren: Beyond Journey's End",
        userPreferred: "Sousou no Frieren",
        format: "TV",
        status: "FINISHED",
        episodes: 28,
        seasonYear: 2023,
        banner: "https://img/banner.jpg"
    )

    @Test func urlsRoundTrip() {
        #expect(AniListTitle.url(154_587) == "anime/154587")
        #expect(AniListTitle.id(of: "anime/154587") == 154_587)
        #expect(AniListTitle.episode(of: AniListTitle.episodeURL(154_587, 3))?.number == 3)
        #expect(AniListTitle.episode(of: "anime/154587") == nil)
        #expect(MediaRecord.anilistSourceID != MediaRecord.stremioSourceID)
    }

    @Test func episodeCountFollowsTheSchedule() {
        var airing = frieren
        airing.status = "RELEASING"
        airing.nextEpisode = 5
        var unknown = frieren
        unknown.episodes = nil
        var movie = frieren
        movie.format = "MOVIE"
        movie.episodes = nil
        #expect(AniListTitle.episodeCount(frieren, aniZipCount: nil) == 28)
        #expect(AniListTitle.episodeCount(airing, aniZipCount: nil) == 4)
        #expect(AniListTitle.episodeCount(unknown, aniZipCount: 12) == 12)
        #expect(AniListTitle.episodeCount(movie, aniZipCount: nil) == 1)
    }

    @Test func detailCarriesIdsTitlesAndEpisodes() {
        let detail = AniListTitle.detail(frieren, extras: [1: EpisodeExtra(title: "The Journey's End")], english: true)
        #expect(detail.title == "Frieren: Beyond Journey's End")
        #expect(detail.anilistId == 154_587)
        #expect(detail.malId == 52991)
        #expect(detail.episodes.count == 28)
        #expect(detail.episodes.first?.title == "The Journey's End")
        #expect(detail.episodes.first?.url == "anime/154587/1")
        #expect(AniListTitle.detail(frieren, extras: [:], english: false).title == "Sousou no Frieren")
    }

    private func episode(_ number: Double) -> MediaEpisode {
        MediaEpisode(json: .object(["url": .string("src/\(Int(number))"), "number": .number(number)]))
    }

    @Test func sourceEpisodeByNumberOrPosition() {
        #expect(AniListTitle.sourceEpisode((1 ... 12).map { episode(Double($0)) }, number: 3)?.url == "src/3")
        #expect(AniListTitle.sourceEpisode((1 ... 12).map { episode(Double($0)) }, number: 13) == nil)
        #expect(AniListTitle.sourceEpisode((13 ... 24).map { episode(Double($0)) }, number: 2)?.url == "src/14")
    }

    @Test func streamsAreLabelledWithTheirSource() {
        #expect(AniListTitle.streamLabel("TestMedia", "HD-1") == "TestMedia · HD-1")
        #expect(AniListTitle.streamLabel("TestMedia", nil) == "TestMedia")
    }

    @Test @MainActor func confidentMatchRanksFirst() {
        var other = frieren
        other.id = 3
        other.romaji = "Kusuriya no Hitorigoto"
        other.english = "The Apothecary Diaries"
        other.userPreferred = nil
        let ranked = AniListMatchSheet.ranked([other, frieren], titles: ["Frieren: Beyond Journey's End"])
        #expect(ranked.first?.media.id == 154_587)
        #expect((ranked.first?.score ?? 0) >= CatalogMatchScoring.accept)
    }

    @Test func watchChoiceKeys() {
        #expect(WatchChoice.sourceID(WatchChoice.source(42)) == 42)
        #expect(WatchChoice.sourceID(WatchChoice.addons) == nil)
    }
}

/// Every list opens a catalog title the way Search does: the AniList-backed detail, never a matcher that can come back
/// empty.
struct CatalogOpenRouteTests {
    @Test func everyListOpensTheSameDetailRoute() {
        // Rows, See all, schedule and recommendations hand over the same media, with or without the extras a
        // particular AniList query happens to return.
        let full = CatalogMedia(id: 154_587, idMal: 52991, romaji: "Sousou no Frieren", english: "Frieren")
        let bare = CatalogMedia(id: 154_587, romaji: "Sousou no Frieren", english: "Frieren")
        #expect(AniListTitle.route(full, english: false) == AniListTitle.route(bare, english: false))
        guard case let .mediaDetail(target) = AniListTitle.route(full, english: true) else {
            Issue.record("not the title detail")
            return
        }
        #expect(target.sourceID == MediaRecord.anilistSourceID)
        #expect(target.url == "anime/154587")
        #expect(target.title == "Frieren")
    }
}
