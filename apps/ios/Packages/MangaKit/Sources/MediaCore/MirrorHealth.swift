import Foundation

/// Which stream hosts are failing right now. A host with `threshold` failures within `window` is a **dead mirror**
/// until one of its streams plays or the failures age out. Playback and downloads share one (`shared`), kept in
/// memory for the app's lifetime, the same rule as Android's.
public struct MirrorHealth: Sendable, Equatable {
    public static let window: TimeInterval = 10 * 60
    public static let threshold = 2

    private var failures: [String: [Date]] = [:]

    public init() {}

    /// The host a stream URL is served from (lowercased), nil for URLs without one (`file:`).
    public static func host(of url: String) -> String? {
        guard let host = URL(string: url)?.host?.lowercased(), !host.isEmpty else { return nil }
        return host
    }

    public mutating func recordFailure(url: String, at date: Date = Date()) {
        guard let host = Self.host(of: url) else { return }
        let recent = (failures[host] ?? []).filter { date.timeIntervalSince($0) < Self.window }
        failures[host] = recent + [date]
    }

    /// One of the host's streams played: it is healthy again.
    public mutating func recordSuccess(url: String) {
        guard let host = Self.host(of: url) else { return }
        failures[host] = nil
    }

    public func isDead(url: String, now: Date = Date()) -> Bool {
        guard let host = Self.host(of: url), let list = failures[host] else { return false }
        return list.count(where: { now.timeIntervalSince($0) < Self.window }) >= Self.threshold
    }
}

/// The app-wide mirror health, safe to use from any thread.
public final class SharedMirrorHealth: @unchecked Sendable {
    public static let shared = SharedMirrorHealth()

    private let lock = NSLock()
    private var health = MirrorHealth()

    public init() {}

    public func recordFailure(url: String, at date: Date = Date()) {
        lock.withLock { health.recordFailure(url: url, at: date) }
    }

    public func recordSuccess(url: String) {
        lock.withLock { health.recordSuccess(url: url) }
    }

    public func isDead(url: String, now: Date = Date()) -> Bool {
        lock.withLock { health.isDead(url: url, now: now) }
    }

    public func reset() {
        lock.withLock { health = MirrorHealth() }
    }
}

/// The order the player tries streams in: the ranker's order (the remembered stream label first, then kind,
/// language, quality, container) with streams on dead mirrors moved to the end, still tried, just last. Unsupported
/// streams stay where the ranker put them (after every supported one).
public enum FailoverOrder {
    public static func order(_ ranked: [RankedStream], isDead: (MediaStream) -> Bool) -> [RankedStream] {
        let supported = ranked.filter(\.supported)
        let unsupported = ranked.filter { !$0.supported }
        let alive = supported.filter { !isDead($0.stream) }
        let dead = supported.filter { isDead($0.stream) }
        return alive + dead + unsupported
    }

    /// New streams from a fallback lookup, after the ones already listed (by URL), ranked among themselves.
    public static func appending(
        _ extra: [MediaStream],
        to current: [RankedStream],
        preferences: StreamPreferences,
        isDead: (MediaStream) -> Bool
    ) -> [RankedStream] {
        let known = Set(current.map(\.stream.url))
        var seen = known
        let fresh = extra.filter { seen.insert($0.url).inserted }
        return current + order(StreamRanker.rank(fresh, preferences: preferences), isDead: isDead)
    }
}

/// Which streams can be downloaded, best first: the same order Play uses for the title, with the download quality
/// instead of the playback quality and dead mirrors last. Only HLS and single files over `http(s)` (or `file:`)
/// the player can open; MKV needs an engine iOS doesn't have, and torrents never reach this list.
public enum DownloadStreamChoice {
    public static func isDownloadable(_ stream: MediaStream) -> Bool {
        let scheme = URL(string: stream.url)?.scheme?.lowercased() ?? ""
        guard ["http", "https", "file"].contains(scheme) else { return false }
        return stream.container != .mkv
    }

    public static func candidates(
        _ streams: [MediaStream],
        preferences: StreamPreferences,
        isDead: (MediaStream) -> Bool
    ) -> [MediaStream] {
        let ranked = StreamRanker.rank(streams.filter(isDownloadable), preferences: preferences)
        return FailoverOrder.order(ranked, isDead: isDead).filter(\.supported).map(\.stream)
    }
}
