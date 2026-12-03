import Foundation
import MediaCore

/// ani.zip's `mappings` for one anime: its ids on other services and the episode map (`EpisodeMapper`). Fetched only
/// when tracking needs them, and cached on disk for 7 days.
struct AniZipMappings: Sendable {
    /// `anilist`, `mal`, `kitsu`, ... as in `media_external_id`.
    let ids: [String: String]
    let mapper: EpisodeMapper?
    /// The show page's episode extras (title, still, runtime, air date, rating) by episode number.
    var extras: [Int: EpisodeExtra] = [:]

    static func parse(_ data: Data) throws -> AniZipMappings {
        guard let root = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw EpisodeMapperError.invalidJSON
        }
        let raw = root["mappings"] as? [String: Any] ?? [:]
        let names = [
            "anilist_id": "anilist", "mal_id": "mal", "kitsu_id": "kitsu", "anidb_id": "anidb",
            "thetvdb_id": "tvdb", "themoviedb_id": "tmdb", "imdb_id": "imdb",
        ]
        var ids: [String: String] = [:]
        for (key, provider) in names {
            switch raw[key] {
            case let number as NSNumber: ids[provider] = number.stringValue
            case let text as String where !text.isEmpty: ids[provider] = text
            default: break
            }
        }
        let mapper = try? EpisodeMapper(aniZipJSON: data)
        return AniZipMappings(
            ids: ids,
            mapper: mapper.flatMap { $0.mappings.isEmpty ? nil : $0 },
            extras: EpisodeExtras.fromAniZip(data)
        )
    }
}

/// Fetches ani.zip with a 7-day file cache in Caches.
actor AniZipClient {
    static let shared = AniZipClient()
    static let maxAge: TimeInterval = 7 * 24 * 3600

    private let directory: URL?
    private let session: URLSession
    private var memory: [String: AniZipMappings] = [:]

    init(directory: URL? = AniZipClient.defaultDirectory, session: URLSession = TrackerHTTP.session) {
        self.directory = directory
        self.session = session
    }

    static var defaultDirectory: URL? {
        FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first?
            .appendingPathComponent("anizip", isDirectory: true)
    }

    /// The query for the best known id: AniList, else MAL, else Kitsu.
    static func query(for ids: [String: String]) -> (name: String, value: String)? {
        for (provider, name) in [("anilist", "anilist_id"), ("mal", "mal_id"), ("kitsu", "kitsu_id")] {
            if let value = ids[provider], !value.isEmpty {
                return (name, value)
            }
        }
        return nil
    }

    /// The mappings for an anime with any of these ids; nil when none is known or ani.zip has nothing.
    func mappings(for ids: [String: String], now: Date = Date()) async -> AniZipMappings? {
        guard let query = Self.query(for: ids) else { return nil }
        let key = "\(query.name)-\(query.value)"
        if let cached = memory[key] {
            return cached
        }
        let file = directory?.appendingPathComponent("\(key).json")
        if let file, let attributes = try? FileManager.default.attributesOfItem(atPath: file.path),
           let modified = attributes[.modificationDate] as? Date, now.timeIntervalSince(modified) < Self.maxAge,
           let data = try? Data(contentsOf: file), let parsed = try? AniZipMappings.parse(data) {
            memory[key] = parsed
            return parsed
        }
        var components = URLComponents(string: "https://api.ani.zip/mappings")!
        components.queryItems = [URLQueryItem(name: query.name, value: query.value)]
        guard let url = components.url,
              let (data, response) = try? await TrackerHTTP.data(
                  for: URLRequest(url: url), step: "Loading episode numbers", session: session
              ),
              response.statusCode == 200, let parsed = try? AniZipMappings.parse(data) else { return nil }
        if let file, let directory {
            try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            try? data.write(to: file, options: .atomic)
        }
        memory[key] = parsed
        return parsed
    }
}
