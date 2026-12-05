import Foundation

/// subtitlecat.com, a subtitle search beside OpenSubtitles. There is no API: the search page lists releases
/// (`index.php?search=`), each release's page lists the languages it has as `.srt` downloads. Languages marked
/// "Translate" are machine translations made on demand and are skipped (the app never starts one).
///
/// Being a good guest: plain HTTPS GETs with Yorin's user agent, one request at a time, results cached for 30 minutes,
/// a release page fetched only when the viewer opens it.
public enum SubtitleCat {
    public static let baseURL = "https://www.subtitlecat.com"

    /// One release in the search results.
    public struct Release: Sendable, Hashable, Identifiable {
        public var title: String
        /// Absolute URL of the release's page.
        public var pageURL: String
        /// "translated from English": the language of the original upload.
        public var originalLanguage: String?
        public var size: String?
        public var downloads: Int?
        public var languageCount: Int?

        public var id: String {
            pageURL
        }

        public init(
            title: String,
            pageURL: String,
            originalLanguage: String? = nil,
            size: String? = nil,
            downloads: Int? = nil,
            languageCount: Int? = nil
        ) {
            self.title = title
            self.pageURL = pageURL
            self.originalLanguage = originalLanguage
            self.size = size
            self.downloads = downloads
            self.languageCount = languageCount
        }
    }

    /// A language of a release that can be downloaded now.
    public struct Download: Sendable, Hashable {
        public var code: String
        public var name: String
        public var url: String

        public init(code: String, name: String, url: String) {
            self.code = code
            self.name = name
            self.url = url
        }
    }

    /// "Show S01E05" for an episode, the title alone for a movie.
    public static func query(title: String, season: Int?, episode: Int?) -> String {
        let clean = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let season, let episode else { return clean }
        return String(format: "%@ S%02dE%02d", clean, season, episode)
    }

    public static func searchURL(_ query: String) -> String {
        var allowed = CharacterSet.urlQueryAllowed
        allowed.remove(charactersIn: "&+=?#")
        let encoded = query.addingPercentEncoding(withAllowedCharacters: allowed) ?? query
        return "\(baseURL)/index.php?search=\(encoded)"
    }

