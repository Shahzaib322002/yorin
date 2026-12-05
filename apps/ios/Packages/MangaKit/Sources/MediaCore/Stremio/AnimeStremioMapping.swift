import Foundation

/// Stremio add-ons for anime (`docs/stremio-anime.md`): the Kitsu id from Kitsu's own mappings API, which add-ons
/// take anime ids and whether the user has them on for anime, and Sub/Dub read from a stream's release text.
public enum AnimeStremio {
    // MARK: Kitsu mappings

    public static let kitsuMappings = "https://kitsu.io/api/edge/mappings"
    /// Kitsu's JSON:API answers 406 to `application/json`.
    public static let kitsuAccept = "application/vnd.api+json"
    /// A mapping is cached 30 days; "no mapping" a day, so a new season is picked up soon.
    public static let mappingMaxAge: TimeInterval = 30 * 24 * 3600
    public static let missMaxAge: TimeInterval = 24 * 3600
    /// Kitsu is skipped this long after a 429 or 5xx.
    public static let kitsuPause: TimeInterval = 10 * 60

    public enum Site: Sendable {
        case anilist
        case mal
    }

    /// Kitsu's lookup for an AniList or MAL anime id, with only the fields used.
    public static func kitsuMappingURL(site: Site, id: Int64) -> String {
        let name = site == .anilist ? "anilist%2Fanime" : "myanimelist%2Fanime"
        return "\(kitsuMappings)?filter%5BexternalSite%5D=\(name)&filter%5BexternalId%5D=\(id)&include=item"
            + "&fields%5Bmappings%5D=externalSite,externalId,item&fields%5Banime%5D=subtype,episodeCount"
    }

    /// The Kitsu anime a mapping points at.
    public struct KitsuEntry: Sendable, Hashable {
        public var id: Int64
        /// `TV`, `movie`, `OVA`, `ONA`, `special`, `music`.
        public var subtype: String?
        public var episodeCount: Int?

        public init(id: Int64, subtype: String? = nil, episodeCount: Int? = nil) {
            self.id = id
            self.subtype = subtype
            self.episodeCount = episodeCount
        }

        public var isMovie: Bool {
            subtype?.lowercased() == "movie"
        }
    }

    private static func int64(_ value: Any?) -> Int64? {
        switch value {
        case let number as NSNumber: number.int64Value
        case let text as String: Int64(text.trimmingCharacters(in: .whitespaces))
        default: nil
        }
    }

    /// The anime in a Kitsu mappings body; nil for "no mapping" or anything else.
    public static func parseKitsuMapping(_ data: Data) -> KitsuEntry? {
        guard let root = StremioJSON.object(data), let mappings = root["data"] as? [[String: Any]] else { return nil }
        let item = mappings.lazy
            .compactMap { (($0["relationships"] as? [String: Any])?["item"] as? [String: Any])?["data"] as? [String: Any] }
            .first { $0["type"] as? String == "anime" }
        guard let item, let id = int64(item["id"]) else { return nil }
        let included = (root["included"] as? [[String: Any]])?
            .first { $0["type"] as? String == "anime" && int64($0["id"]) == id }
        let attributes = included?["attributes"] as? [String: Any]
        return KitsuEntry(
            id: id,
            subtype: attributes?["subtype"] as? String,
            episodeCount: int64(attributes?["episodeCount"]).map { Int($0) }
        )
    }

    // MARK: Ids

    /// What the library knows about an anime entry; a stored `kitsu` id is used when Kitsu's mapping has none.
    public struct Known: Sendable, Hashable {
        public var anilist: Int64?
        public var mal: Int64?
        public var kitsu: Int64?
        public var imdb: String?
        public var movie: Bool

        public init(anilist: Int64? = nil, mal: Int64? = nil, kitsu: Int64? = nil, imdb: String? = nil, movie: Bool = false) {
            self.anilist = anilist
            self.mal = mal
            self.kitsu = kitsu
            self.imdb = imdb
            self.movie = movie
        }

        public var canLookUp: Bool {
            anilist != nil || mal != nil
        }
    }

    /// Kitsu's mapping, else the entry's stored Kitsu id, else ani.zip's; MAL and IMDb from the entry, else ani.zip.
    public static func ids(
        known: Known,
        kitsu: KitsuEntry?,
        aniZip: AnimeStremioBridge.IDs?
    ) -> (ids: AnimeStremioBridge.IDs, movie: Bool) {
        let ids = AnimeStremioBridge.IDs(
            kitsu: kitsu?.id ?? known.kitsu ?? aniZip?.kitsu,
            mal: known.mal ?? aniZip?.mal,
            imdb: known.imdb ?? aniZip?.imdb
        )
        return (ids, known.movie || kitsu?.isMovie == true)
    }

    // MARK: Cinemeta, the last resort for an IMDb id

