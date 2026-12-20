import Foundation
import MangaData
import MediaCore
import MediaRuntime
import Testing
@testable import Tachiyomi

struct ShowPaletteTests {
    private typealias RGB = ShowPalette.RGB

    @Test func vividArtWinsOverGrey() throws {
        let red = Array(repeating: RGB(200, 40, 40), count: 30)
        let grey = Array(repeating: RGB(128, 128, 128), count: 70)
        let colour = try #require(ShowPalette.dominant(red + grey))
        #expect(colour.red > 150 && colour.green < 80)
    }

    @Test func greyOrEmptyArtHasNoColour() {
        #expect(ShowPalette.dominant([]) == nil)
        #expect(ShowPalette.dominant(Array(repeating: RGB(90, 90, 92), count: 100)) == nil)
        // One speck of colour in 100 pixels is under the 4 % share.
        let speck = [RGB(0, 200, 0)] + Array(repeating: RGB(20, 20, 20), count: 99)
        #expect(ShowPalette.dominant(speck) == nil)
    }

    @Test func fallsBackToAniListColourThenTheTheme() {
        let sampled = RGB(10, 120, 200)
        #expect(ShowPalette.pick(sampled: sampled, aniListColour: "#ff0000") == sampled)
        #expect(ShowPalette.pick(sampled: nil, aniListColour: "#e4a15d") == RGB(0xE4, 0xA1, 0x5D))
        #expect(ShowPalette.pick(sampled: nil, aniListColour: "e4a15d") == RGB(0xE4, 0xA1, 0x5D))
        #expect(ShowPalette.pick(sampled: nil, aniListColour: "#bad") == nil)
        #expect(ShowPalette.pick(sampled: nil, aniListColour: nil) == nil)
        let background = RGB(250, 250, 250)
        #expect(ShowPalette.pageColour(nil, background: background, dark: false) == background)
    }

    @Test func tintIsCalmForEachTheme() {
        let vivid = RGB(255, 0, 80)
        let dark = ShowPalette.hsl(ShowPalette.tint(vivid, dark: true))
        #expect(dark.lightness >= 0.21 && dark.lightness <= 0.31)
        #expect(dark.saturation <= 0.56)
        let light = ShowPalette.hsl(ShowPalette.tint(vivid, dark: false))
        #expect(light.lightness >= 0.87 && light.lightness <= 0.93)
        #expect(light.saturation <= 0.46)
    }
}

struct AniListShowTests {
    static let body = """
    {"data": {"Media": {
      "id": 154587, "idMal": 52991, "siteUrl": "https://anilist.co/anime/154587",
      "title": {"romaji": "Sousou no Frieren", "english": "Frieren: Beyond Journey's End", "native": "葬送のフリーレン"},
      "synonyms": ["Frieren at the Funeral"],
      "coverImage": {"large": "https://img/cover.jpg", "color": "#e4a15d"},
      "bannerImage": "https://img/banner.jpg",
      "description": "During their<br>decade-long quest <i>to</i> defeat the Demon King.",
      "format": "TV", "status": "FINISHED", "season": "FALL", "seasonYear": 2023, "episodes": 28,
      "duration": 24, "source": "MANGA", "averageScore": 90, "meanScore": 89,
      "genres": ["Adventure", "Drama"],
      "tags": [{"name": "Elf", "rank": 95, "isMediaSpoiler": false, "isGeneralSpoiler": false},
               {"name": "Twist", "rank": 80, "isMediaSpoiler": true, "isGeneralSpoiler": false},
               {"name": "Minor", "rank": 20, "isMediaSpoiler": false, "isGeneralSpoiler": false}],
      "startDate": {"year": 2023, "month": 9, "day": 29},
      "endDate": {"year": 2024, "month": 3, "day": 22},
      "studios": {"nodes": [{"name": "MADHOUSE"}]},
      "externalLinks": [{"site": "Crunchyroll", "url": "https://crunchyroll.com/frieren"}],
      "characters": {"edges": [
        {"role": "MAIN", "node": {"id": 1, "name": {"full": "Frieren"}, "image": {"medium": "f.jpg"}},
         "voiceActors": [{"id": 9, "name": {"full": "Atsumi Tanezaki"}, "image": {"medium": "a.jpg"}}]},
        {"role": "SUPPORTING", "node": {"id": 2, "name": {"full": "Himmel"}, "image": null}, "voiceActors": []}
      ]},
      "relations": {"edges": [
        {"relationType": "SOURCE", "node": {"id": 10, "type": "MANGA", "format": "MANGA", "title": {"romaji": "Frieren"}}},
        {"relationType": "OTHER", "node": {"id": 11, "type": "ANIME", "format": "MUSIC", "title": {"romaji": "Sunny"}}},
        {"relationType": "SIDE_STORY", "node": {"id": 12, "type": "ANIME", "format": "ONA", "seasonYear": 2023,
          "title": {"romaji": "Sousou no Frieren: Mahou"}, "coverImage": {"medium": "s.jpg"}}},
        {"relationType": "SEQUEL", "node": {"id": 13, "idMal": 99, "type": "ANIME", "format": "TV", "status": "FINISHED",
          "seasonYear": 2026, "title": {"romaji": "Sousou no Frieren 2", "english": "Frieren Season 2"}}}
      ]}
    }}}
    """

