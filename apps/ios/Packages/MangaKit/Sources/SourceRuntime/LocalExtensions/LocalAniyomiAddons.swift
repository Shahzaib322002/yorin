import Foundation

/// Aniyomi extensions run on this iPhone as Stremio add-ons, answered in-process: the app's add-on client asks
/// `yorin-local://aniyomi/<pkg>/…` and gets what Yorin Server's AniyomiAddons.kt would send for the same extension,
/// so Anime browse, details and the player use them with no new screens. Same id scheme, catalogs, metas and streams:
///
/// - Ids: `aniyomi:<pkg>:<sourceId>:<base64url of the url>`, an anime's url (metas) or an episode's (videos, streams).
///   Everything is of type `series`: an anime's episodes are its videos.
/// - Catalogs per source: `<sourceId>-popular`, `<sourceId>-latest` (when the source has it), `<sourceId>-search`
///   (`search` required); `skip` becomes the extension's page by the first page's size.
/// - Meta: the details, with the episodes as videos (season from the anime's season number, else 1; episode from
///   the episode number, else its position from the end).
/// - Streams: the episode's videos in the extension's order; a video's headers become
///   `behaviorHints.proxyHeaders.request` (with `notWebReady`), its subtitles the stream's `subtitles`.
public final class LocalAniyomiAddons: Sendable {
    public static let scheme = "yorin-local"
    static let series = "series"

    public struct Reply: Sendable {
        public var status: Int
        public var body: Data
    }

    private let host: any LocalExtensionHost
    private let extensions: @Sendable () async -> [LocalInstalledExtension]
    private let pageSizes = Locked<[String: Int]>([:])
    private let videoCache = Locked<[String: (at: Date, videos: [[String: Any]])]>([:])

    /// `extensions`: the installed extensions now (only the anime ones are served).
    public init(host: any LocalExtensionHost, extensions: @escaping @Sendable () async -> [LocalInstalledExtension]) {
        self.host = host
        self.extensions = extensions
    }

    /// `yorin-local://aniyomi/<pkg>/manifest.json`.
    public static func manifestURL(pkg: String) -> String {
        "\(scheme)://aniyomi/\(pkg)/manifest.json"
    }

    public static func isLocal(_ url: String) -> Bool {
        url.hasPrefix("\(scheme)://aniyomi/")
    }

    public static func prefix(_ pkg: String) -> String {
        "aniyomi:\(pkg):"
    }

    /// `aniyomi:<pkg>:<sourceId>:<base64url of url>`.
    public static func encode(pkg: String, sourceID: String, url: String) -> String {
        let b64 = Data(url.utf8).base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
        return prefix(pkg) + sourceID + ":" + b64
    }

    /// The source id and url of `id`, or nil when it isn't one of `pkg`'s.
    public static func decode(pkg: String, id: String) -> (sourceID: String, url: String)? {
        guard id.hasPrefix(prefix(pkg)) else { return nil }
        let rest = id.dropFirst(prefix(pkg).count)
        guard let colon = rest.firstIndex(of: ":") else { return nil }
        let sourceID = String(rest[..<colon])
        guard !sourceID.isEmpty, sourceID.allSatisfy(\.isASCII), sourceID.allSatisfy(\.isNumber) else { return nil }
        var b64 = String(rest[rest.index(after: colon)...])
            .replacingOccurrences(of: "-", with: "+")
            .replacingOccurrences(of: "_", with: "/")
        while b64.count % 4 != 0 {
            b64 += "="
        }
        guard let data = Data(base64Encoded: b64), let url = String(data: data, encoding: .utf8), !url.isEmpty
        else { return nil }
        return (sourceID, url)
    }

    // MARK: Requests

