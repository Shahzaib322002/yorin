import Foundation
import MangaData
import Observation

/// One AniList recommendation in a series' "More like this" row.
struct Recommendation: Codable, Hashable, Identifiable, Sendable {
    /// The AniList media ID.
    let id: Int64
    let title: String
    let cover: String?
    /// AniList's English title, kept only when it differs from `title`; shown instead of it when
    /// "English titles in More like this" is on.
    let englishTitle: String?

    init(id: Int64, title: String, cover: String?, englishTitle: String? = nil) {
        self.id = id
        self.title = title
        self.cover = cover
        self.englishTitle = englishTitle
    }
}

/// AniList's answer to the recommendations query.
struct AniListRecommendationsResponse: Decodable {
    struct Media: Decodable {
        let id: Int64
        let recommendations: Connection?
    }

    struct Connection: Decodable {
        let nodes: [Node]
    }

    struct Node: Decodable {
        let rating: Int?
        let mediaRecommendation: Entry?
    }

    struct Title: Decodable {
        let userPreferred: String?
        let romaji: String?
        let english: String?
    }

    struct Cover: Decodable {
        let large: String?
    }

    struct Entry: Decodable {
        let id: Int64
        let title: Title
        let coverImage: Cover?
    }

    let media: Media?

    enum CodingKeys: String, CodingKey {
        case media = "Media"
    }
}

enum RecommendationMapping {
    /// How many the row shows.
    static let limit = 15

    /// Best rated first (AniList's order among equals), without the series itself, repeats,
    /// untitled entries or ones users voted down.
    static func recommendations(from media: AniListRecommendationsResponse.Media?) -> [Recommendation] {
        guard let media else { return [] }
        let nodes = (media.recommendations?.nodes ?? []).enumerated().sorted { lhs, rhs in
            let left = lhs.element.rating ?? 0
            let right = rhs.element.rating ?? 0
            return left == right ? lhs.offset < rhs.offset : left > right
        }
        var seen: Set<Int64> = [media.id]
        var result: [Recommendation] = []
        for node in nodes.map(\.element) where (node.rating ?? 0) >= 0 {
            guard let entry = node.mediaRecommendation, !seen.contains(entry.id) else { continue }
            let title = (entry.title.userPreferred ?? entry.title.romaji ?? "")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            guard !title.isEmpty else { continue }
            seen.insert(entry.id)
            result.append(Recommendation(
                id: entry.id,
                title: title,
                cover: entry.coverImage?.large,
                englishTitle: englishSubtitle(main: title, english: entry.title.english)
            ))
            if result.count == limit {
                break
            }
        }
        return result
    }

    /// The English title to show under `main`: nil when AniList has none, or it's the same
    /// title apart from case and surrounding spaces.
    static func englishSubtitle(main: String, english: String?) -> String? {
        guard let english = english?.trimmingCharacters(in: .whitespacesAndNewlines), !english.isEmpty else {
            return nil
        }
        let same = english.compare(
            main.trimmingCharacters(in: .whitespacesAndNewlines),
            options: .caseInsensitive
        ) == .orderedSame
        return same ? nil : english
    }
}

extension AniListAPI {
    /// The series' AniList entry with its recommendations: by its tracked media ID, otherwise
    /// AniList's best match for the title. Public, so it works without a login.
    func recommendations(mediaID: Int64?, title: String) async throws -> AniListRecommendationsResponse.Media? {
        var variables: [String: Any] = [:]
        if let mediaID {
            variables["id"] = mediaID
        } else {
            variables["search"] = title
        }
        return try await run(Self.recommendationsQuery, variables: variables, as: AniListRecommendationsResponse.self)
            .media
    }

    static let recommendationsQuery = """
    query ($id: Int, $search: String) {
      Media(id: $id, search: $search, type: MANGA, format_not_in: [NOVEL]) {
        id recommendations(sort: [RATING_DESC], perPage: 25) {
          nodes { rating mediaRecommendation { id title { userPreferred romaji english } coverImage { large } } }
        }
      }
    }
    """
}

