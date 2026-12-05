import Foundation
import Testing
@testable import MediaCore

struct EpisodePanelSeasonsTests {
    private struct Episode: Equatable {
        var id: Int
        var season: Int
        var number: Double
    }

    private typealias Panel = EpisodePanelSeasons

    /// Season 2 E2, Specials E1, S1 E1, S2 E1, S1 E2.
    private let show = [
        Episode(id: 1, season: 2, number: 2),
        Episode(id: 2, season: 0, number: 1),
        Episode(id: 3, season: 1, number: 1),
        Episode(id: 4, season: 2, number: 1),
        Episode(id: 5, season: 1, number: 2),
    ]

    private func list(_ episodes: [Episode], _ season: Int?) -> [Episode] {
        Panel.episodes(episodes, season: season, seasonOf: \.season, numberOf: \.number)
    }

    @Test func listsSeasonsInOrderWithSpecialsLastAndCountsThem() {
        #expect(Panel.seasons(show.map(\.season)) == [
            .init(number: 1, label: "Season 1", count: 2),
            .init(number: 2, label: "Season 2", count: 2),
            .init(number: 0, label: "Specials", count: 1),
        ])
    }

    @Test func noSelectorForOneSeasonOrAbsoluteNumbering() {
        #expect(Panel.seasons([1, 1, 1]).isEmpty)
        #expect(Panel.seasons([-1, -1, -1]).isEmpty)
        #expect(Panel.seasons([]).isEmpty)
        #expect(Panel.seasons([0, 0]).isEmpty)
    }

    @Test func keepsEpisodesWithoutASeasonAsOther() {
        let mixed = [Episode(id: 1, season: 1, number: 1), Episode(id: 2, season: -1, number: 7)]
        #expect(Panel.seasons(mixed.map(\.season)).map(\.label) == ["Season 1", "Other"])
        #expect(Panel.seasons(mixed.map(\.season)).last?.count == 1)
        #expect(list(mixed, Panel.noSeason).map(\.number) == [7])
    }

    @Test func opensOnThePlayingSeasonElseTheFirst() {
        let seasons = Panel.seasons(show.map(\.season))
        #expect(Panel.openingSeason(playing: 2, in: seasons) == 2)
        #expect(Panel.openingSeason(playing: 0, in: seasons) == 0)
        #expect(Panel.openingSeason(playing: 7, in: seasons) == 1)
        #expect(Panel.openingSeason(playing: nil, in: seasons) == 1)
        #expect(Panel.openingSeason(playing: 2, in: []) == nil)
        let mixed = Panel.seasons([1, -1])
        #expect(Panel.openingSeason(playing: -1, in: mixed) == Panel.noSeason)
    }

    @Test func keepsAPickedSeasonWhileItExists() {
        let seasons = Panel.seasons(show.map(\.season))
        #expect(Panel.shownSeason(picked: 0, playing: 2, in: seasons) == 0)
        #expect(Panel.shownSeason(picked: 5, playing: 2, in: seasons) == 2)
        #expect(Panel.shownSeason(picked: nil, playing: 1, in: seasons) == 1)
        #expect(Panel.shownSeason(picked: 1, playing: 1, in: []) == nil)
    }

    @Test func listsOneSeasonInOrderOrEverythingWithoutASelector() {
        #expect(list(show, 2).map { [$0.season, Int($0.number)] } == [[2, 1], [2, 2]])
        #expect(list(show, nil).map { [$0.season, Int($0.number)] } == [[1, 1], [1, 2], [2, 1], [2, 2], [0, 1]])
        // Equal numbers keep their order.
        let twins = [Episode(id: 1, season: -1, number: 3), Episode(id: 2, season: -1, number: 3)]
        #expect(list(twins, nil).map(\.id) == [1, 2])
    }

    @Test func menuBeyondSixSeasons() {
        #expect(!Panel.usesMenu(Panel.seasons(Array(1 ... 6))))
        #expect(Panel.usesMenu(Panel.seasons(Array(1 ... 7))))
        #expect(Panel.seasons(Array(0 ... 7)).map(\.label).last == "Specials")
    }

    @Test func progressOnlyWhilePartlyWatched() {
        #expect(Panel.progress(seen: false, positionMs: 12 * 60000, durationMs: 24 * 60000) == 0.5)
        #expect(Panel.progress(seen: true, positionMs: 12 * 60000, durationMs: 24 * 60000) == nil)
        #expect(Panel.progress(seen: false, positionMs: 0, durationMs: 24 * 60000) == nil)
        #expect(Panel.progress(seen: false, positionMs: 5000, durationMs: 0) == nil)
        #expect(Panel.progress(seen: false, positionMs: 30000, durationMs: 20000) == 1)
    }
}