    /// Answers a `yorin-local://aniyomi/<pkg>/<resource>` request.
    public func handle(_ url: String) async -> Reply {
        guard Self.isLocal(url) else { return Self.notFound("not a local add-on") }
        let afterScheme = url.dropFirst("\(Self.scheme)://aniyomi/".count)
        let pathAndQuery = afterScheme.split(separator: "?", maxSplits: 1)
        let path = String(pathAndQuery.first ?? "")
        let query = pathAndQuery.count > 1 ? Self.parseExtra(String(pathAndQuery[1])) : [:]
        guard let slash = path.firstIndex(of: "/") else { return Self.notFound("not found") }
        let pkg = String(path[..<slash])
        let resource = String(path[path.index(after: slash)...])
        guard let ext = await extensions().first(where: { $0.isAnime && $0.pkgName == pkg }) else {
            return Self.notFound("no Aniyomi extension \(pkg)")
        }
        do {
            if resource == "manifest.json" {
                return try Self.json(Self.manifest(ext))
            }
            guard let parsed = Self.parseResource(resource) else { return Self.notFound("not found") }
            let extra = Self.parseExtra(parsed.extra ?? "").merging(query) { first, _ in first }
            switch parsed.kind {
            case "catalog": return try await catalog(ext, id: parsed.id, extra: extra)
            case "meta": return try await meta(ext, id: parsed.id)
            case "stream": return try await streams(ext, id: parsed.id)
            default: return try await subtitles(ext, id: parsed.id)
            }
        } catch let error as LocalExtensionError {
            return Reply(
                status: error.code == "unknownSource" ? 404 : 502,
                body: (try? JSONSerialization.data(withJSONObject: ["error": error.message])) ?? Data()
            )
        } catch {
            return Reply(
                status: 502,
                body: (try? JSONSerialization.data(withJSONObject: ["error": error.localizedDescription])) ?? Data()
            )
        }
    }

    // MARK: Manifest

    /// The add-on manifest of an installed anime extension.
    public static func manifestObject(_ ext: LocalInstalledExtension) -> [String: Any] {
        manifest(ext)
    }

    static func manifest(_ ext: LocalInstalledExtension) -> [String: Any] {
        let multi = ext.sources.count > 1
        var catalogs: [[String: Any]] = []
        for source in ext.sources {
            let label = multi ? "\(source.name) (\(source.lang.uppercased()))" : source.name
            catalogs.append(catalog("\(source.id)-popular", "\(label): Popular", search: false))
            if source.supportsLatest {
                catalogs.append(catalog("\(source.id)-latest", "\(label): Latest", search: false))
            }
            catalogs.append(catalog("\(source.id)-search", "\(label): Search", search: true))
        }
        return [
            "id": "app.yorin.aniyomi.\(ext.pkgName)",
            "version": semver(ext.versionName),
            "name": ext.displayName,
            "description": "Aniyomi extension \(ext.displayName), running on this iPhone.",
            "resources": ["catalog", "meta", "stream", "subtitles"],
            "types": [series],
            "idPrefixes": [prefix(ext.pkgName)],
            "catalogs": catalogs,
        ]
    }

    private static func catalog(_ id: String, _ name: String, search: Bool) -> [String: Any] {
        var extra: [[String: Any]] = []
        if search {
            extra.append(["name": "search", "isRequired": true])
        }
        extra.append(["name": "skip"])
        return ["type": series, "id": id, "name": name, "extra": extra]
    }

    // MARK: Catalog