    @Test func parsesHeaderRatingAndDetails() throws {
        let show = try #require(AniListShowClient.parse(Data(Self.body.utf8)))
        #expect(show.id == 154_587)
        #expect(show.malID == 52991)
        #expect(show.title == "Sousou no Frieren")
        #expect(show.englishTitle == "Frieren: Beyond Journey's End")
        #expect(show.color == "#e4a15d")
        #expect(show.banner == "https://img/banner.jpg")
        #expect(show.description == "During their\ndecade-long quest to defeat the Demon King.")
        #expect(show.rating == 9.0)
        #expect(show.studios == ["MADHOUSE"])
        #expect(show.startDate == ShowDate(year: 2023, month: 9, day: 29))
        #expect(AniListShow(id: 1, title: "x", meanScore: 75).rating == 7.5)
        #expect(AniListShow(id: 1, title: "x").rating == nil)
    }

    @Test func parsesCastWithJapaneseVoiceActors() throws {
        let show = try #require(AniListShowClient.parse(Data(Self.body.utf8)))
        #expect(show.characters.map(\.person.name) == ["Frieren", "Himmel"])
        #expect(show.characters[0].voiceActor?.name == "Atsumi Tanezaki")
        #expect(show.characters[0].role == "MAIN")
        #expect(show.characters[1].voiceActor == nil)
        #expect(AniListShowClient.humanize("SUPPORTING") == "Supporting")
        #expect(AniListShowClient.humanize("SIDE_STORY") == "Side story")
        #expect(AniListShowClient.humanize("TV") == "TV")
        #expect(AniListShowClient.humanize("") == nil)
    }

    @Test func relationsAreAnimeOnlyInStoryOrder() throws {
        let show = try #require(AniListShowClient.parse(Data(Self.body.utf8)))
        let watchable = AniListShowClient.watchable(show.relations)
        #expect(watchable.map(\.anilistID) == [13, 12])
        #expect(watchable[0].title == "Frieren Season 2")
        #expect(watchable[0].altTitle == "Sousou no Frieren 2")
        #expect(watchable[0].relation == "SEQUEL")
        #expect(ShowInfo(anilist: show).relations.count == 2)
    }

    @Test func detailsRowsTagsAndLinks() throws {
        let show = try #require(AniListShowClient.parse(Data(Self.body.utf8)))
        let details = ShowDetails(info: ShowInfo(anilist: show), source: .init(name: "TestMedia", status: "Ongoing"))
        let rows = Dictionary(uniqueKeysWithValues: details.rows.map { ($0.label, $0.value) })
        #expect(details.rows.first?.label == "Watching on")
        #expect(rows["Watching on"] == "TestMedia")
        #expect(rows["Season"] == "Fall 2023")
        #expect(rows["Aired"] == "Sep 29, 2023 – Mar 22, 2024")
        #expect(rows["Status"] == "Finished")
        #expect(rows["Episode length"] == "24 min")
        #expect(rows["Average score"] == "90%")
        #expect(rows["Source"] == "Manga")
        #expect(details.tags == ["Elf"])
        #expect(details.alsoKnownAs == ["Frieren: Beyond Journey's End", "Frieren at the Funeral"])
        #expect(details.links.map(\.site) == ["AniList", "MyAnimeList", "Crunchyroll"])
        // Without AniList the source's facts fill in.
        let plain = ShowDetails(info: nil, source: .init(name: "Demo", status: "Finished", studios: ["Studio"]))
        #expect(plain.rows.map(\.label) == ["Watching on", "Status", "Studios"])
    }

