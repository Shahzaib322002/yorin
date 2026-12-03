import Foundation
import Testing
@testable import Tachiyomi

/// The "More like this" row's loading states, with the AniList request faked.
@MainActor
struct MoreLikeThisStateTests {
    private struct Offline: Error {}

    private func media(_ ids: [Int64]) throws -> AniListRecommendationsResponse.Media? {
        let nodes = ids.map {
            "{\"rating\": 1, \"mediaRecommendation\": {\"id\": \($0), "
                + "\"title\": {\"userPreferred\": \"Series \($0)\"}, \"coverImage\": null}}"
        }
        let json = "{\"Media\": {\"id\": 1, \"recommendations\": {\"nodes\": [\(nodes.joined(separator: ","))]}}}"
        return try JSONDecoder().decode(AniListRecommendationsResponse.self, from: Data(json.utf8)).media
    }

    @Test func startsIdleAndLoadsOncePerSeries() async throws {
        let model = RecommendationsModel()
        let cache = RecommendationCache(defaults: nil)
        let answer = try media([5, 6])
        var calls = 0
        #expect(model.phase == .idle)
        await model.load(mangaID: 9, cache: cache) {
            calls += 1
            return answer
        }
        #expect(model.items.map(\.id) == [5, 6])
        await model.load(mangaID: 9, cache: cache) {
            calls += 1
            return answer
        }
        #expect(calls == 1)
    }

    @Test func noMatchOrNoRecommendationsIsEmpty() async throws {
        let cache = RecommendationCache(defaults: nil)
        let none = RecommendationsModel()
        await none.load(mangaID: 1, cache: cache) { nil }
        #expect(none.phase == .empty)

        let zero = RecommendationsModel()
        let answer = try media([])
        await zero.load(mangaID: 2, cache: cache) { answer }
        #expect(zero.phase == .empty)

        let missing = RecommendationsModel()
        await missing.load(mangaID: 3, cache: cache) { throw TrackerError.api("Not Found.") }
        #expect(missing.phase == .empty)
        #expect(cache.cached(mangaID: 3) == [])
    }

    @Test func failureOffersARetryThatLoadsAgain() async throws {
        let model = RecommendationsModel()
        let cache = RecommendationCache(defaults: nil)
        await model.load(mangaID: 4, cache: cache) { throw Offline() }
        #expect(model.phase == .failed)
        #expect(cache.cached(mangaID: 4) == nil)

        let answer = try media([8])
        await model.load(mangaID: 4, cache: cache) { answer }
        #expect(model.items.map(\.id) == [8])
    }

    @Test func cachedAnswerSkipsAniList() async {
        let model = RecommendationsModel()
        let cache = RecommendationCache(defaults: nil)
        cache.store([], mangaID: 7)
        var called = false
        await model.load(mangaID: 7, cache: cache) {
            called = true
            return nil
        }
        #expect(!called)
        #expect(model.phase == .empty)
    }

    @Test func collapsedPagesWaitOnNothing() {
        #expect(MoreLikeThisSection.loadKey(expanded: false, mangaID: 3) == nil)
        #expect(MoreLikeThisSection.loadKey(expanded: true, mangaID: 3) == 3)
    }
}