    private func catalog(_ ext: LocalInstalledExtension, id catalogID: String, extra: [String: String]) async throws
        -> Reply {
        guard let dash = catalogID.lastIndex(of: "-") else { return Self.notFound("unknown catalog \(catalogID)") }
        let sourceID = String(catalogID[..<dash])
        let kind = String(catalogID[catalogID.index(after: dash)...])
        guard ext.sources.contains(where: { $0.id == sourceID }), ["popular", "latest", "search"].contains(kind) else {
            return Self.notFound("unknown catalog \(catalogID)")
        }
        let query = extra["search"]
        if kind == "search", query?.trimmingCharacters(in: .whitespaces).isEmpty ?? true {
            return try Self.json(["metas": [Any]()])
        }
        let skip = max(0, Int(extra["skip"] ?? "") ?? 0)
        let host = host
        func fetch(_ page: Int) async throws -> [[String: Any]] {
            var args: [String: Any] = ["source": sourceID, "page": page]
            if kind == "search" {
                args["query"] = query ?? ""
            }
            let result = try await Self.object(host.call("anime.\(kind)", json: Self.data(args)))
            return result["animes"] as? [[String: Any]] ?? []
        }
        let sizeKey = "\(ext.pkgName)/\(catalogID)/\(query ?? "")"
        var page = 1
        if skip > 0 {
            var size = pageSizes.value[sizeKey] ?? 0
            if size == 0 {
                size = try await fetch(1).count
                if size > 0 {
                    pageSizes.update { $0[sizeKey] = size }
                }
            }
            page = size <= 0 ? 1 : skip / size + 1
        }
        let animes = try await fetch(page)
        if page == 1, !animes.isEmpty {
            pageSizes.update { $0[sizeKey] = animes.count }
        }
        let metas: [[String: Any]] = animes.compactMap { anime in
            guard let url = anime["url"] as? String else { return nil }
            var meta: [String: Any] = [
                "id": Self.encode(pkg: ext.pkgName, sourceID: sourceID, url: url),
                "type": Self.series,
                "name": anime["title"] as? String ?? "",
                "posterShape": "poster",
            ]
            if let poster = anime["thumbnailUrl"] as? String {
                meta["poster"] = poster
            }
            return meta
        }
        return try Self.json(["metas": metas])
    }

    // MARK: Meta

