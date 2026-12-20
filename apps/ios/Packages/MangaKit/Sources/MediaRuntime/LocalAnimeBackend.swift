import Foundation
import SourceRuntime

/// One source of an Aniyomi extension running on this iPhone, answering a media source's calls (MediaSourceHost's
/// native backend): popular and latest are the home rows, then search, details with episodes, and the episode's
/// videos as streams. Calls go to the extension host (`anime.*`, docs/ios-on-device-extensions.md).
public struct LocalAnimeBackend: MediaNativeBackend {
    public let info: LocalSourceInfo
    public let host: any LocalExtensionHost

    public init(info: LocalSourceInfo, host: any LocalExtensionHost) {
        self.info = info
        self.host = host
    }

    /// The description a script would report for itself.
    public static func description(of info: LocalSourceInfo, version: String) -> MediaSourceDescription {
        MediaSourceDescription(json: .object([
            "format": .string("native"),
            "info": .object([
                "name": .string(info.name), "lang": .string(info.lang), "baseUrl": .string(info.baseUrl ?? ""),
                "type": .string("anime"), "version": .string(version),
            ]),
            "methods": .array(["getHome", "getHomePage", "search", "getDetail", "getEpisodes", "getVideoSources"]
                .map(JSONValue.string)),
        ]))
    }

    public func invoke(_ method: String, _ arguments: [JSONValue]) async throws -> JSONValue {
        switch method {
        case "getInfo":
            return .object([
                "name": .string(info.name), "lang": .string(info.lang), "baseUrl": .string(info.baseUrl ?? ""),
                "type": .string("anime"),
            ])
        case "getHome":
            var rows: [JSONValue] = []
            await rows.append(row(title: "Popular", id: "popular", page: 1))
            if info.supportsLatest {
                await rows.append(row(title: "Latest", id: "latest", page: 1))
            }
            return .array(rows.filter { ($0["items"]?.array?.isEmpty ?? true) == false })
        case "getHomePage":
            let page = max(1, arguments[safe: 1]?.int ?? 1)
            return try await .array(listing(arguments[safe: 0]?.string ?? "popular", page: page, query: nil))
        case "search":
            let query = arguments[safe: 0]?.string ?? ""
            return try await .array(listing("search", page: max(1, arguments[safe: 1]?.int ?? 1), query: query))
        case "getDetail":
            return try await detail(url: arguments[safe: 0]?.string ?? "")
        case "getEpisodes":
            return try await detail(url: arguments[safe: 0]?.string ?? "")["episodes"] ?? .array([])
        case "getVideoSources":
            return try await videos(episodeURL: arguments[safe: 0]?.string ?? "")
        default:
            return .array([])
        }
    }

    // MARK: Calls

    private func call(_ method: String, _ args: [String: Any]) async throws -> JSONValue {
        var args = args
        args["source"] = info.id
        let data = try await host.call(method, json: JSONSerialization.data(withJSONObject: args))
        guard let text = String(data: data, encoding: .utf8) else { return .null }
        return try JSONValue.parse(text)
    }

    private func row(title: String, id: String, page: Int) async -> JSONValue {
        let items = await (try? listing(id, page: page, query: nil)) ?? []
        return .object(["title": .string(title), "id": .string(id), "items": .array(items)])
    }

    private func listing(_ kind: String, page: Int, query: String?) async throws -> [JSONValue] {
        var args: [String: Any] = ["page": page]
        if let query {
            args["query"] = query
        }
        let result = try await call(
            "anime.\(kind == "search" ? "search" : kind == "latest" ? "latest" : "popular")",
            args
        )
        return (result["animes"]?.array ?? []).compactMap(Self.item)
    }

    static func item(_ anime: JSONValue) -> JSONValue? {
        guard let url = anime["url"]?.nonEmptyString else { return nil }
        var object: [String: JSONValue] = [
            "id": .string(url), "url": .string(url), "title": .string(anime["title"]?.string ?? ""),
            "type": .string("anime"),
        ]
        if let cover = anime["thumbnailUrl"]?.nonEmptyString {
            object["cover"] = .string(cover)
        }
        return .object(object)
    }

