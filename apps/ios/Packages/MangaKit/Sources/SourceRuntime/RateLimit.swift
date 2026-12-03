import Foundation

/// One rate-limit rule. Mirrors `OkHttpClient.Builder.rateLimit` from keiyoushi `core`.
///
/// A client checks its rules in order and applies the first one whose `matches` accepts the
/// request URL; the others are skipped. Put specific rules (an API host) before broad ones.
public struct RateLimitRule: Sendable {
    /// Requests allowed per `period`.
    public let permits: Int
    /// Length of the sliding window.
    public let period: Duration
    /// Minimum gap between two consecutive requests, to smooth bursts.
    public let interval: Duration
    public let matches: @Sendable (URL) -> Bool

    public init(
        permits: Int,
        period: Duration = .seconds(1),
        interval: Duration = .zero,
        matches: @escaping @Sendable (URL) -> Bool = { _ in true }
    ) {
        precondition(permits > 0, "A rate limit needs at least one permit")
        precondition(period > .zero && interval >= .zero, "Durations must not be negative")
        self.permits = permits
        self.period = period
        self.interval = interval
        self.matches = matches
    }

    /// A rule for requests to `host` or any of its subdomains.
    public static func host(
        _ host: String,
        permits: Int,
        period: Duration = .seconds(1),
        interval: Duration = .zero
    ) -> RateLimitRule {
        RateLimitRule(permits: permits, period: period, interval: interval) { url in
            url.host.map { $0 == host || $0.hasSuffix(".\(host)") } ?? false
        }
    }
}

/// The scheduling state of one rule: when its recent requests were, or will be, sent.
///
/// Upstream blocks a thread until a slot is free. Here each request instead *reserves* the
/// earliest slot that keeps both limits, then sleeps until it. Reservations are handed out in
/// call order, so waiting requests are served first come, first served, as with upstream's
/// fair lock.
struct RateLimitWindow {
    let permits: Int
    let period: Duration
    let interval: Duration
    /// Dispatch times, ascending, at most `permits` of them. Some may be in the future.
    private var dispatches: [ContinuousClock.Instant] = []

    init(permits: Int, period: Duration, interval: Duration) {
        self.permits = permits
        self.period = period
        self.interval = interval
    }

    /// Reserves a dispatch time no earlier than `now` and returns it.
    mutating func reserve(now: ContinuousClock.Instant) -> ContinuousClock.Instant {
        var slot = now
        // The window is full when the permits-th most recent request is less than a period ago.
        if dispatches.count >= permits {
            slot = max(slot, dispatches[dispatches.count - permits] + period)
        }
        if let last = dispatches.last {
            slot = max(slot, last + interval)
        }
        dispatches.append(slot)
        if dispatches.count > permits {
            dispatches.removeFirst(dispatches.count - permits)
        }
        return slot
    }
}

/// Applies a client's rate-limit rules. One instance per `HTTPClient`, like upstream's
/// one interceptor per `OkHttpClient`.
public actor RateLimiter {
    private let rules: [RateLimitRule]
    private var windows: [RateLimitWindow]

    public init(rules: [RateLimitRule]) {
        self.rules = rules
        windows = rules.map { RateLimitWindow(permits: $0.permits, period: $0.period, interval: $0.interval) }
    }

    /// Waits until `url` may be requested. Returns at once when no rule matches.
    /// Throws `CancellationError` if the task is cancelled while waiting.
    public func acquire(for url: URL) async throws {
        try Task.checkCancellation()
        guard let index = rules.firstIndex(where: { $0.matches(url) }) else { return }
        let slot = windows[index].reserve(now: .now)
        if slot > .now {
            // The actor is reentrant at this `await`, so other requests can reserve their
            // (later) slots while this one sleeps.
            try await Task.sleep(until: slot, clock: .continuous)
        }
    }
}
