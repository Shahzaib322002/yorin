import Foundation
import MangaData
import MediaCore
import Testing
@testable import Tachiyomi

struct ShowKindTests {
    @Test func kindFromTheStoredKindAndAniListFormat() {
        #expect(ShowKind(kind: .movie) == .movie)
        #expect(ShowKind(kind: .tv) == .tv)
        #expect(ShowKind(kind: .anime) == .anime)
        #expect(ShowKind(kind: .anime, aniListFormat: "MOVIE", episodeCount: 1) == .animeFilm)
        // A "movie" with several episodes on the source keeps the episode list.
        #expect(ShowKind(kind: .anime, aniListFormat: "MOVIE", episodeCount: 3) == .anime)
        #expect(ShowKind.animeFilm.usesMovieLayout && ShowKind.animeFilm.isAnime)
        #expect(ShowKind.animeFilm.label == "ANIME")
        #expect(ShowKind.tv.label == "TV SERIES")
    }

    @Test func stremioUrlsGiveTheKindBeforeLoading() {
        let movie = MediaTarget(sourceID: MediaRecord.stremioSourceID, url: "movie/tt1375666", title: "")
        let series = MediaTarget(sourceID: MediaRecord.stremioSourceID, url: "series/tt0903747", title: "")
        let anime = MediaTarget(sourceID: 42, url: "/watch/x", title: "")
        #expect(ShowKind.guess(target: movie) == .movie)
        #expect(ShowKind.guess(target: series) == .tv)
        #expect(ShowKind.guess(target: anime) == .anime)
    }

    @Test func accentsAndTextOnThem() {
        #expect(ShowKind.movie.onAccent != .white)
        #expect(ShowKind.tv.onAccent == .white)
    }
}

struct ShowFactsTests {
    @Test func animeFactsOnePerLineWithoutBlanks() {
        let facts = ShowFacts.anime(year: "2023", format: "TV", episodes: 28, status: "RELEASING", studio: "Madhouse")
        #expect(facts.map(\.text) == ["2023 · TV · 28 episodes", "Releasing", "Madhouse"])
        #expect(facts[1].icon == "sparkles")
        #expect(ShowFacts.anime(year: nil, format: nil, episodes: nil, status: nil, studio: nil).isEmpty)
    }

    @Test func tvFacts() {
        let facts = ShowFacts.tv(
            years: "2008–2013", certification: "TV-MA", seasons: 5, episodes: 62,
            status: "Ended", network: "AMC", runtimeMinutes: 47
        )
        #expect(facts.map(\.text) == ["2008–2013 · TV-MA", "5 seasons · 62 episodes", "Ended", "AMC", "47 min"])
        #expect(ShowFacts.tv(
            years: nil, certification: nil, seasons: 1, episodes: 1,
            status: nil, network: nil, runtimeMinutes: nil
        ).map(\.text) == ["1 season · 1 episode"])
    }

    @Test func movieLineAndRuntimes() {
        #expect(ShowFacts.movie(year: "2021", runtimeMinutes: 155, certification: "PG-13") == "2021 · 2h 35m · PG-13")
        #expect(ShowFacts.hoursAndMinutes(45) == "45m")
        #expect(ShowFacts.hoursAndMinutes(120) == "2h")
        #expect(ShowFacts.minutes("148 min") == 148)
        #expect(ShowFacts.minutes("2h 28min") == 148)
        #expect(ShowFacts.years("2008-2013") == "2008–2013")
        #expect(ShowFacts.years(nil, first: 2019, last: 2024, ended: true) == "2019–2024")
        #expect(ShowFacts.years(nil, first: 2019, last: 2024, ended: false) == "2019–")
    }

    @Test func tmdbDetailsParse() {
        let member: [String: Any] = [
            "id": 1,
            "name": "Leonardo DiCaprio",
            "character": "Cobb",
            "profile_path": "/a.jpg",
        ]
        let root: [String: Any] = [
            "runtime": 148, "tagline": "Your mind is the scene of the crime.", "vote_average": 8.4, "vote_count": 3000,
            "release_date": "2010-07-15",
            "release_dates": ["results": [["iso_3166_1": "US", "release_dates": [["certification": "PG-13"]]]]],
            "credits": ["cast": [member]],
            "recommendations": ["results": [["id": 2, "title": "Interstellar", "release_date": "2014-11-05"]]],
            "videos": ["results": [["site": "YouTube", "type": "Trailer", "official": true, "key": "YoHD9XEInc0"]]],
        ]
        let details = TMDBClient.parseDetails(root, id: 27205, isTV: false)
        #expect(details.runtimeMinutes == 148)
        #expect(details.certification == "PG-13")
        #expect(details.rating == 8.4)
        #expect(details.cast.first?.profileURL == "https://image.tmdb.org/t/p/w185/a.jpg")
        #expect(details.recommendations.first?.year == 2014)
        #expect(details.trailerKey == "YoHD9XEInc0")
        var few = details
        few.voteCount = 5
        #expect(few.rating == nil)
    }

    @Test func stremioMetaBecomesTheShowPagesMeta() throws {
        let json = #"""
        {"meta":{"id":"tt0903747","type":"series","name":"Breaking Bad","imdb_id":"tt0903747","moviedb_id":1396,
        "imdbRating":"9.5","trailerStreams":[{"ytId":"HhesaQXLuRY"}],
        "videos":[{"id":"tt0903747:1:1","season":1,"episode":1,"name":"Pilot","rating":"8.9"},
        {"id":"tt0903747:0:1","season":0,"episode":1,"name":"Special"}]}}
        """#
        let meta = try #require(StremioParser.meta(Data(json.utf8)))
        let page = CinemetaMeta(stremio: meta)
        #expect(page.imdbID == "tt0903747")
        #expect(page.tmdbID == 1396)
        #expect(page.trailers == ["HhesaQXLuRY"])
        #expect(page.videos[CinemetaMeta.Key(season: 1, episode: 1)]?.title == "Pilot")
        #expect(page.videos[CinemetaMeta.Key(season: 1, episode: 1)]?.rating == 8.9)
        // Specials stay out of the library's episode list.
        #expect(StremioLibrary.episodes(meta).map(\.url) == ["series/tt0903747:1:1"])
    }
}
