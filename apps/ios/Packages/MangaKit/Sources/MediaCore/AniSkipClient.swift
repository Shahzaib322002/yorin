import Foundation

/// Opening/ending/recap times from AniSkip, cached in memory for seven days per (MAL id, episode).
/// Any failure (network, 404, bad JSON) gives an empty list.
public actor AniSkipClient {
    public static let cacheTtlMs: Int64 = 7 * 24 * 60 * 60 * 1000

    private let http: any MediaHTTP
    private let now: @Sendable () -> Int64
    private var cache: [String: (savedAtMs: Int64, segments: [SkipSegment])] = [:]

    public init(
        http: any MediaHTTP,
        now: @escaping @Sendable () -> Int64 = { Int64(Date().timeIntervalSince1970 * 1000) }
    ) {
        self.http = http
        self.now = now
    }

    /// `episode` is relative to the MAL entry (see `EpisodeMapper.trackerEpisode`).
    public nonisolated static func url(malId: Int, episode: Int, durationMs: Int64) -> String {
        "https://api.aniskip.com/v2/skip-times/\(malId)/\(episode)"
            + "?types=op&types=ed&types=mixed-op&types=mixed-ed&types=recap"
            + "&episodeLength=\(max(0, durationMs) / 1000)"
    }

    public nonisolated static func cacheKey(malId: Int, episode: Int) -> String {
        "aniskip:\(malId):\(episode)"
    }

    /// Segments from an AniSkip body: nothing unless `found` is true; unknown types and broken intervals dropped;
    /// seconds rounded to milliseconds; then `SkipLogic.sanitize`.
    public nonisolated static func parse(_ data: Data, durationMs: Int64) -> [SkipSegment] {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              root["found"] as? Bool == true,
              let results = root["results"] as? [[String: Any]]
        else { return [] }
        let segments = results.compactMap { result -> SkipSegment? in
            guard let type = (result["skipType"] as? String).flatMap(SkipLogic.classify),
                  let interval = result["interval"] as? [String: Any],
                  let start = (interval["startTime"] as? NSNumber)?.doubleValue,
                  let end = (interval["endTime"] as? NSNumber)?.doubleValue
            else { return nil }
            return SkipSegment(
                type: type,
                startMs: Int64((start * 1000).rounded()),
                endMs: Int64((end * 1000).rounded())
            )
        }
        return SkipLogic.sanitize(segments, durationMs: durationMs)
    }

    public func skipTimes(malId: Int, episode: Int, durationMs: Int64) async -> [SkipSegment] {
        let key = Self.cacheKey(malId: malId, episode: episode)
        if let hit = cache[key], now() - hit.savedAtMs < Self.cacheTtlMs {
            return hit.segments
        }
        let url = Self.url(malId: malId, episode: episode, durationMs: durationMs)
        guard let response = try? await http.get(url, headers: ["Accept": "application/json"]) else { return [] }
        // AniSkip answers 404 with `found: false` for episodes it does not know; that is a real (empty) answer.
        guard response.status == 200 || response.status == 404 else { return [] }
        let segments = Self.parse(response.body, durationMs: durationMs)
        cache[key] = (now(), segments)
        return segments
    }
}