    @Test func relationMatchNeedsAStrongTitleAndPrefersTheCurrentSource() {
        let relation = ShowRelation(
            anilistID: 13, malID: nil, relation: "SEQUEL", type: "ANIME", title: "Frieren Season 2",
            altTitle: "Sousou no Frieren 2", cover: nil, format: "TV", status: nil, year: 2026, episodes: nil
        )
        func match(_ source: Int64, _ title: String, year: String? = "2026") -> RelationFinder.Match {
            RelationFinder.Match(sourceID: source, item: MediaItem(json: .object([
                "id": .string(title), "title": .string(title), "url": .string("/\(title)"),
                "year": year.map { .string($0) } ?? .null,
            ])))
        }
        let candidates = [match(1, "Frieren Season 2"), match(2, "Frieren Season 2"), match(3, "Something else")]
        #expect(RelationFinder.best(relation, candidates: candidates, preferredSourceID: 2)?.sourceID == 2)
        #expect(RelationFinder.best(relation, candidates: [match(3, "Something else")], preferredSourceID: nil) == nil)
        #expect(RelationFinder.best(
            relation,
            candidates: [match(1, "Frieren Season 2", year: "2019")],
            preferredSourceID: nil
        ) == nil)
    }
}

struct EpisodeExtrasTests {
    @Test func aniZipEpisodesByNumber() {
        let body = """
        {"episodes": {
          "1": {"title": {"en": "The Journey's End"}, "airDateUtc": "2023-09-29T15:00:00Z", "runtime": 24,
                "rating": "8.1", "image": "https://img/1.jpg"},
          "2": {"title": {"en": "Episode 2", "x-jat": "Episode 2"}, "airdate": "2023-10-06", "length": 25},
          "S1": {"title": {"en": "Special"}}
        }}
        """
        let extras = EpisodeExtras.fromAniZip(Data(body.utf8))
        #expect(extras.keys.sorted() == [1, 2])
        #expect(extras[1]?.title == "The Journey's End")
        #expect(extras[1]?.rating == 8.1)
        #expect(extras[1]?.runtimeMinutes == 24)
        #expect(extras[1]?.airDate == Date(timeIntervalSince1970: 1_695_999_600))
        #expect(extras[2]?.title == nil)
        #expect(extras[2]?.runtimeMinutes == 25)
        #expect(extras[2]?.airDate != nil)
    }

    @Test func sourceFieldsScaleScoresAndReadDates() {
        let episode = MediaEpisode(json: .object([
            "number": 5, "url": "/5", "aired": "2023-10-27", "score": 83,
        ]))
        let extra = EpisodeExtras.fromSource(episode)
        #expect(extra.rating == 8.3)
        #expect(extra.airDate != nil)
        #expect(EpisodeExtras.fromSource(MediaEpisode(json: .object(["number": 1, "url": "/1"]))).isEmpty)
        #expect(EpisodeExtras.isGeneric("Episode 12"))
        #expect(EpisodeExtras.isGeneric("ep. 3"))
        #expect(!EpisodeExtras.isGeneric("Episode of the Hero"))
        #expect(EpisodeExtras.parseDate("2023-09-29T15:00:00+09:00") != nil)
        #expect(EpisodeExtras.parseDate("soon") == nil)
    }

    @Test func mergeOrderIsSourceThenAniZipThenCinemeta() {
        let source = ["/1": EpisodeExtra(rating: 9.5)]
        let aniZip = [1: EpisodeExtra(rating: 8.0, title: "From ani.zip"), 2: EpisodeExtra(title: "Two")]
        let cinemeta = [
            CinemetaMeta.Key(season: 1, episode: 2): EpisodeExtra(title: "Cinemeta two"),
            CinemetaMeta.Key(season: 1, episode: 3): EpisodeExtra(title: "Cinemeta three"),
        ]
        func merged(_ url: String, _ number: Double) -> EpisodeExtra? {
            EpisodeExtras.merged(
                url: url,
                number: number,
                season: -1,
                from: .init(source: source, aniZip: aniZip, cinemeta: cinemeta)
            )
        }
        #expect(merged("/1", 1)?.rating == 9.5)
        #expect(merged("/1", 1)?.title == "From ani.zip")
        #expect(merged("/2", 2)?.title == "Two")
        #expect(merged("/3", 3)?.title == "Cinemeta three")
        #expect(merged("/4", 4.5) == nil)
        // The row takes the catalogue's title only when its own is generic, and the runtime when it has none.
        let episode = PlayerEpisode(id: 1, number: 1, title: "Episode 1", stillURL: nil, season: nil)
        let row = ShowEpisode(episode, extra: EpisodeExtra(runtimeMinutes: 24, title: "The Journey's End"))
        #expect(row.heading == "E1 · The Journey's End")
        #expect(row.durationMs == 24 * 60000)
        let named = PlayerEpisode(id: 2, number: 2, title: "Own title", stillURL: nil, season: nil)
        #expect(ShowEpisode(named, extra: EpisodeExtra(title: "Other")).heading == "E2 · Own title")
    }

