import Foundation
import Testing
@testable import Tachiyomi

/// Batch F: the season cards' names and posters from TMDB.
struct SeasonCardTests {
    @Test func tmdbSeasonsGiveOwnNamesAndPosters() {
        let art = TMDBClient.seasonArt([
            ["season_number": 0, "name": "Specials", "poster_path": "/s0.jpg"],
            ["season_number": 1, "name": "Season 1", "poster_path": "/s1.jpg"],
            ["season_number": 2, "name": "Book Two: Earth", "poster_path": ""],
            ["season_number": 3, "name": "Season 3"],
            ["name": "No number"],
        ])
        #expect(art[0] == TMDBSeasonArt(name: nil, posterURL: "https://image.tmdb.org/t/p/w342/s0.jpg"))
        #expect(art[1]?.name == nil)
        #expect(art[2] == TMDBSeasonArt(name: "Book Two: Earth", posterURL: nil))
        // Nothing of its own: left out, so the card falls back to the show's poster and "Season 3".
        #expect(art[3] == nil)
        #expect(art.count == 3)
        #expect(TMDBClient.seasonArt(nil).isEmpty)
    }

    @MainActor
    @Test func seasonTitles() {
        #expect(MediaDetailModel.seasonTitle(0) == "Specials")
        #expect(MediaDetailModel.seasonTitle(2) == "Season 2")
    }
}
