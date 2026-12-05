import Foundation

/// A cast member from TMDB credits.
struct TMDBCastMember: Hashable, Sendable, Identifiable {
    var id: Int
    var name: String
    var character: String?
    var profileURL: String?
}

/// A title TMDB recommends.
struct TMDBTitle: Hashable, Sendable, Identifiable {
    var id: Int
    var isTV: Bool
    var title: String
    var year: Int?
    var posterURL: String?
}

/// What the movie and TV pages use from TMDB's details call.
struct TMDBDetails: Hashable, Sendable {
    var id: Int
    var isTV: Bool
    var runtimeMinutes: Int?
    var tagline: String?
    var voteAverage: Double?
    var voteCount = 0
    /// The US certification (`PG-13`, `TV-MA`).
    var certification: String?
    var networks: [String] = []
    var seasons: Int?
    /// A show's own season names and posters by season number (0 = Specials), for the season cards.
    var seasonArt: [Int: TMDBSeasonArt] = [:]
    var episodes: Int?
    var firstYear: Int?
    var lastYear: Int?
    var status: String?
    var cast: [TMDBCastMember] = []
    var recommendations: [TMDBTitle] = []
    /// The official YouTube trailer's key.
    var trailerKey: String?

    /// `vote_average` once at least 20 people voted.
    var rating: Double? {
        guard let voteAverage, voteAverage > 0, voteCount >= 20 else { return nil }
        return voteAverage
    }

    var webURL: String {
        "https://www.themoviedb.org/\(isTV ? "tv" : "movie")/\(id)"
    }
}

/// One season's own name and poster from a show's details.
struct TMDBSeasonArt: Hashable, Sendable {
    /// Nil when it's only the generic "Season 2" / "Specials".
    var name: String?
    var posterURL: String?
}

/// TMDB's v3 API with the build's read token (`TMDB_READ_TOKEN` in Secrets.xcconfig, reaching Info.plist as
/// `TMDBReadToken`). Without a token every call returns nil and the pages show what Cinemeta and Trakt have.
enum TMDBClient {
    static let base = "https://api.themoviedb.org/3"
    static let imageBase = "https://image.tmdb.org/t/p/"

    static var token: String? {
        guard let value = Bundle.main.object(forInfoDictionaryKey: "TMDBReadToken") as? String else { return nil }
        let trimmed = value.trimmingCharacters(in: .whitespaces)
        return trimmed.isEmpty || trimmed.contains("$(") ? nil : trimmed
    }

    static var isAvailable: Bool {
        token != nil
    }

    @MainActor private static var detailsCache: [String: TMDBDetails] = [:]
    @MainActor private static var findCache: [String: Int] = [:]

    /// TMDB's id for an IMDb id, from `/find`.
    @MainActor
    static func find(imdbID: String, isTV: Bool) async -> Int? {
        let key = "\(imdbID):\(isTV)"
        if let hit = findCache[key] {
            return hit
        }
        guard let root = await get("/find/\(imdbID)", query: ["external_source": "imdb_id"]) else { return nil }
        let results = root[isTV ? "tv_results" : "movie_results"] as? [[String: Any]] ?? []
        guard let id = results.first?["id"] as? Int else { return nil }
        findCache[key] = id
        return id
    }

    /// Details with credits, recommendations, certifications and videos in one call.
    @MainActor
    static func details(id: Int, isTV: Bool) async -> TMDBDetails? {
        let key = "\(id):\(isTV)"
        if let hit = detailsCache[key] {
            return hit
        }
        let extras = "credits,recommendations,videos," + (isTV ? "content_ratings" : "release_dates")
        guard let root = await get("/\(isTV ? "tv" : "movie")/\(id)", query: ["append_to_response": extras])
        else { return nil }
        let details = parseDetails(root, id: id, isTV: isTV)
        detailsCache[key] = details
        return details
    }

    static func parseDetails(_ root: [String: Any], id: Int, isTV: Bool) -> TMDBDetails {
        var details = TMDBDetails(id: id, isTV: isTV)
        let runtimes = root["episode_run_time"] as? [Int] ?? []
        details.runtimeMinutes = (root["runtime"] as? Int).flatMap { $0 > 0 ? $0 : nil } ?? runtimes.first
        details.tagline = (root["tagline"] as? String).flatMap { $0.isEmpty ? nil : $0 }
        details.voteAverage = (root["vote_average"] as? NSNumber)?.doubleValue
        details.voteCount = root["vote_count"] as? Int ?? 0
        details.networks = (root["networks"] as? [[String: Any]] ?? []).compactMap { $0["name"] as? String }
        details.seasons = root["number_of_seasons"] as? Int
        details.seasonArt = seasonArt(root["seasons"])
        details.episodes = root["number_of_episodes"] as? Int
        details.firstYear = year(root["first_air_date"] ?? root["release_date"])
        details.lastYear = isTV ? year(root["last_air_date"]) : nil
        details.status = root["status"] as? String
        details.certification = isTV ? tvCertification(root) : movieCertification(root)
        let cast = (root["credits"] as? [String: Any])?["cast"] as? [[String: Any]] ?? []
        details.cast = cast.prefix(30).compactMap { member in
            guard let id = member["id"] as? Int, let name = member["name"] as? String else { return nil }
            return TMDBCastMember(
                id: id,
                name: name,
                character: (member["character"] as? String).flatMap { $0.isEmpty ? nil : $0 },
                profileURL: image(member["profile_path"], size: "w185")
            )
        }
        let recommended = (root["recommendations"] as? [String: Any])?["results"] as? [[String: Any]] ?? []
        details.recommendations = recommended.compactMap { title(from: $0, defaultTV: isTV) }
        let videos = (root["videos"] as? [String: Any])?["results"] as? [[String: Any]] ?? []
        let trailers = videos.filter { $0["site"] as? String == "YouTube" && $0["type"] as? String == "Trailer" }
        details.trailerKey = (trailers.first { $0["official"] as? Bool == true } ?? trailers.first)?["key"] as? String
        return details
    }

