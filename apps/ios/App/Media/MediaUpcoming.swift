import Foundation
import MangaData
import Observation

/// The next episode of a library title, from AniList's airing schedule.
struct MediaAiring: Identifiable, Hashable, Sendable {
    var mediaID: Int64
    var title: String
    var coverURL: String?
    var sourceID: Int64
    var url: String
    var kind: MediaKind
    var episode: Int
    var airingAt: Date

    var id: Int64 {
        mediaID
    }

    var target: MediaTarget {
        MediaTarget(sourceID: sourceID, url: url, title: title, coverURL: coverURL, kind: kind)
    }
}

/// "E12 in 2d 4h", "E3 in 5h 12m", "E3 in 12m", "E3 airing now".
enum MediaCountdown {
    static func text(episode: Int, airingAt: Date, now: Date = Date()) -> String {
        "E\(episode) " + left(Int(airingAt.timeIntervalSince(now)))
    }

    /// "in 2d 4h", "in 5h 12m", "in 12m" (at least a minute), "airing now" once it is due.
    static func left(_ seconds: Int) -> String {
        guard seconds > 0 else { return "airing now" }
        let days = seconds / 86400
        let hours = (seconds % 86400) / 3600
        let minutes = (seconds % 3600) / 60
        if days > 0 {
            return hours > 0 ? "in \(days)d \(hours)h" : "in \(days)d"
        }
        if hours > 0 {
            return minutes > 0 ? "in \(hours)h \(minutes)m" : "in \(hours)h"
        }
        return "in \(max(1, minutes))m"
    }
}

/// AniList's next airing episode per media id, through its public GraphQL API (no login).
enum AniListAiringClient {
    struct Next: Hashable, Sendable {
        var episode: Int
        var airingAt: Date
    }

    static let endpoint = URL(string: "https://graphql.anilist.co")!
    static let query = """
    query ($ids: [Int]) { Page(perPage: 50) { media(id_in: $ids, type: ANIME) {
      id nextAiringEpisode { episode airingAt } } } }
    """

    static func fetch(ids: [Int]) async throws -> [Int: Next] {
        guard !ids.isEmpty else { return [:] }
        var result: [Int: Next] = [:]
        for start in stride(from: 0, to: ids.count, by: 50) {
            let chunk = Array(ids[start ..< min(start + 50, ids.count)])
            var request = URLRequest(url: endpoint, timeoutInterval: 15)
            request.httpMethod = "POST"
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.setValue("application/json", forHTTPHeaderField: "Accept")
            request.httpBody = try JSONSerialization.data(withJSONObject: [
                "query": query, "variables": ["ids": chunk],
            ])
            let (data, response) = try await URLSession.shared.data(for: request)
            if let http = response as? HTTPURLResponse, http.statusCode != 200 {
                throw URLError(.badServerResponse)
            }
            result.merge(parse(data)) { first, _ in first }
        }
        return result
    }

    /// Media without a next episode (finished, or not scheduled) are left out.
    static func parse(_ data: Data) -> [Int: Next] {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let page = (root["data"] as? [String: Any])?["Page"] as? [String: Any],
              let media = page["media"] as? [[String: Any]]
        else { return [:] }
        var result: [Int: Next] = [:]
        for entry in media {
            guard let id = entry["id"] as? Int,
                  let next = entry["nextAiringEpisode"] as? [String: Any],
                  let episode = next["episode"] as? Int,
                  let airingAt = next["airingAt"] as? Double
            else { continue }
            result[id] = Next(episode: episode, airingAt: Date(timeIntervalSince1970: airingAt))
        }
        return result
    }
}

/// What's airing next for the library's titles with an AniList id, cached for an hour.
@MainActor
@Observable
final class MediaUpcomingStore {
    static let shared = MediaUpcomingStore()
    static let cacheLifetime: TimeInterval = 3600

    @ObservationIgnored private var cache: [Int: AniListAiringClient.Next] = [:]
    @ObservationIgnored private var cachedIDs: Set<Int> = []
    @ObservationIgnored private var cachedAt: Date?
    /// Debug builds' seed puts fixed airing times here instead of asking AniList.
    @ObservationIgnored var debugSchedule: [Int: AniListAiringClient.Next]?

    /// Soonest first; titles that have aired past their next episode drop out.
    func upcoming(database: AppDatabase, kinds: Set<MediaKind>, now: Date = Date()) async -> [MediaAiring] {
        let library = await (try? database.mediaLibrary(kinds: kinds)) ?? []
        var byAniList: [Int: MediaRecord] = [:]
        for entry in library {
            let ids = await (try? database.externalIDs(mediaID: entry.id)) ?? [:]
            if let anilist = ids[MediaExternalProvider.anilist].flatMap(Int.init) {
                byAniList[anilist] = entry.media
            }
        }
        guard !byAniList.isEmpty else { return [] }
        let schedule = await schedule(ids: Set(byAniList.keys), now: now)
        return schedule.compactMap { anilist, next -> MediaAiring? in
            guard let media = byAniList[anilist], let id = media.id, next.airingAt > now.addingTimeInterval(-1800)
            else { return nil }
            return MediaAiring(
                mediaID: id,
                title: media.title,
                coverURL: media.thumbnailURL,
                sourceID: media.sourceID,
                url: media.url,
                kind: media.kind,
                episode: next.episode,
                airingAt: next.airingAt
            )
        }
        .sorted { $0.airingAt < $1.airingAt }
    }

    private func schedule(ids: Set<Int>, now: Date) async -> [Int: AniListAiringClient.Next] {
        if let debugSchedule {
            return debugSchedule.filter { ids.contains($0.key) }
        }
        if let cachedAt, now.timeIntervalSince(cachedAt) < Self.cacheLifetime, ids.isSubset(of: cachedIDs) {
            return cache
        }
        guard let fresh = try? await AniListAiringClient.fetch(ids: ids.sorted()) else { return cache }
        cache = fresh
        cachedIDs = ids
        cachedAt = now
        return fresh
    }
}
