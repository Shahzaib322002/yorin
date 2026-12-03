import Foundation

/// The OpenSubtitles v3 Stremio add-on: subtitles by IMDb id (plus season and episode for series).
public struct OpenSubtitlesAddon: Sendable {
    public static let baseURL = "https://opensubtitles-v3.strem.io"

    private let http: any MediaHTTP

    public init(http: any MediaHTTP) {
        self.http = http
    }

    /// Series when both season and episode are given, otherwise movie.
    public static func url(imdbId: String, season: Int?, episode: Int?) -> String {
        if let season, let episode {
            return "\(baseURL)/subtitles/series/\(imdbId):\(season):\(episode).json"
        }
        return "\(baseURL)/subtitles/movie/\(imdbId).json"
    }

    /// Entries without a URL and repeated URLs are dropped. Labels are language names; repeats get " 2", " 3" ….
    public static func parse(_ data: Data) -> [SubtitleRef] {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let items = root["subtitles"] as? [[String: Any]]
        else { return [] }
        var seenURLs = Set<String>()
        var labelCounts: [String: Int] = [:]
        var result: [SubtitleRef] = []
        for item in items {
            guard let url = item["url"] as? String, !url.isEmpty, seenURLs.insert(url).inserted else { continue }
            let lang = (item["lang"] as? String).flatMap { $0.isEmpty ? nil : $0 }
            let name = MediaLanguage.displayName(lang)
            let count = (labelCounts[name] ?? 0) + 1
            labelCounts[name] = count
            result.append(SubtitleRef(url: url, label: count == 1 ? name : "\(name) \(count)", lang: lang))
        }
        return result
    }

    /// Empty on any failure.
    public func subtitles(imdbId: String, season: Int? = nil, episode: Int? = nil) async -> [SubtitleRef] {
        let url = Self.url(imdbId: imdbId, season: season, episode: episode)
        guard let response = try? await http.get(url, headers: ["Accept": "application/json"]),
              response.status == 200
        else { return [] }
        return Self.parse(response.body)
    }
}