    private func meta(_ ext: LocalInstalledExtension, id: String) async throws -> Reply {
        guard let (sourceID, url) = decode(ext, id) else { return Self.notFound("unknown id") }
        let details = try await Self.object(host.call(
            "anime.details", json: Self.data(["source": sourceID, "anime": ["url": url]])
        ))
        let episodes = try await Self.array(host.call(
            "anime.episodes", json: Self.data(["source": sourceID, "anime": details])
        ))
        let seasonNumber = (details["seasonNumber"] as? NSNumber)?.doubleValue ?? 0
        let season = seasonNumber > 0 ? Int(seasonNumber) : 1
        var videos: [[String: Any]] = []
        for (index, episode) in episodes.enumerated() {
            guard let episodeURL = episode["url"] as? String else { continue }
            var video: [String: Any] = [
                "id": Self.encode(pkg: ext.pkgName, sourceID: sourceID, url: episodeURL),
                "title": episode["name"] as? String ?? "",
                "season": season,
                "episode": Self.episodeNumber(
                    (episode["episodeNumber"] as? NSNumber)?.doubleValue,
                    episodes.count - index
                ),
            ]
            if let date = (episode["dateUpload"] as? NSNumber)?.int64Value, date > 0 {
                video["released"] = Self.isoDate(date)
            }
            if let preview = episode["previewUrl"] as? String {
                video["thumbnail"] = preview
            }
            if let summary = episode["summary"] as? String {
                video["overview"] = summary
            }
            videos.append(video)
        }
        var meta: [String: Any] = [
            "id": id, "type": Self.series, "name": details["title"] as? String ?? "", "videos": videos,
        ]
        if let poster = details["thumbnailUrl"] as? String {
            meta["poster"] = poster
        }
        if let background = details["backgroundUrl"] as? String ?? details["thumbnailUrl"] as? String {
            meta["background"] = background
        }
        if let description = details["description"] as? String {
            meta["description"] = description
        }
        let genres = (details["genre"] as? String)?.split(separator: ",")
            .map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty } ?? []
        if !genres.isEmpty {
            meta["genres"] = genres
        }
        return try Self.json(["meta": meta])
    }

    /// The episode's own number when it has one (whole numbers as integers), else its place in the list.
    static func episodeNumber(_ number: Double?, _ position: Int) -> Any {
        guard let number, number > 0 else { return position }
        return number == number.rounded(.down) ? Int(number) as Any : number as Any
    }

    // MARK: Streams and subtitles

    private func videos(_ ext: LocalInstalledExtension, sourceID: String, episodeURL: String) async throws
        -> [[String: Any]] {
        let key = "\(ext.pkgName)/\(sourceID)/\(episodeURL)"
        if let hit = videoCache.value[key], Date().timeIntervalSince(hit.at) < 120 {
            return hit.videos
        }
        let videos = try await Self.array(host.call(
            "anime.videos", json: Self.data(["source": sourceID, "episode": ["url": episodeURL]])
        ))
        videoCache.update { $0[key] = (Date(), videos) }
        return videos
    }

    private func streams(_ ext: LocalInstalledExtension, id: String) async throws -> Reply {
        guard let (sourceID, url) = decode(ext, id) else { return Self.notFound("unknown id") }
        let sourceName = ext.sources.first { $0.id == sourceID }?.name ?? ext.displayName
        var streams: [[String: Any]] = []
        for video in try await videos(ext, sourceID: sourceID, episodeURL: url) {
            guard let streamURL = video["url"] as? String, !streamURL.isEmpty, streamURL != "null" else { continue }
            let quality = video["quality"] as? String ?? ""
            let hoster = video["hoster"] as? String
            var hints: [String: Any] = ["bingeGroup": "aniyomi-\(ext.pkgName)-\(quality)"]
            let headers = video["headers"] as? [String: String] ?? [:]
            if !headers.isEmpty {
                hints["notWebReady"] = true
                var request: [String: String] = [:]
                for (name, value) in headers {
                    request[Self.headerName(name)] = value
                }
                hints["proxyHeaders"] = ["request": request]
            }
            var stream: [String: Any] = [
                "name": hoster.map { quality.contains($0) ? quality : "\($0) \(quality)" }
                    ?? (quality.isEmpty ? sourceName : quality),
                "description": sourceName,
                "url": streamURL,
                "behaviorHints": hints,
            ]
            let subtitles = Self.subtitles(of: [video])
            if !subtitles.isEmpty {
                stream["subtitles"] = subtitles
            }
            streams.append(stream)
        }
        return try Self.json(["streams": streams])
    }

    private func subtitles(_ ext: LocalInstalledExtension, id: String) async throws -> Reply {
        guard let (sourceID, url) = decode(ext, id) else { return Self.notFound("unknown id") }
        let videos = try await videos(ext, sourceID: sourceID, episodeURL: url)
        return try Self.json(["subtitles": Self.subtitles(of: videos)])
    }

    static func subtitles(of videos: [[String: Any]]) -> [[String: Any]] {
        var seen = Set<String>()
        var out: [[String: Any]] = []
        for track in videos.flatMap({ $0["subtitles"] as? [[String: Any]] ?? [] }) {
            guard let url = track["url"] as? String, seen.insert(url).inserted else { continue }
            out.append([
                "id": "aniyomi-sub-\(out.count)",
                "url": url,
                "lang": languageCode(track["lang"] as? String ?? ""),
            ])
        }
        return out
    }

    // MARK: Helpers

    private func decode(_ ext: LocalInstalledExtension, _ id: String) -> (String, String)? {
        guard let (sourceID, url) = Self.decode(pkg: ext.pkgName, id: id),
              ext.sources.contains(where: { $0.id == sourceID }) else { return nil }
        return (sourceID, url)
    }

    /// `catalog|meta|stream|subtitles/<type>/<id>[/<extra>].json`.
    static func parseResource(_ resource: String) -> (kind: String, id: String, extra: String?)? {
        guard resource.hasSuffix(".json") else { return nil }
        let parts = resource.dropLast(5).split(separator: "/", maxSplits: 3, omittingEmptySubsequences: false)
        guard parts.count >= 3, ["catalog", "meta", "stream", "subtitles"].contains(String(parts[0])) else {
            return nil
        }
        let id = String(parts[2]).removingPercentEncoding ?? String(parts[2])
        return (String(parts[0]), id, parts.count > 3 ? String(parts[3]) : nil)
    }

    /// Stremio's extra segment or a query string: `search=a%20b&skip=20`.
    static func parseExtra(_ text: String) -> [String: String] {
        var out: [String: String] = [:]
        for pair in text.split(separator: "&") {
            let kv = pair.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false)
            guard let key = kv.first.map(String.init), !key.isEmpty else { continue }
            let value = kv.count > 1 ? String(kv[1]) : ""
            out[key.removingPercentEncoding ?? key] =
                (value.replacingOccurrences(of: "+", with: " ").removingPercentEncoding ?? value)
        }
        return out
    }

    /// `x.y.z` from a version name (Stremio wants semver): `14.3` is `14.3.0`.
    static func semver(_ versionName: String) -> String {
        var parts = versionName.split(separator: ".").map { part -> String in
            let digits = part.prefix { $0.isNumber }
            return digits.isEmpty ? "0" : String(digits)
        }
        while parts.count < 3 {
            parts.append("0")
        }
        return parts.prefix(3).joined(separator: ".")
    }

    /// Common header names in their usual spelling; HTTP ignores the case, some clients don't.
    static func headerName(_ name: String) -> String {
        switch name.lowercased() {
        case "referer": "Referer"
        case "user-agent": "User-Agent"
        case "origin": "Origin"
        case "cookie": "Cookie"
        default: name
        }
    }

    /// A subtitle's language as a three-letter code when it can be told (`en`, `eng`, `English`,
    /// `Spanish (Latin America)`); anything else stays as it is.
    public static func languageCode(_ label: String) -> String {
        let trimmed = label.trimmingCharacters(in: .whitespaces)
        let lower = trimmed.lowercased()
        let letters = lower.allSatisfy { ("a" ... "z").contains($0) }
        if lower.count == 3, letters {
            return lower
        }
        let english = Locale(identifier: "en")
        if lower.count == 2, letters {
            return Self.alpha3(Locale.Language(identifier: lower)) ?? trimmed
        }
        let name = lower.split(separator: "(").first.map { String($0) }?
            .split(separator: "-").first.map { $0.trimmingCharacters(in: .whitespaces) } ?? lower
        for code in Locale.LanguageCode.isoLanguageCodes where code.identifier.count == 2 {
            if english.localizedString(forLanguageCode: code.identifier)?.lowercased() == name {
                return Self.alpha3(Locale.Language(identifier: code.identifier)) ?? trimmed
            }
        }
        return trimmed
    }

    private static func alpha3(_ language: Locale.Language) -> String? {
        language.languageCode?.identifier(.alpha3)
    }

    public static func isoDate(_ ms: Int64) -> String {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime]
        return formatter.string(from: Date(timeIntervalSince1970: Double(ms) / 1000))
    }

    private static func notFound(_ message: String) -> Reply {
        Reply(status: 404, body: (try? JSONSerialization.data(withJSONObject: ["error": message])) ?? Data())
    }

    private static func json(_ object: [String: Any]) throws -> Reply {
        try Reply(status: 200, body: JSONSerialization.data(withJSONObject: object))
    }

    private static func data(_ object: [String: Any]) throws -> Data {
        try JSONSerialization.data(withJSONObject: object)
    }

    private static func object(_ data: Data) throws -> [String: Any] {
        try JSONSerialization.jsonObject(with: data) as? [String: Any] ?? [:]
    }

    private static func array(_ data: Data) throws -> [[String: Any]] {
        try JSONSerialization.jsonObject(with: data) as? [[String: Any]] ?? []
    }
}

/// A value behind a lock, for the add-ons' small caches.
final class Locked<Value>: @unchecked Sendable {
    private var stored: Value
    private let lock = NSLock()

    init(_ value: Value) {
        stored = value
    }

    var value: Value {
        lock.withLock { stored }
    }

    func update(_ change: (inout Value) -> Void) {
        lock.withLock { change(&stored) }
    }
}
