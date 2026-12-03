import Foundation

struct ShowPerson: Hashable, Sendable {
    let id: Int64
    let name: String
    let image: String?
}

/// A character with its Japanese voice actor; `role` is AniList's MAIN / SUPPORTING / BACKGROUND.
struct ShowCharacter: Hashable, Sendable, Identifiable {
    let person: ShowPerson
    let role: String?
    let voiceActor: ShowPerson?

    var id: Int64 {
        person.id
    }
}

/// A related AniList entry; `relation` is AniList's relation type (PREQUEL, SEQUEL, SIDE_STORY, ...).
struct ShowRelation: Hashable, Sendable, Identifiable {
    let anilistID: Int64
    let malID: Int64?
    let relation: String
    let type: String?
    let title: String
    let altTitle: String?
    let cover: String?
    let format: String?
    let status: String?
    let year: Int?
    let episodes: Int?

    var id: Int64 {
        anilistID
    }
}

struct ShowTag: Hashable, Sendable {
    let name: String
    let rank: Int
    let spoiler: Bool
}

struct ShowLink: Hashable, Sendable {
    let site: String
    let url: String
}

struct ShowDate: Hashable, Sendable {
    let year: Int
    let month: Int?
    let day: Int?

    /// "Sep 29, 2023", "Sep 2023" or "2023".
    var text: String {
        guard let month, (1 ... 12).contains(month) else { return String(year) }
        let name = DateFormatter().shortMonthSymbols[month - 1]
        return day.map { "\(name) \($0), \(year)" } ?? "\(name) \(year)"
    }
}

/// What the show page takes from AniList: header art, rating, details, cast and relations.
struct AniListShow: Hashable, Sendable {
    var id: Int64
    var malID: Int64?
    var siteURL: String?
    var title: String
    var englishTitle: String?
    var nativeTitle: String?
    var synonyms: [String] = []
    var cover: String?
    /// AniList's cover accent, `#rrggbb`.
    var color: String?
    var banner: String?
    var description: String?
    var format: String?
    var status: String?
    var season: String?
    var seasonYear: Int?
    var episodes: Int?
    var durationMinutes: Int?
    var source: String?
    var averageScore: Int?
    var meanScore: Int?
    var genres: [String] = []
    var tags: [ShowTag] = []
    var startDate: ShowDate?
    var endDate: ShowDate?
    var studios: [String] = []
    var links: [ShowLink] = []
    var characters: [ShowCharacter] = []
    var relations: [ShowRelation] = []

    /// The series rating out of 10: the weighted average, else the mean.
    var rating: Double? {
        guard let score = averageScore ?? meanScore, score > 0 else { return nil }
        return Double(score) / 10
    }

    var webURL: String {
        siteURL ?? "https://anilist.co/anime/\(id)"
    }
}

/// Show details from AniList's GraphQL API, looked up by AniList id, MAL id or, last, by title.
enum AniListShowClient {
    static let endpoint = URL(string: "https://graphql.anilist.co")!

    static let query = """
    query ($id: Int, $idMal: Int, $search: String) {
      Media(id: $id, idMal: $idMal, search: $search, type: ANIME) {
        id idMal siteUrl
        title { romaji english native }
        synonyms
        coverImage { large color }
        bannerImage
        description(asHtml: false)
        format status season seasonYear episodes duration source
        averageScore meanScore
        genres
        tags { name rank isMediaSpoiler isGeneralSpoiler }
        startDate { year month day }
        endDate { year month day }
        studios(isMain: true) { nodes { name } }
        externalLinks { site url }
        characters(sort: [ROLE, RELEVANCE, ID], perPage: 25) {
          edges {
            role
            node { id name { full } image { medium } }
            voiceActors(language: JAPANESE, sort: [RELEVANCE, ID]) { id name { full } image { medium } }
          }
        }
        relations {
          edges {
            relationType(version: 2)
            node { id idMal type format status seasonYear episodes title { romaji english } coverImage { medium } }
          }
        }
      }
    }
    """

    /// The order the Relations tab lists them in; anything else follows.
    static let relationOrder = [
        "PREQUEL", "SEQUEL", "PARENT", "SIDE_STORY", "SPIN_OFF", "ALTERNATIVE", "SUMMARY", "COMPILATION",
        "CONTAINS", "CHARACTER", "OTHER",
    ]

    /// Nil when nothing matched or the request failed.
    static func fetch(anilistID: Int64?, malID: Int64?, title: String?) async -> AniListShow? {
        let variables: [String: Any]
        if let anilistID {
            variables = ["id": anilistID]
        } else if let malID {
            variables = ["idMal": malID]
        } else if let title, !title.trimmingCharacters(in: .whitespaces).isEmpty {
            variables = ["search": title]
        } else {
            return nil
        }
        var request = URLRequest(url: endpoint, timeoutInterval: 15)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.httpBody = try? JSONSerialization.data(withJSONObject: ["query": query, "variables": variables])
        guard let (data, response) = try? await TrackerHTTP.session.data(for: request),
              (response as? HTTPURLResponse)?.statusCode == 200 else { return nil }
        return parse(data)
    }

