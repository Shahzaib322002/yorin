import Foundation
import Testing
@testable import MediaCore

/// Up next and previous on a show with seasons: Lost on S1·E1 used to offer S2·E1, as the rule sorted by number alone.
struct NextEpisodeSeasonTests {
    /// S1 has 24 episodes, S2 26, S3 3, plus three specials; listed specials first (the player's watching order puts
    /// season 0 first), then the seasons interleaved by number, so list order can't hide a wrong sort.
    private static let show: [EpisodeCandidate] = {
        let seasons = [1: 24, 2: 26, 3: 3]
        let regular = (1 ... 26).flatMap { number in
            seasons.keys.sorted().compactMap { season -> EpisodeCandidate? in
                number <= seasons[season]! ? episode(season, number) : nil
            }
        }
        return (1 ... 3).map { episode(0, $0) } + regular
    }()

    private static func episode(_ season: Int, _ number: Int, filler: Bool = false) -> EpisodeCandidate {
        EpisodeCandidate(id: "s\(season)e\(number)", number: Double(number), filler: filler, season: season)
    }

    private func next(_ id: String, in list: [EpisodeCandidate] = show, skipFiller: Bool = false) -> String? {
        NextEpisodeRule.next(after: id, in: list, skipFiller: skipFiller)?.id
    }

    private func previous(_ id: String, in list: [EpisodeCandidate] = show) -> String? {
        NextEpisodeRule.previous(before: id, in: list)?.id
    }

    @Test func nextStaysInTheSeason() {
        #expect(next("s1e1") == "s1e2")
        #expect(next("s2e1") == "s2e2")
        #expect(next("s1e23") == "s1e24")
        #expect(next("s3e2") == "s3e3")
    }

    @Test func nextCrossesToTheNextSeasonsFirstEpisode() {
        #expect(next("s1e24") == "s2e1")
        #expect(next("s2e26") == "s3e1")
    }

    @Test func nothingAfterTheLastEpisodeOfTheLastSeason() {
        #expect(next("s3e3") == nil)
    }

    @Test func specialsOnlyFollowSpecials() {
        #expect(next("s0e1") == "s0e2")
        #expect(next("s0e3") == nil)
        #expect(previous("s0e2") == "s0e1")
        #expect(previous("s0e1") == nil)
        // A regular season never runs into the specials.
        #expect(!Self.show.filter { $0.season > 0 }.contains { next($0.id) == "s0e1" })
    }

    @Test func previousGoesBackAcrossSeasons() {
        #expect(previous("s1e2") == "s1e1")
        #expect(previous("s2e1") == "s1e24")
        #expect(previous("s1e1") == nil)
    }

    @Test func fillerAndUnplayableInsideASeason() {
        var list = [Self.episode(1, 1), Self.episode(1, 2, filler: true), Self.episode(1, 3), Self.episode(2, 1)]
        #expect(next("s1e1", in: list, skipFiller: true) == "s1e3")
        #expect(next("s1e1", in: list) == "s1e2")
        list[2].playable = false
        #expect(next("s1e2", in: list) == "s2e1")
    }

    @Test func withoutSeasonsItIsNumberOrder() {
        let absolute = [3, 1, 2].map { EpisodeCandidate(id: "e\($0)", number: Double($0)) }
        #expect(next("e1", in: absolute) == "e2")
        #expect(next("e3", in: absolute) == nil)
        #expect(previous("e2", in: absolute) == "e1")
        #expect(next("missing", in: absolute) == nil)
    }
}