    @Test func cinemetaMeta() throws {
        let body = """
        {"meta": {"imdb_id": "tt0903747", "cast": ["Bryan Cranston", "Aaron Paul"], "director": "Vince Gilligan",
          "writer": ["Vince Gilligan"], "genres": ["Drama"], "imdbRating": "9.5", "runtime": "49 min",
          "releaseInfo": "2008–2013", "country": "USA", "background": "https://img/bg.jpg",
          "videos": [{"season": 1, "episode": 1, "name": "Pilot", "released": "2008-01-20T12:00:00.000Z",
                      "thumbnail": "https://img/p.jpg", "rating": 8.9}]}}
        """
        let meta = try #require(CinemetaMeta.parse(Data(body.utf8)))
        #expect(meta.imdbID == "tt0903747")
        #expect(meta.directors == ["Vince Gilligan"])
        #expect(meta.imdbRating == 9.5)
        let pilot = try #require(meta.videos[CinemetaMeta.Key(season: 1, episode: 1)])
        #expect(pilot.title == "Pilot")
        #expect(pilot.airDate != nil)
        #expect(ShowInfo(cinemeta: meta).rating?.source == "IMDb")
        let details = ShowDetails(info: ShowInfo(cinemeta: meta), source: .init())
        #expect(details.rows.map(\.label) == ["Released", "Runtime", "Director", "Writers", "Country", "IMDb rating"])
        let detail = MediaDetail(json: .object(["title": "Breaking Bad", "url": "/bb", "imdbId": "tt0903747"]))
        #expect(CinemetaMeta.imdbID(of: detail) == "tt0903747")
    }
}

struct EpisodeDisplayTests {
    private func row(_ number: Double, title: String = "", seen: Bool = false, filler: Bool = false) -> ShowEpisode {
        var episode = PlayerEpisode(id: Int64(number * 10), number: number, title: title, stillURL: nil, season: nil)
        episode.seen = seen
        episode.filler = filler
        return ShowEpisode(episode, extra: nil)
    }

    @Test func encodesLikeAndroidAndKeepsDefaultsForMissingKeys() {
        #expect(EpisodeDisplay().encoded == "d=0;g=0;a=0;r=1;w=0;f=0")
        var display = EpisodeDisplay()
        display.grid = true
        display.hideFiller = true
        #expect(EpisodeDisplay.decode(display.encoded) == display)
        let partial = EpisodeDisplay.decode("d=1;x=1")
        #expect(partial?.descending == true)
        #expect(partial?.showRatings == true)
        #expect(EpisodeDisplay.decode("") == nil)
    }

    @Test func filtersSearchAndSort() {
        let rows = [row(1, title: "The Journey's End", seen: true), row(2, title: "Magic"), row(3, filler: true)]
        var display = EpisodeDisplay()
        #expect(display.apply(rows, query: "").map(\.episode.number) == [1, 2, 3])
        #expect(display.apply(rows, query: "e2").map(\.episode.number) == [2])
        #expect(display.apply(rows, query: "ep 3").map(\.episode.number) == [3])
        #expect(display.apply(rows, query: "journey").map(\.episode.number) == [1])
        #expect(display.apply(rows, query: "nothing").isEmpty)
        display.hideWatched = true
        display.hideFiller = true
        #expect(display.apply(rows, query: "").map(\.episode.number) == [2])
        display = EpisodeDisplay()
        display.descending = true
        #expect(display.apply(rows, query: "").map(\.episode.number) == [3, 2, 1])
    }

