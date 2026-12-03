import Foundation
import Testing
@testable import Tachiyomi

@MainActor
struct RecommendationsTests {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    private func media(_ json: String) throws -> AniListRecommendationsResponse.Media? {
        try JSONDecoder().decode(AniListRecommendationsResponse.self, from: Data(json.utf8)).media
    }

    private func node(
        _ id: Int64,
        _ title: String?,
        rating: Int?,
        cover: String? = nil,
        english: String? = nil
    ) -> String {
        let titleJSON = title.map { "\"\($0)\"" } ?? "null"
        let englishJSON = english.map { "\"\($0)\"" } ?? "null"
        let ratingJSON = rating.map(String.init) ?? "null"
        let coverJSON = cover.map { "{\"large\": \"\($0)\"}" } ?? "null"
        return """
        {"rating": \(ratingJSON), "mediaRecommendation": {"id": \(id), \
        "title": {"userPreferred": \(titleJSON), "romaji": null, "english": \(englishJSON)}, "coverImage": \(coverJSON)}}
        """
    }

    private func response(id: Int64 = 1, nodes: [String]) -> String {
        "{\"Media\": {\"id\": \(id), \"recommendations\": {\"nodes\": [\(nodes.joined(separator: ","))]}}}"
    }

    @Test func mapsBestRatedFirstKeepingOrderAmongEquals() throws {
        let json = response(nodes: [
            node(10, "Low", rating: 2),
            node(11, "High", rating: 40, cover: "https://example.com/c.jpg"),
            node(12, "Tie A", rating: 5),
            node(13, "Tie B", rating: 5),
        ])
        let items = try RecommendationMapping.recommendations(from: media(json))
        #expect(items.map(\.title) == ["High", "Tie A", "Tie B", "Low"])
        #expect(items.first?.cover == "https://example.com/c.jpg")
        #expect(items.first?.id == 11)
    }

    @Test func dropsTheSeriesRepeatsUntitledAndDownvoted() throws {
        let json = response(id: 1, nodes: [
            node(1, "Itself", rating: 9),
            node(20, "Kept", rating: 3),
            node(20, "Kept again", rating: 1),
            node(21, nil, rating: 4),
            node(22, "  ", rating: 4),
            node(23, "Disliked", rating: -3),
            node(24, "Unrated", rating: nil),
            "{\"rating\": 7, \"mediaRecommendation\": null}",
        ])
        let items = try RecommendationMapping.recommendations(from: media(json))
        #expect(items.map(\.id) == [20, 24])
    }

    @Test func capsTheRowAndHandlesNoMatch() throws {
        let nodes = (100 ..< 140).map { node(Int64($0), "Series \($0)", rating: 1) }
        let items = try RecommendationMapping.recommendations(from: media(response(nodes: nodes)))
        #expect(items.count == RecommendationMapping.limit)
        #expect(try RecommendationMapping.recommendations(from: media("{\"Media\": null}")).isEmpty)
        #expect(try RecommendationMapping.recommendations(from: media("{\"Media\": {\"id\": 5}}")).isEmpty)
    }

    @Test func keepsTheEnglishTitleOnlyWhenItDiffers() throws {
        let json = response(nodes: [
            node(30, "Shingeki no Kyojin", rating: 3, english: "Attack on Titan"),
            node(31, "Monster", rating: 2, english: " monster "),
            node(32, "Berserk", rating: 1),
        ])
        let items = try RecommendationMapping.recommendations(from: media(json))
        #expect(items.map(\.englishTitle) == ["Attack on Titan", nil, nil])
    }

    @Test func englishSubtitleRules() {
        #expect(RecommendationMapping
            .englishSubtitle(main: "Kimetsu no Yaiba", english: "Demon Slayer") == "Demon Slayer")
        #expect(RecommendationMapping.englishSubtitle(main: "One Piece", english: "ONE PIECE") == nil)
        #expect(RecommendationMapping.englishSubtitle(main: "Vagabond", english: nil) == nil)
        #expect(RecommendationMapping.englishSubtitle(main: "Vagabond", english: "   ") == nil)
    }

    @Test func cacheServesForAWeek() {
        let cache = RecommendationCache(defaults: nil)
        let items = [Recommendation(id: 7, title: "Seven", cover: nil)]
        #expect(cache.cached(mangaID: 1, now: now) == nil)
        cache.store(items, mangaID: 1, now: now)
        #expect(cache.cached(mangaID: 1, now: now.addingTimeInterval(6 * 24 * 3600)) == items)
        #expect(cache.cached(mangaID: 1, now: now.addingTimeInterval(7 * 24 * 3600 + 1)) == nil)
        #expect(cache.cached(mangaID: 2, now: now) == nil)
    }

    @Test func cacheKeepsAnEmptyAnswer() {
        let cache = RecommendationCache(defaults: nil)
        cache.store([], mangaID: 3, now: now)
        #expect(cache.cached(mangaID: 3, now: now.addingTimeInterval(3600)) == [])
    }

    @Test func cachePersistsAndDropsExpired() throws {
        let suite = "recommendations-tests-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let old = RecommendationCache(defaults: defaults)
        old.store([Recommendation(id: 1, title: "Old", cover: nil)], mangaID: 1, now: now)
        let later = now.addingTimeInterval(8 * 24 * 3600)
        old.store([Recommendation(id: 2, title: "New", cover: "c")], mangaID: 2, now: later)

        let reloaded = RecommendationCache(defaults: defaults)
        #expect(reloaded.cached(mangaID: 2, now: later)?.map(\.title) == ["New"])
        #expect(reloaded.cached(mangaID: 1, now: now) == nil)
    }

    @Test func freshnessRejectsFutureDates() {
        #expect(RecommendationCache.isFresh(now, now: now))
        #expect(!RecommendationCache.isFresh(now.addingTimeInterval(60), now: now))
    }
}