    /// Episode scores (`vote_average` with at least one vote) by (season, episode), 20 seasons per call.
    @MainActor
    static func episodeRatings(id: Int, seasons: [Int]) async -> [CinemetaMeta.Key: Double] {
        var ratings: [CinemetaMeta.Key: Double] = [:]
        let wanted = seasons.filter { $0 > 0 }.sorted()
        for start in stride(from: 0, to: wanted.count, by: 20) {
            let chunk = wanted[start ..< min(start + 20, wanted.count)]
            let append = chunk.map { "season/\($0)" }.joined(separator: ",")
            guard let root = await get("/tv/\(id)", query: ["append_to_response": append]) else { continue }
            for season in chunk {
                let episodes = (root["season/\(season)"] as? [String: Any])?["episodes"] as? [[String: Any]] ?? []
                for episode in episodes {
                    guard let number = episode["episode_number"] as? Int,
                          let average = (episode["vote_average"] as? NSNumber)?.doubleValue, average > 0,
                          (episode["vote_count"] as? Int ?? 0) >= 1 else { continue }
                    ratings[CinemetaMeta.Key(season: season, episode: number)] = average
                }
            }
        }
        return ratings
    }

    /// The IMDb id of a TMDB title, to open it as a Stremio item.
    @MainActor
    static func imdbID(of title: TMDBTitle) async -> String? {
        let root = await get("/\(title.isTV ? "tv" : "movie")/\(title.id)/external_ids", query: [:])
        return (root?["imdb_id"] as? String).flatMap { $0.hasPrefix("tt") ? $0 : nil }
    }

    // MARK: Helpers

    static func title(from item: [String: Any], defaultTV: Bool) -> TMDBTitle? {
        guard let id = item["id"] as? Int else { return nil }
        let isTV = (item["media_type"] as? String).map { $0 == "tv" } ?? defaultTV
        guard let name = (item["title"] ?? item["name"]) as? String else { return nil }
        return TMDBTitle(
            id: id,
            isTV: isTV,
            title: name,
            year: year(item["release_date"] ?? item["first_air_date"]),
            posterURL: image(item["poster_path"], size: "w342")
        )
    }

    /// `seasons` of a TV details call: each season's poster, and its name unless it's the generic one.
    static func seasonArt(_ value: Any?) -> [Int: TMDBSeasonArt] {
        let seasons = value as? [[String: Any]] ?? []
        return seasons.reduce(into: [:]) { result, season in
            guard let number = season["season_number"] as? Int else { return }
            let name = (season["name"] as? String)?.trimmingCharacters(in: .whitespaces) ?? ""
            let generic = name.isEmpty || name == "Specials" || name == "Season \(number)"
            let art = TMDBSeasonArt(name: generic ? nil : name, posterURL: image(season["poster_path"], size: "w342"))
            if art.name != nil || art.posterURL != nil {
                result[number] = art
            }
        }
    }

    static func image(_ path: Any?, size: String) -> String? {
        guard let path = path as? String, !path.isEmpty else { return nil }
        return imageBase + size + path
    }

    static func year(_ value: Any?) -> Int? {
        guard let text = value as? String, text.count >= 4 else { return nil }
        return Int(text.prefix(4))
    }

    static func movieCertification(_ root: [String: Any]) -> String? {
        let results = (root["release_dates"] as? [String: Any])?["results"] as? [[String: Any]] ?? []
        let us = results.first { $0["iso_3166_1"] as? String == "US" }
        let dates = us?["release_dates"] as? [[String: Any]] ?? []
        return dates.compactMap { ($0["certification"] as? String).flatMap { $0.isEmpty ? nil : $0 } }.first
    }

    static func tvCertification(_ root: [String: Any]) -> String? {
        let results = (root["content_ratings"] as? [String: Any])?["results"] as? [[String: Any]] ?? []
        return (results.first { $0["iso_3166_1"] as? String == "US" }?["rating"] as? String)
            .flatMap { $0.isEmpty ? nil : $0 }
    }

    private static func get(_ path: String, query: [String: String]) async -> [String: Any]? {
        guard let token, var components = URLComponents(string: base + path) else { return nil }
        if !query.isEmpty {
            components.queryItems = query.map { URLQueryItem(name: $0.key, value: $0.value) }
        }
        guard let url = components.url else { return nil }
        var request = URLRequest(url: url, timeoutInterval: 15)
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        guard let (data, response) = try? await TrackerHTTP.session.data(for: request),
              (response as? HTTPURLResponse)?.statusCode == 200 else { return nil }
        return try? JSONSerialization.jsonObject(with: data) as? [String: Any]
    }
}