    /// Releases in the search page's results table, in page order.
    public static func parseSearch(_ html: String) -> [Release] {
        guard let tbody = html.range(of: "<tbody", options: .caseInsensitive) else { return [] }
        let body = html[tbody.lowerBound...]
        var releases: [Release] = []
        var seen = Set<String>()
        for row in body.components(separatedBy: "<tr").dropFirst() {
            guard let link = firstMatch(#"<a\s+href="([^"]+\.html)"[^>]*>(.*?)</a>"#, in: row),
                  link.count == 2 else { continue }
            let page = absolute(link[0])
            guard seen.insert(page).inserted else { continue }
            let title = decode(strip(link[1]))
            guard !title.isEmpty else { continue }
            let original = firstMatch(#"\(translated from ([^)]+)\)"#, in: row)?.first.map(decode)
            let values = allMatches(#"sub-table__metric-value">([^<]*)"#, in: row).map {
                $0.trimmingCharacters(in: .whitespaces)
            }
            releases.append(Release(
                title: title,
                pageURL: page,
                originalLanguage: original,
                size: values.first.flatMap { $0.isEmpty ? nil : $0 },
                downloads: values.count > 1 ? Int(values[1]) : nil,
                languageCount: values.count > 2 ? Int(values[2]) : nil
            ))
        }
        return releases
    }

    /// The languages of a release page that have a ready `.srt` (a Download link); "Translate" ones are left out.
    public static func parseRelease(_ html: String) -> [Download] {
        var downloads: [Download] = []
        var seen = Set<String>()
        for piece in html.components(separatedBy: "class=\"sub-single\"").dropFirst() {
            // The block ends at its closing comment (or the next block); the page footer is never read as one.
            let block = piece.components(separatedBy: "./Sub single").first ?? piece
            guard let href = firstMatch(#"href="([^"]+\.srt)""#, in: block)?.first else { continue }
            let code = firstMatch(#"id="download_([A-Za-z0-9_-]+)""#, in: block)?.first
                ?? firstMatch(#"alt="([A-Za-z0-9_-]+)"\s+class="flag""#, in: block)?.first
                ?? ""
            let names = allMatches(#"<span>([^<]+)</span>"#, in: block)
            let name = names.first.map(decode) ?? MediaLanguage.displayName(code)
            let url = absolute(href)
            guard seen.insert(url).inserted else { continue }
            downloads.append(Download(code: code, name: name, url: url))
        }
        return downloads
    }

    /// A downloaded language as a track the player lists: "Arabic · SubtitleCat".
    public static func ref(_ download: Download, release: Release) -> SubtitleRef {
        SubtitleRef(url: download.url, label: "\(download.name) · SubtitleCat", lang: download.code, format: "srt")
    }

    static func absolute(_ href: String) -> String {
        if href.hasPrefix("http://") || href.hasPrefix("https://") {
            return href
        }
        return href.hasPrefix("/") ? baseURL + href : "\(baseURL)/\(href)"
    }

    private static func strip(_ html: String) -> String {
        html.replacingOccurrences(of: "<[^>]+>", with: "", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func decode(_ text: String) -> String {
        var result = text
        for (entity, value) in [("&amp;", "&"), ("&quot;", "\""), ("&#39;", "'"), ("&#039;", "'"), ("&lt;", "<"),
                                ("&gt;", ">"), ("&nbsp;", " ")] {
            result = result.replacingOccurrences(of: entity, with: value)
        }
        return result.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func firstMatch(_ pattern: String, in text: String) -> [String]? {
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.dotMatchesLineSeparators]),
              let match = regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)) else { return nil }
        return (1 ..< match.numberOfRanges).compactMap { Range(match.range(at: $0), in: text).map { String(text[$0]) } }
    }

    private static func allMatches(_ pattern: String, in text: String) -> [String] {
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.dotMatchesLineSeparators]) else {
            return []
        }
        return regex.matches(in: text, range: NSRange(text.startIndex..., in: text)).compactMap {
            Range($0.range(at: 1), in: text).map { String(text[$0]) }
        }
    }
}

/// SubtitleCat over HTTP: one request at a time, answers cached for 30 minutes.
public actor SubtitleCatClient {
    public static let cacheSeconds: TimeInterval = 30 * 60

    private let http: any MediaHTTP
    private let userAgent: String
    private let now: @Sendable () -> Date
    private var searches: [String: (at: Date, releases: [SubtitleCat.Release])] = [:]
    private var pages: [String: (at: Date, downloads: [SubtitleCat.Download])] = [:]
    private var busy = false
    private var waiters: [CheckedContinuation<Void, Never>] = []

    public init(http: any MediaHTTP, userAgent: String, now: @escaping @Sendable () -> Date = Date.init) {
        self.http = http
        self.userAgent = userAgent
        self.now = now
    }

    public func search(_ query: String) async throws -> [SubtitleCat.Release] {
        let key = query.lowercased()
        if let hit = searches[key], now().timeIntervalSince(hit.at) < Self.cacheSeconds {
            return hit.releases
        }
        let html = try await get(SubtitleCat.searchURL(query))
        let releases = SubtitleCat.parseSearch(html)
        searches[key] = (now(), releases)
        return releases
    }

    public func downloads(_ release: SubtitleCat.Release) async throws -> [SubtitleCat.Download] {
        if let hit = pages[release.pageURL], now().timeIntervalSince(hit.at) < Self.cacheSeconds {
            return hit.downloads
        }
        let html = try await get(release.pageURL)
        let downloads = SubtitleCat.parseRelease(html)
        pages[release.pageURL] = (now(), downloads)
        return downloads
    }

    private func get(_ url: String) async throws -> String {
        while busy {
            await withCheckedContinuation { waiters.append($0) }
        }
        busy = true
        defer {
            busy = false
            if !waiters.isEmpty {
                waiters.removeFirst().resume()
            }
        }
        let response = try await http.get(url, headers: ["User-Agent": userAgent, "Accept": "text/html"])
        guard response.status == 200 else { throw SubtitleCatError.status(response.status) }
        return String(bytes: response.body, encoding: .utf8) ?? String(bytes: response.body, encoding: .isoLatin1)
            ?? ""
    }
}

public enum SubtitleCatError: LocalizedError, Equatable {
    case status(Int)

    public var errorDescription: String? {
        switch self {
        case let .status(code): "SubtitleCat answered \(code)."
        }
    }
}