    @Test func perTitleOptionsFallBackToTheDefault() throws {
        let defaults = try #require(UserDefaults(suiteName: "EpisodeDisplayTests-\(UUID().uuidString)"))
        let store = EpisodeDisplayStore(defaults: defaults)
        #expect(store.get("a") == EpisodeDisplay())
        #expect(!store.hasOwn("a"))
        var own = EpisodeDisplay()
        own.grid = true
        store.set("a", own)
        #expect(store.hasOwn("a"))
        #expect(store.get("a").grid)
        #expect(!store.get("b").grid)
        own.showAirDates = true
        store.setDefault("a", own)
        #expect(!store.hasOwn("a"))
        #expect(store.get("b").showAirDates)
        #expect(defaults.string(forKey: EpisodeDisplayStore.defaultKey) == "d=0;g=1;a=1;r=1;w=0;f=0")
        #expect(EpisodeDisplayStore.key(for: "1|/x") == EpisodeDisplayStore.key(for: "1|/x"))
        #expect(EpisodeDisplayStore.key(for: "1|/x").hasPrefix("pref_media_episode_display_"))
    }
}

struct MediaCategoryToolsTests {
    @Test func categoryCRUD() async throws {
        let database = try AppDatabase.inMemory()
        let first = try await database.createMediaCategory(named: "Weekly")
        let second = try await database.createMediaCategory(named: "Rewatch")
        let firstID = try #require(first.id)
        let secondID = try #require(second.id)
        try await database.renameMediaCategory(id: firstID, to: "Seasonal")
        try await database.reorderMediaCategories([secondID, firstID])
        #expect(try await database.mediaCategories().map(\.name) == ["Rewatch", "Seasonal"])
        var record = MediaRecord(kind: .anime, sourceID: 1, url: "/show", title: "Show")
        record = try await database.networkToLocalMedia(record)
        let mediaID = try #require(record.id)
        try await database.setMediaCategories(mediaID: mediaID, [firstID, secondID])
        try await database.deleteMediaCategory(id: secondID)
        #expect(try await database.mediaCategories().map(\.name) == ["Seasonal"])
        // Deleting a category leaves the title in its others.
        #expect(try await database.mediaCategoryIDs(mediaID: mediaID) == [firstID])
    }

    @Test func namesAreTrimmedAndUniqueIgnoringCase() {
        var existing = MediaCategoryRecord(name: "Watching", order: 0)
        existing.id = 1
        #expect(MediaCategoryNames.validated("  Rewatch ", existing: [existing]) == "Rewatch")
        #expect(MediaCategoryNames.validated("watching", existing: [existing]) == nil)
        #expect(MediaCategoryNames.validated("   ", existing: [existing]) == nil)
        #expect(MediaCategoryNames.validated("WATCHING", existing: [existing], excluding: 1) == "WATCHING")
    }

    @Test func threeStateChecksApplyOnlyWhatWasTouched() {
        let one = MediaLibraryItem(id: 1, title: "One", categoryIDs: [10, 20])
        let two = MediaLibraryItem(id: 2, title: "Two", categoryIDs: [10])
        var checks = MediaCategorySelection.checks(categories: [10, 20, 30], items: [one, two])
        #expect(checks == [10: .on, 20: .mixed, 30: .off])
        #expect(MediaCategoryCheck.mixed.tapped == .on)
        #expect(MediaCategoryCheck.on.tapped == .off)
        #expect(MediaCategorySelection.apply(checks, to: [one, two]).isEmpty)
        checks[30] = .on
        checks[10] = .off
        let changes = MediaCategorySelection.apply(checks, to: [one, two])
        #expect(changes[1].map(Set.init) == [20, 30])
        #expect(changes[2].map(Set.init) == [30])
    }

    @Test func librarySorts() {
        var old = MediaLibraryItem(id: 1, title: "Beta", lastSeen: 100)
        old.dateAdded = 5
        old.newEpisodes = 3
        var recent = MediaLibraryItem(id: 2, title: "alpha", lastSeen: 50)
        recent.dateAdded = 9
        let items = [old, recent]
        #expect(MediaLibrarySort.title.sorted(items, reversed: false) { $0.sortFields }.map(\.id) == [2, 1])
        #expect(MediaLibrarySort.title.sorted(items, reversed: true) { $0.sortFields }.map(\.id) == [1, 2])
        #expect(MediaLibrarySort.lastWatched.sorted(items, reversed: false) { $0.sortFields }.map(\.id) == [1, 2])
        #expect(MediaLibrarySort.dateAdded.sorted(items, reversed: false) { $0.sortFields }.map(\.id) == [2, 1])
        #expect(MediaLibrarySort.newEpisodes.sorted(items, reversed: false) { $0.sortFields }.map(\.id) == [1, 2])
    }
}