    /// Cinemeta's search for a title (`docs/stremio-anime.md`): used when AniList knows the anime but neither Kitsu's
    /// mappings nor ani.zip give a Kitsu or IMDb id.
    public static func cinemetaSearchURL(title: String, movie: Bool) -> URL? {
        let allowed = CharacterSet.urlPathAllowed.subtracting(CharacterSet(charactersIn: "/?#=&:+"))
        guard let query = title.addingPercentEncoding(withAllowedCharacters: allowed), !query.isEmpty else { return nil }
        return URL(string: "https://v3-cinemeta.strem.io/catalog/\(movie ? "movie" : "series")/top/search=\(query).json")
    }

    /// The IMDb id of the search result whose name is exactly one of `titles` (ignoring case) and whose year is
    /// `year`; nil without a year or such a result.
    public static func cinemetaIMDb(searchJSON data: Data, titles: [String], year: Int?) -> String? {
        guard let year,
              let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let metas = root["metas"] as? [[String: Any]] else { return nil }
        let wanted = Set(titles.map { $0.trimmingCharacters(in: .whitespaces).lowercased() }.filter { !$0.isEmpty })
        for meta in metas {
            guard let name = meta["name"] as? String,
                  wanted.contains(name.trimmingCharacters(in: .whitespaces).lowercased()) else { continue }
            let released = (meta["releaseInfo"] as? String) ?? (meta["year"] as? String) ?? ""
            guard released.prefix(4) == String(year) else { continue }
            let id = (meta["imdb_id"] as? String) ?? (meta["id"] as? String)
            if let id, id.hasPrefix("tt") {
                return id
            }
        }
        return nil
    }

    // MARK: Add-ons

    /// How an add-on takes anime ids.
    public enum Support: String, Sendable {
        /// Answers `kitsu:` stream ids.
        case kitsu
        /// Answers only IMDb (`tt…`) stream ids.
        case imdbOnly = "imdb"
        case none
    }

    /// Whether the manifest's `stream` resource answers anime ids (its own types and prefixes, else the manifest's).
    public static func support(_ manifest: StremioManifest) -> Support {
        func answers(_ id: String) -> Bool {
            ["series", "anime", "movie"].contains { manifest.answers(resource: "stream", type: $0, id: id) }
        }
        if answers("kitsu:1:1") {
            return .kitsu
        }
        return answers("tt0000001:1:1") ? .imdbOnly : .none
    }

    /// Every installed add-on that answers anime ids is asked for anime (there is no per-add-on switch).
    public static func usedForAnime(_ manifest: StremioManifest) -> Bool {
        support(manifest) != .none
    }

    // MARK: Sub / Dub

    /// How an anime release carries its audio.
    public enum Audio: String, Sendable {
        case sub
        case dub
        case both

        /// The stream kind: `both` is what the title asks for (Sub or Dub), a dub when it asks for nothing.
        public func kind(asked: StreamKind?) -> StreamKind {
            switch self {
            case .sub: .sub
            case .dub: .dub
            case .both: asked == .sub ? .sub : .dub
            }
        }
    }

    private static let dubWords: Set<String> = ["dub", "dubs", "dubbed", "engdub", "dublado", "doblado", "doblaje"]
    private static let subWords: Set<String> = ["sub", "subs", "subtitle", "subtitles", "subbed", "esub", "esubs"]

    private static func words(_ text: String) -> [String] {
        text.lowercased().split { !($0.isLetter || $0.isNumber) }.map(String.init)
    }

    /// Reads an anime stream's text (name, title, filename). The show title's words never count ("Dubai Detective");
    /// flags alone never make a dub (anime releases flag their subtitle languages).
    public static func audio(text: String, title: String?) -> Audio {
        let titleWords = Set(title.map(words) ?? [])
        let all = words(text).filter { !titleWords.contains($0) }
        for (index, word) in all.enumerated() {
            let next = index + 1 < all.count ? all[index + 1] : nil
            switch word {
            case "dual", "dualaudio", "multiaudio":
                if next.map({ !subWords.contains($0) }) ?? true {
                    return .both
                }
            case "multi":
                // "MULTi", "Multi Audio"; "Multi-Subs" is subtitles.
                if next.map({ !subWords.contains($0) }) ?? true {
                    return .both
                }
            default:
                break
            }
        }
        let englishAudio = zip(all, all.dropFirst()).contains { ($0 == "english" || $0 == "eng") && $1 == "audio" }
        return all.contains(where: dubWords.contains) || englishAudio ? .dub : .sub
    }

    /// The add-on streams of an anime episode with their Sub/Dub kind from the release text.
    public static func classified(
        _ result: StremioStreamResult,
        title: String?,
        asked: StreamKind?
    ) -> StremioStreamResult {
        var result = result
        result.playable = result.playable.map { item in
            var item = item
            let text = [item.detail, item.filename].compactMap(\.self).joined(separator: "\n")
            item.stream.kind = audio(text: text, title: title).kind(asked: asked)
            return item
        }
        return result
    }
}
