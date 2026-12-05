import Foundation
import Testing
@testable import MediaCore

/// Batch F: search scoped to a section, Search's popular rows, and a series' season order.
struct BatchFTests {
    private struct Hit: Equatable {
        let kind: UnifiedSearch.Section
        let title: String
    }

    @Test func scopedSearchKeepsOnlyTheSectionsTypes() {
        let hits: [UnifiedSearch.Section: [Hit]] = [
            .library: [
                Hit(kind: .anime, title: "Frieren"), Hit(kind: .movies, title: "Dune"),
                Hit(kind: .manga, title: "Berserk"), Hit(kind: .shows, title: "Severance"),
            ],
            .movies: [Hit(kind: .movies, title: "Dune Part Two")],
            .shows: [Hit(kind: .shows, title: "Shogun")],
            .anime: [Hit(kind: .anime, title: "Dandadan")],
            .manga: [Hit(kind: .manga, title: "Vagabond")],
        ]
        let video = UnifiedSearch.scoped(hits, to: [.library, .movies, .shows]) { $0.kind }
        #expect(Set(video.keys) == [.library, .movies, .shows])
        #expect(video[.library]?.map(\.title) == ["Dune", "Severance"])
        let anime = UnifiedSearch.scoped(hits, to: [.library, .anime]) { $0.kind }
        #expect(anime[.library]?.map(\.title) == ["Frieren"])
        #expect(anime[.manga] == nil)
        let all = UnifiedSearch.scoped(hits, to: Set(UnifiedSearch.Section.allCases)) { $0.kind }
        #expect(all[.library]?.count == 4)
        // Without "In your library" in the scope there is no library row at all.
        #expect(UnifiedSearch.scoped(hits, to: [.anime]) { $0.kind }[.library] == nil)
    }

    @Test func seasonsAscendWithSpecialsLast() {
        #expect(ShowSeasons.ordered([2, 0, 1, 1, 3, 0, 2]) == [1, 2, 3, 0])
        #expect(ShowSeasons.ordered([1, 0]) == [1, 0])
        // One season (its episodes repeat the number) needs no picker.
        #expect(ShowSeasons.ordered([1, 1, 1]).isEmpty)
        #expect(ShowSeasons.ordered([Double]()).isEmpty)
        #expect(ShowSeasons.episodeCounts([1, 1, 2, 0]) == [1: 2, 2: 1, 0: 1])
    }

    @Test func popularRowsPreferCinemetaThenAnAddonsCatalog() throws {
        let cinemeta = try StremioTestData.addon(
            StremioTestData.fixtureManifest("cinemeta_manifest.json"),
            url: StremioDefaults.cinemetaURL
        )
        let other = try StremioTestData.addon(
            StremioTestData.manifest(StremioTestData.manifestJSON(
                id: "org.other",
                resources: #"["catalog","meta"]"#,
                extra: #","catalogs":[{"type":"movie","id":"trending","name":"Trending"}]"#
            )),
            url: "https://other.example/manifest.json",
            position: 1
        )
        #expect(TvDiscoverRows.popular([other, cinemeta], type: "movie", year: 2026)?.id == "popular_movies")
        #expect(TvDiscoverRows.popular([other, cinemeta], type: "series", year: 2026)?.id == "popular_series")
        #expect(TvDiscoverRows.popular([other], type: "movie", year: 2026)?.id == "catalog:org.other/movie/trending")
        #expect(TvDiscoverRows.popular([other], type: "series", year: 2026) == nil)
    }
}

/// Search results: one slot per section (its row or its placeholder), in section order, never two with one ID.
struct UnifiedSearchSlotTests {
    @Test func eachSectionOnceRowOrPlaceholder() {
        let rows = UnifiedSearch.group([.library: ["Lost"], .shows: ["Lost", "Lost Girl"]], key: { $0 })
        let slots = UnifiedSearch.slots(rows: rows, loading: [.movies, .shows, .anime])
        #expect(slots.map(\.id) == ["library", "movies", "shows", "anime"])
        // A section with results shows its row even while another lookup for it is still running.
        guard case let .row(shows) = slots[2] else {
            Issue.record("TV shows should be a row")
            return
        }
        #expect(shows.items == ["Lost Girl"])
        guard case .loading(.movies) = slots[1] else {
            Issue.record("Movies should still be loading")
            return
        }
        #expect(Set(slots.map(\.id)).count == slots.count)
    }

    @Test func finishedSectionsWithNothingAreLeftOut() {
        let rows = UnifiedSearch.group([.library: ["Lost"]], key: { $0 })
        #expect(UnifiedSearch.slots(rows: rows, loading: []).map(\.id) == ["library"])
        #expect(UnifiedSearch.slots(rows: [UnifiedSearch.Row<String>](), loading: []).isEmpty)
    }
}