/// Recommendations per series, kept for a week so details pages do not ask AniList each time.
/// Saved in the user defaults; nil defaults keep them in memory (tests).
@MainActor
final class RecommendationCache {
    static let shared = RecommendationCache(defaults: .standard)
    nonisolated static let lifetime: TimeInterval = 7 * 24 * 3600
    /// Bumped when `Recommendation` gains a field, so older saves (without English titles) are refetched.
    private static let key = "anilist_recommendations_v2"

    struct Entry: Codable, Equatable {
        var date: Date
        var items: [Recommendation]
    }

    private let defaults: UserDefaults?
    private var entries: [String: Entry]

    init(defaults: UserDefaults?) {
        self.defaults = defaults
        defaults?.removeObject(forKey: "anilist_recommendations")
        entries = defaults?.data(forKey: Self.key)
            .flatMap { try? JSONDecoder().decode([String: Entry].self, from: $0) } ?? [:]
    }

    /// The saved recommendations, while less than a week old.
    func cached(mangaID: Int64, now: Date = Date()) -> [Recommendation]? {
        guard let entry = entries[String(mangaID)], Self.isFresh(entry.date, now: now) else { return nil }
        return entry.items
    }

    /// Saves a series' recommendations and drops expired ones.
    func store(_ items: [Recommendation], mangaID: Int64, now: Date = Date()) {
        entries = entries.filter { Self.isFresh($0.value.date, now: now) }
        entries[String(mangaID)] = Entry(date: now, items: items)
        if let data = try? JSONEncoder().encode(entries) {
            defaults?.set(data, forKey: Self.key)
        }
    }

    nonisolated static func isFresh(_ date: Date, now: Date) -> Bool {
        let age = now.timeIntervalSince(date)
        return age >= 0 && age < lifetime
    }
}

/// Where a series' "More like this" row is: not asked for yet (collapsed), loading, the
/// covers, nothing on AniList, or a failed request the row offers to retry.
enum RecommendationsPhase: Equatable {
    case idle
    case loading
    case loaded([Recommendation])
    case empty
    case failed
}

/// Loads a series' "More like this" row: from the cache, or AniList by the series' AniList
/// entry (the tracked one if there is one, otherwise a title search). Only called once the
/// row is expanded, so collapsed pages make no AniList call.
@MainActor
@Observable
final class RecommendationsModel {
    private(set) var phase: RecommendationsPhase = .idle
    @ObservationIgnored private var loadedFor: Int64?

    var items: [Recommendation] {
        if case let .loaded(items) = phase {
            items
        } else {
            []
        }
    }

    func load(
        manga: MangaRecord?,
        database: AppDatabase,
        cache: RecommendationCache = .shared,
        api: AniListAPI = AniListAPI(token: "")
    ) async {
        guard let manga, let id = manga.id else { return }
        await load(mangaID: id, cache: cache) {
            let tracked = await (try? database.tracks(mangaID: id))?
                .first { $0.syncID == TrackerID.aniList.rawValue && $0.mediaID > 0 }?
                .mediaID
            return try await api.recommendations(mediaID: tracked, title: manga.title)
        }
    }

    /// The state handling behind `load`, with the AniList request passed in. Loads once per
    /// series; after a failure or a cancelled load (collapsed mid-way) the next call tries again.
    func load(
        mangaID id: Int64,
        cache: RecommendationCache,
        fetch: @MainActor () async throws -> AniListRecommendationsResponse.Media?
    ) async {
        guard loadedFor != id else { return }
        loadedFor = id
        if let cached = cache.cached(mangaID: id) {
            phase = cached.isEmpty ? .empty : .loaded(cached)
            return
        }
        phase = .loading
        do {
            let items = try await RecommendationMapping.recommendations(from: fetch())
            phase = items.isEmpty ? .empty : .loaded(items)
            cache.store(items, mangaID: id)
        } catch let TrackerError.api(message) where message.lowercased().contains("not found") {
            // AniList has no such series: remember that for a week.
            phase = .empty
            cache.store([], mangaID: id)
        } catch {
            // Offline or rate limited: offer a retry. A load cancelled by collapsing the row
            // goes back to idle, to start again on the next expand.
            phase = Task.isCancelled ? .idle : .failed
            loadedFor = nil
        }
    }
}