    private func detail(url: String) async throws -> JSONValue {
        let details = try await call("anime.details", ["anime": ["url": url]])
        let episodes = try await call("anime.episodes", ["anime": details.foundationObject])
        var object = Self.item(.object(["url": .string(url)]))?.object ?? [:]
        if case let .object(fields) = details {
            object["title"] = .string(fields["title"]?.string ?? "")
            if let cover = fields["thumbnailUrl"]?.nonEmptyString {
                object["cover"] = .string(cover)
            }
            if let description = fields["description"]?.nonEmptyString {
                object["description"] = .string(description)
            }
            let genres = (fields["genre"]?.string ?? "").split(separator: ",")
                .map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
            object["genres"] = .array(genres.map(JSONValue.string))
            object["studios"] = .array([fields["author"]?.nonEmptyString, fields["artist"]?.nonEmptyString]
                .compactMap(\.self).map(JSONValue.string))
            switch fields["status"]?.int ?? 0 {
            case 1: object["status"] = .string("Ongoing")
            case 2, 4: object["status"] = .string("Completed")
            case 5: object["status"] = .string("Cancelled")
            case 6: object["status"] = .string("On hiatus")
            default: break
            }
        }
        let list = episodes.array ?? []
        object["episodes"] = .array(list.enumerated().compactMap { index, episode in
            guard let episodeURL = episode["url"]?.nonEmptyString else { return nil }
            var item: [String: JSONValue] = [
                "id": .string(episodeURL), "url": .string(episodeURL),
                "title": .string(episode["name"]?.string ?? ""),
                "number": .number(Self.number(episode["episodeNumber"]?.double, position: list.count - index)),
            ]
            if let preview = episode["previewUrl"]?.nonEmptyString {
                item["thumbnail"] = .string(preview)
            }
            if let date = episode["dateUpload"]?.double, date > 0 {
                item["airDate"] = .string(LocalAniyomiAddons.isoDate(Int64(date)))
            }
            return .object(item)
        })
        return .object(object)
    }

    /// The episode's own number when it has one, else its place in the list (the oldest is 1).
    static func number(_ number: Double?, position: Int) -> Double {
        guard let number, number > 0 else { return Double(position) }
        return number
    }

    /// Many extensions already start the quality with the hoster ("HD-2 - Sub - 1080p"): it is not said twice.
    static func label(hoster: String?, quality: String) -> String {
        guard let hoster, !quality.lowercased().hasPrefix(hoster.lowercased()) else { return quality }
        return "\(hoster) \(quality)"
    }

    private func videos(episodeURL: String) async throws -> JSONValue {
        let result = try await call("anime.videos", ["episode": ["url": episodeURL]])
        return .array((result.array ?? []).compactMap { video in
            guard let url = video["url"]?.nonEmptyString, url != "null" else { return nil }
            var object: [String: JSONValue] = ["url": .string(url)]
            if let quality = video["quality"]?.nonEmptyString {
                object["quality"] = .string(quality)
                object["label"] = .string(LocalAnimeBackend.label(
                    hoster: video["hoster"]?.nonEmptyString,
                    quality: quality
                ))
            }
            if let headers = video["headers"]?.object, !headers.isEmpty {
                object["headers"] = .object(headers)
            }
            let tracks = (video["subtitles"]?.array ?? []).compactMap { track -> JSONValue? in
                guard let trackURL = track["url"]?.nonEmptyString else { return nil }
                let lang = track["lang"]?.string ?? ""
                return .object([
                    "url": .string(trackURL), "label": .string(lang.isEmpty ? "Subtitles" : lang),
                    "lang": .string(LocalAniyomiAddons.languageCode(lang)),
                ])
            }
            if !tracks.isEmpty {
                object["subtitles"] = .array(tracks)
            }
            return .object(object)
        })
    }
}

private extension Array {
    subscript(safe index: Int) -> Element? {
        indices.contains(index) ? self[index] : nil
    }
}

private extension JSONValue {
    /// Plain Foundation values, to send back to the host.
    var foundationObject: Any {
        switch self {
        case .null: NSNull()
        case let .bool(value): value
        case let .number(value): value
        case let .string(value): value
        case let .array(values): values.map(\.foundationObject)
        case let .object(values): values.mapValues(\.foundationObject)
        }
    }
}
