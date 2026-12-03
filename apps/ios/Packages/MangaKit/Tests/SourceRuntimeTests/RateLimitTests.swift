import Foundation
import Testing
@testable import SourceRuntime

/// Deterministic tests of the scheduling rule: time is passed in, nothing sleeps.
struct RateLimitWindowTests {
    let t0 = ContinuousClock.now

    func ms(_ value: Int) -> ContinuousClock.Instant {
        t0 + .milliseconds(value)
    }

    @Test func allowsAFullWindowAtOnce() {
        var window = RateLimitWindow(permits: 3, period: .seconds(1), interval: .zero)
        #expect((0 ..< 3).map { _ in window.reserve(now: ms(0)) } == [ms(0), ms(0), ms(0)])
    }

    @Test func theNextRequestWaitsForTheOldestToLeaveTheWindow() {
        var window = RateLimitWindow(permits: 2, period: .seconds(1), interval: .zero)
        _ = window.reserve(now: ms(0))
        _ = window.reserve(now: ms(100))
        #expect(window.reserve(now: ms(200)) == ms(1000))
        // The window now holds 100 and 1000, so the next slot is 100 + 1000.
        #expect(window.reserve(now: ms(200)) == ms(1100))
    }

    @Test func requestsAfterAQuietSpellGoAtOnce() {
        var window = RateLimitWindow(permits: 1, period: .seconds(1), interval: .zero)
        _ = window.reserve(now: ms(0))
        #expect(window.reserve(now: ms(5000)) == ms(5000))
    }

    @Test func intervalSpacesRequestsInsideTheWindow() {
        // Upstream's example: 10 per second, but at least 100 ms apart.
        var window = RateLimitWindow(permits: 10, period: .seconds(1), interval: .milliseconds(100))
        let slots = (0 ..< 4).map { _ in window.reserve(now: ms(0)) }
        #expect(slots == [ms(0), ms(100), ms(200), ms(300)])
    }

    @Test func theStricterOfWindowAndIntervalWins() {
        var window = RateLimitWindow(permits: 2, period: .seconds(1), interval: .milliseconds(300))
        let slots = (0 ..< 3).map { _ in window.reserve(now: ms(0)) }
        // 0; then 300 (interval); then the window blocks until 0 + 1000, later than 300 + 300.
        #expect(slots == [ms(0), ms(300), ms(1000)])
    }
}

struct RateLimitRuleTests {
    @Test func hostRuleMatchesTheHostAndSubdomainsOnly() throws {
        let rule = RateLimitRule.host("mangadex.org", permits: 5)
        #expect(try rule.matches(#require(URL(string: "https://mangadex.org/title"))))
        #expect(try rule.matches(#require(URL(string: "https://api.mangadex.org/manga"))))
        #expect(try !rule.matches(#require(URL(string: "https://notmangadex.org/"))))
        #expect(try !rule.matches(#require(URL(string: "https://uploads.example/"))))
    }

    @Test func theFirstMatchingRuleIsApplied() async throws {
        // A strict rule for the API host comes first; the catch-all after it must not apply there.
        let limiter = RateLimiter(rules: [
            .host("api.test", permits: 1, period: .seconds(60)),
            RateLimitRule(permits: 100),
        ])
        try await limiter.acquire(for: #require(URL(string: "https://api.test/1")))
        let start = ContinuousClock.now
        for _ in 0 ..< 20 {
            try await limiter.acquire(for: #require(URL(string: "https://img.test/x")))
        }
        #expect(ContinuousClock.now - start < .seconds(5))
    }

    @Test func waitingIsCancellable() async throws {
        let limiter = RateLimiter(rules: [RateLimitRule(permits: 1, period: .seconds(60))])
        let url = try #require(URL(string: "https://slow.test/"))
        try await limiter.acquire(for: url)

        let waiter = Task { try await limiter.acquire(for: url) }
        waiter.cancel()
        await #expect(throws: CancellationError.self) { try await waiter.value }
    }
}