    static func parse(_ data: Data) -> AniListShow? {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let media = (root["data"] as? [String: Any])?["Media"] as? [String: Any],
              let id = media.int64("id") else { return nil }
        let title = media["title"] as? [String: Any] ?? [:]
        let romaji = title.text("romaji")
        let english = title.text("english")
        let cover = media["coverImage"] as? [String: Any]
        var show = AniListShow(id: id, title: romaji ?? english ?? title.text("native") ?? "")
        show.malID = media.int64("idMal")
        show.siteURL = media.text("siteUrl")
        show.englishTitle = english == romaji ? nil : english
        show.nativeTitle = title.text("native")
        show.synonyms = media.strings("synonyms")
        show.cover = cover?.text("large")
        show.color = cover?.text("color")
        show.banner = media.text("bannerImage")
        show.description = media.text("description").map(stripHTML)
        show.format = media.text("format")
        show.status = media.text("status")
        show.season = media.text("season")
        show.seasonYear = media.int("seasonYear")
        show.episodes = media.int("episodes")
        show.durationMinutes = media.int("duration")
        show.source = media.text("source")
        show.averageScore = media.int("averageScore")
        show.meanScore = media.int("meanScore")
        show.genres = media.strings("genres")
        show.tags = media.objects("tags").compactMap { tag in
            guard let name = tag.text("name") else { return nil }
            let spoiler = tag["isMediaSpoiler"] as? Bool == true || tag["isGeneralSpoiler"] as? Bool == true
            return ShowTag(name: name, rank: tag.int("rank") ?? 0, spoiler: spoiler)
        }
        show.startDate = date(media["startDate"])
        show.endDate = date(media["endDate"])
        show.studios = (media["studios"] as? [String: Any])?.objects("nodes").compactMap { $0.text("name") } ?? []
        show.links = media.objects("externalLinks").compactMap { link in
            link.text("url").map { ShowLink(site: link.text("site") ?? $0, url: $0) }
        }
        show.characters = (media["characters"] as? [String: Any])?.objects("edges").compactMap(character) ?? []
        show.relations = (media["relations"] as? [String: Any])?.objects("edges").compactMap(relation) ?? []
        return show
    }

    private static func character(_ edge: [String: Any]) -> ShowCharacter? {
        guard let person = person(edge["node"]) else { return nil }
        let voice = edge.objects("voiceActors").lazy.compactMap { Self.person($0) }.first
        return ShowCharacter(person: person, role: edge.text("role"), voiceActor: voice)
    }

    private static func person(_ value: Any?) -> ShowPerson? {
        guard let node = value as? [String: Any], let id = node.int64("id"),
              let name = (node["name"] as? [String: Any])?.text("full") else { return nil }
        return ShowPerson(id: id, name: name, image: (node["image"] as? [String: Any])?.text("medium"))
    }

    private static func relation(_ edge: [String: Any]) -> ShowRelation? {
        guard let node = edge["node"] as? [String: Any], let id = node.int64("id") else { return nil }
        let title = node["title"] as? [String: Any] ?? [:]
        let romaji = title.text("romaji")
        let english = title.text("english")
        guard let shown = english ?? romaji else { return nil }
        return ShowRelation(
            anilistID: id,
            malID: node.int64("idMal"),
            relation: edge.text("relationType") ?? "OTHER",
            type: node.text("type"),
            title: shown,
            altTitle: english != nil && romaji != english ? romaji : nil,
            cover: (node["coverImage"] as? [String: Any])?.text("medium"),
            format: node.text("format"),
            status: node.text("status"),
            year: node.int("seasonYear"),
            episodes: node.int("episodes")
        )
    }

    private static func date(_ value: Any?) -> ShowDate? {
        guard let date = value as? [String: Any], let year = date.int("year") else { return nil }
        return ShowDate(year: year, month: date.int("month"), day: date.int("day"))
    }

    /// Anime relations only (a source can't play the manga or a music video), in `relationOrder`.
    static func watchable(_ relations: [ShowRelation]) -> [ShowRelation] {
        let rank = { (relation: ShowRelation) in
            relationOrder.firstIndex(of: relation.relation) ?? relationOrder.count
        }
        return relations
            .filter { ($0.type == nil || $0.type == "ANIME") && $0.format != "MUSIC" }
            .enumerated()
            .sorted { (rank($0.element), $0.offset) < (rank($1.element), $1.offset) }
            .map(\.element)
    }

    /// "SIDE_STORY" → "Side story", "TV_SHORT" → "Tv short"; TV, OVA, ONA stay capitals.
    static func humanize(_ raw: String?) -> String? {
        guard let raw, !raw.trimmingCharacters(in: .whitespaces).isEmpty else { return nil }
        guard raw.count > 3 else { return raw }
        let lowered = raw.lowercased().replacingOccurrences(of: "_", with: " ")
        return lowered.prefix(1).uppercased() + lowered.dropFirst()
    }

    static func stripHTML(_ text: String) -> String {
        text.replacingOccurrences(of: "<br\\s*/?>", with: "\n", options: [.regularExpression, .caseInsensitive])
            .replacingOccurrences(of: "<[^>]+>", with: "", options: .regularExpression)
            .replacingOccurrences(of: "\n{3,}", with: "\n\n", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

extension [String: Any] {
    func text(_ key: String) -> String? {
        guard let value = self[key] as? String,
              !value.trimmingCharacters(in: .whitespaces).isEmpty else { return nil }
        return value
    }

    func int(_ key: String) -> Int? {
        switch self[key] {
        case let number as NSNumber: number.intValue
        case let text as String: Int(text)
        default: nil
        }
    }

    func int64(_ key: String) -> Int64? {
        int(key).map(Int64.init)
    }

    func number(_ key: String) -> Double? {
        switch self[key] {
        case let number as NSNumber: number.doubleValue
        case let text as String: Double(text.trimmingCharacters(in: .whitespaces))
        default: nil
        }
    }

    func strings(_ key: String) -> [String] {
        (self[key] as? [Any] ?? []).compactMap { $0 as? String }.filter { !$0.isEmpty }
    }

    func objects(_ key: String) -> [[String: Any]] {
        (self[key] as? [Any] ?? []).compactMap { $0 as? [String: Any] }
    }
}
