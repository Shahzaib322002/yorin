import Foundation
import MangaCore
import MangaData

/// What AniList says about a title for Discord presence: its cover and whether it is 18+.
struct AniListCover: Equatable, Sendable {
    var id: Int64
    var url: String
    var adult: Bool
}

/// AniList's cover for a title whose own cover is not an AniList or TMDB URL (`docs/discord-presence.md`, "Large
/// image"): the AniList id the title already has (tracker link), else a search by title with a strong match only (the
/// normalised title equals the romaji, English, native or a synonym). Answers are cached for the run, by id and by
/// normalised title; a network error is not cached, so the next open of the title tries again.
actor AniListCoverResolver {
    static let shared = AniListCoverResolver()

    /// What a lookup answered: `cover` nil means AniList has no strong match (remembered).
    struct Answer: Sendable { var keys: [String]; var cover: AniListCover? }

    private var cache: [String: AniListCover?] = [:]
    private let session: URLSession
    private let endpoint = URL(string: "https://graphql.anilist.co")!

    init(session: URLSession = .shared) {
        self.session = session
    }

    static func keys(kind: DiscordPresence.Kind, title: String, anilistID: Int64?) -> (id: String?, title: String) {
        let tag = switch kind {
        case .manga: "manga"
        case .novel: "novel"
        case .episode, .movie: "anime"
        }
        let id = anilistID.flatMap { $0 > 0 ? $0 : nil }
            .map { "id:\(kind == .manga || kind == .novel ? "manga" : "anime"):\($0)" }
        return (id, "title:\(tag):\(TitleAliasRules.normalise(title))")
    }

    /// The cached answer for an event, if any.
    func cached(kind: DiscordPresence.Kind, title: String, anilistID: Int64?) -> AniListCover?? {
        let keys = Self.keys(kind: kind, title: title, anilistID: anilistID)
        if let id = keys.id, let hit = cache[id] {
            return hit
        }
        return cache[keys.title]
    }

    /// Looks the title up (or answers from the cache). nil: network error, try again later.
    func resolve(kind: DiscordPresence.Kind, title: String, anilistID: Int64?) async -> AniListCover?? {
        if let hit = cached(kind: kind, title: title, anilistID: anilistID) {
            return hit
        }
        let keys = Self.keys(kind: kind, title: title, anilistID: anilistID)
        if let key = keys.id, let id = anilistID {
            switch await byID(id) {
            case let .success(cover?):
                cache[key] = cover
                return .some(cover)
            case .success(nil): break
            case .failure: return nil
            }
        }
        switch await search(kind: kind, title: title) {
        case let .success(cover):
            cache[keys.title] = .some(cover)
            return .some(cover)
        case .failure:
            return nil
        }
    }

    // MARK: AniList

    private func byID(_ id: Int64) async -> Result<AniListCover?, Error> {
        let query = "query ($id: Int) { Media(id: $id) { id isAdult coverImage { large extraLarge } } }"
        do {
            let data = try await run(query, ["id": id])
            return .success(Self.cover(of: data["Media"] as? [String: Any]))
        } catch {
            return .failure(error)
        }
    }

    private func search(kind: DiscordPresence.Kind, title: String) async -> Result<AniListCover?, Error> {
        let key = TitleAliasRules.normalise(title)
        guard !key.isEmpty else { return .success(nil) }
        let format = switch kind {
        case .novel: "format: NOVEL"
        case .manga: "format_not_in: [NOVEL]"
        case .episode, .movie: ""
        }
        let type = kind == .manga || kind == .novel ? "MANGA" : "ANIME"
        let query = "query ($query: String, $type: MediaType) { Page (perPage: 10) { media(search: $query, type: $type, "
            + "\(format)) { id isAdult title { romaji english native } synonyms coverImage { large extraLarge } } } }"
        do {
            let data = try await run(query, ["query": title, "type": type])
            let list = (data["Page"] as? [String: Any])?["media"] as? [[String: Any]] ?? []
            for item in list {
                let names = ["romaji", "english", "native"]
                    .compactMap { (item["title"] as? [String: Any])?[$0] as? String }
                    + ((item["synonyms"] as? [String]) ?? [])
                if names.contains(where: { TitleAliasRules.normalise($0) == key }) {
                    return .success(Self.cover(of: item))
                }
            }
            return .success(nil)
        } catch {
            return .failure(error)
        }
    }

    private func run(_ query: String, _ variables: [String: Any]) async throws -> [String: Any] {
        var request = URLRequest(url: endpoint)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.timeoutInterval = 15
        request.httpBody = try JSONSerialization.data(withJSONObject: ["query": query, "variables": variables])
        let (data, response) = try await session.data(for: request)
        guard (response as? HTTPURLResponse)?.statusCode == 200,
              let json = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let result = json["data"] as? [String: Any] else { throw URLError(.badServerResponse) }
        return result
    }

    static func cover(of media: [String: Any]?) -> AniListCover? {
        guard let media, let id = (media["id"] as? NSNumber)?.int64Value else { return nil }
        let image = media["coverImage"] as? [String: Any]
        guard let url = (image?["extraLarge"] as? String) ?? (image?["large"] as? String) else { return nil }
        return AniListCover(id: id, url: url, adult: media["isAdult"] as? Bool ?? false)
    }
}
