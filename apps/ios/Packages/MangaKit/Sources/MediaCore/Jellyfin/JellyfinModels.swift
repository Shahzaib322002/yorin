import Foundation

/// Loose readers over `JSONSerialization` output: a missing or mistyped field is skipped, never an error.
enum JellyfinJSON {
    static func text(_ json: [String: Any]?, _ key: String) -> String? {
        switch json?[key] {
        case let s as String:
            let t = s.trimmingCharacters(in: .whitespacesAndNewlines)
            return t.isEmpty ? nil : t
        case let n as NSNumber where !(n === kCFBooleanTrue || n === kCFBooleanFalse):
            return n.stringValue
        default:
            return nil
        }
    }

    static func int(_ json: [String: Any]?, _ key: String) -> Int64? {
        guard let n = json?[key] as? NSNumber, !(n === kCFBooleanTrue || n === kCFBooleanFalse) else { return nil }
        return n.int64Value
    }

    static func double(_ json: [String: Any]?, _ key: String) -> Double? {
        guard let n = json?[key] as? NSNumber, !(n === kCFBooleanTrue || n === kCFBooleanFalse) else { return nil }
        return n.doubleValue
    }

    static func bool(_ json: [String: Any]?, _ key: String) -> Bool? {
        (json?[key] as? NSNumber).map(\.boolValue)
    }

    static func object(_ json: [String: Any]?, _ key: String) -> [String: Any]? {
        json?[key] as? [String: Any]
    }

    static func objects(_ json: [String: Any]?, _ key: String) -> [[String: Any]] {
        (json?[key] as? [Any] ?? []).compactMap { $0 as? [String: Any] }
    }

    /// A list answer's items (`{"Items": […]}`), or a bare array.
    static func items(_ json: Any?) -> [[String: Any]] {
        if let array = json as? [Any] {
            return array.compactMap { $0 as? [String: Any] }
        }
        return objects(json as? [String: Any], "Items")
    }

    static func parse(_ data: Data) -> Any? {
        try? JSONSerialization.jsonObject(with: data)
    }
}

public enum JellyfinKind: String, Sendable, Codable, Hashable {
    case movie
    case tv
}

/// A library the user can browse.
public struct JellyfinLibrary: Sendable, Hashable, Codable {
    public var id: String
    public var name: String
    public var collectionType: String?
}

/// A poster in a row or grid. An episode stands for its show (`episodeID` says which episode to start).
public struct JellyfinCard: Sendable, Hashable, Codable {
    public var url: String
    public var title: String
    public var kind: JellyfinKind
    public var year: Int?
    public var posterURL: String?
    public var caption: String?
    public var episodeID: String?
}

public struct JellyfinCastMember: Sendable, Hashable, Codable {
    public var name: String
    public var role: String?
}

/// A title's page.
public struct JellyfinDetails: Sendable, Hashable {
    public var title: String
    public var kind: JellyfinKind
    public var year: Int?
    public var description: String?
    public var genres: [String]
    public var rating: Double?
    public var certification: String?
    public var status: String?
    public var posterURL: String?
    public var backdropURL: String?
    public var externalIDs: [String: String]
    public var cast: [JellyfinCastMember]
    public var director: String?
    public var studio: String?
    public var runtimeMinutes: Int?
}

/// An episode, with the server's watch state.
public struct JellyfinEpisode: Sendable, Hashable {
    public var url: String
    public var season: Int?
    public var number: Double
    public var title: String
    public var stillURL: String?
    public var summary: String?
    public var airDateMs: Int64?
    public var durationMs: Int64?
    public var positionMs: Int64
    public var played: Bool
}

public struct JellyfinSubtitle: Sendable, Hashable {
    public var label: String
    public var lang: String?
    public var url: String
    public var isDefault: Bool
}

/// One media source (a version of the file) as a direct stream.
public struct JellyfinStream: Sendable, Hashable {
    public var mediaSourceID: String
    public var url: String
    public var container: String
    public var quality: String?
    public var label: String?
    public var sizeBytes: Int64?
    public var audioLangs: [String]
    public var subtitles: [JellyfinSubtitle]

    /// The player's stream, with the auth headers (the token never goes in the URL).
    public func mediaStream(headers: [String: String]) -> MediaStream {
        MediaStream(
            url: url,
            quality: quality,
            label: label,
            container: StreamContainer(rawValue: container) ?? .unknown,
            headers: headers,
            kind: .raw,
            audioLang: audioLangs.first,
            subtitles: subtitles.map {
                SubtitleRef(url: $0.url, label: $0.label, lang: $0.lang, format: "vtt", isDefault: $0.isDefault)
            }
        )
    }
}

public struct JellyfinPlaybackInfo: Sendable, Hashable {
    public var playSessionID: String?
    public var streams: [JellyfinStream]
}

/// `POST /Users/AuthenticateByName`'s answer.
public struct JellyfinAuthResult: Sendable, Hashable {
    public var token: String
    public var userID: String
    public var userName: String
    public var serverID: String?
}

/// What a playback report is about.
public struct JellyfinReport: Sendable, Hashable {
    public var itemID: String
    public var mediaSourceID: String
    public var playSessionID: String?
    public var positionMs: Int64

    public init(itemID: String, mediaSourceID: String, playSessionID: String?, positionMs: Int64) {
        self.itemID = itemID
        self.mediaSourceID = mediaSourceID
        self.playSessionID = playSessionID
        self.positionMs = positionMs
    }

    private var base: [String: Any] {
        var m: [String: Any] = [
            "ItemId": itemID,
            "MediaSourceId": mediaSourceID,
            "PositionTicks": JellyfinMapping.msToTicks(max(0, positionMs)),
        ]
        if let playSessionID {
            m["PlaySessionId"] = playSessionID
        }
        return m
    }

    /// `POST /Sessions/Playing`.
    public var playing: [String: Any] {
        var m = base
        m["IsPaused"] = false
        m["CanSeek"] = true
        m["PlayMethod"] = "DirectStream"
        return m
    }

    /// `POST /Sessions/Playing/Progress`.
    public func progress(paused: Bool) -> [String: Any] {
        var m = base
        m["IsPaused"] = paused
        m["CanSeek"] = true
        m["PlayMethod"] = "DirectStream"
        m["EventName"] = paused ? "Pause" : "TimeUpdate"
        return m
    }

    /// `POST /Sessions/Playing/Stopped`.
    public var stopped: [String: Any] {
        base
    }
}

/// Parsing and mapping of server answers (`docs/MEDIA_SERVERS.md`, Shared rules).
public enum JellyfinMapping {
    public static func ticksToMs(_ ticks: Int64) -> Int64 {
        ticks / 10000
    }

    public static func msToTicks(_ ms: Int64) -> Int64 {
        ms * 10000
    }

    /// An ISO date (`2021-09-03T00:00:00.0000000Z`) as UTC epoch ms, read from its first 19 characters.
    public static func dateMs(_ raw: String) -> Int64? {
        guard raw.count >= 19 else { return nil }
        let s = Array(raw.prefix(19))
        func num(_ a: Int, _ b: Int) -> Int? {
            Int(String(s[a ..< b]))
        }
        guard let y = num(0, 4), let mo = num(5, 7), let d = num(8, 10), let h = num(11, 13), let mi = num(14, 16),
              let se = num(17, 19)
        else { return nil }
        var components = DateComponents()
        components.calendar = Calendar(identifier: .gregorian)
        components.timeZone = TimeZone(identifier: "UTC")
        (components.year, components.month, components.day) = (y, mo, d)
        (components.hour, components.minute, components.second) = (h, mi, se)
        guard (1 ... 12).contains(mo), (1 ... 31).contains(d), let date = components.date else { return nil }
        return Int64((date.timeIntervalSince1970 * 1000).rounded())
    }

    private static func primaryTag(_ item: [String: Any]) -> String? {
        JellyfinJSON.text(JellyfinJSON.object(item, "ImageTags"), "Primary")
    }

    /// Movies, shows, home videos, mixed folders; never music, books, photos, playlists or live TV.
    public static func libraries(_ json: Any?) -> [JellyfinLibrary] {
        JellyfinJSON.items(json).compactMap { item in
            let kind = JellyfinJSON.text(item, "CollectionType")?.lowercased()
            guard kind == nil || ["movies", "tvshows", "homevideos", "mixed"].contains(kind!),
                  let id = JellyfinJSON.text(item, "Id")
            else { return nil }
            return JellyfinLibrary(id: id, name: JellyfinJSON.text(item, "Name") ?? "", collectionType: kind)
        }
    }

    public static func card(base: String, _ item: [String: Any]) -> JellyfinCard? {
        guard let type = JellyfinJSON.text(item, "Type") else { return nil }
        let year = JellyfinJSON.int(item, "ProductionYear").map(Int.init)
        switch type {
        case "Movie", "Video", "Series":
            guard let id = JellyfinJSON.text(item, "Id"), let title = JellyfinJSON.text(item, "Name") else {
                return nil
            }
            return JellyfinCard(
                url: id,
                title: title,
                kind: type == "Series" ? .tv : .movie,
                year: year,
                posterURL: primaryTag(item).map { JellyfinPaths.poster(base: base, id: id, tag: $0) },
                caption: nil,
                episodeID: nil
            )
        case "Episode":
            guard let series = JellyfinJSON.text(item, "SeriesId"),
                  let title = JellyfinJSON.text(item, "SeriesName") ?? JellyfinJSON.text(item, "Name")
            else { return nil }
            let caption: String? = switch (
                JellyfinJSON.int(item, "ParentIndexNumber"),
                JellyfinJSON.int(item, "IndexNumber")
            ) {
            case let (s?, e?): "S\(s) · E\(e)"
            case let (nil, e?): "E\(e)"
            default: nil
            }
            return JellyfinCard(
                url: series,
                title: title,
                kind: .tv,
                year: year,
                posterURL: JellyfinJSON.text(item, "SeriesPrimaryImageTag").map {
                    JellyfinPaths.poster(base: base, id: series, tag: $0)
                },
                caption: caption,
                episodeID: JellyfinJSON.text(item, "Id")
            )
        default:
            return nil
        }
    }

    /// Cards for a list answer, de-duplicated by url (first wins).
    public static func cards(base: String, _ json: Any?) -> [JellyfinCard] {
        var out: [JellyfinCard] = []
        for card in JellyfinJSON.items(json).compactMap({ card(base: base, $0) })
            where !out.contains(where: { $0.url == card.url }) {
            out.append(card)
        }
        return out
    }

    public static func details(base: String, _ item: [String: Any]) -> JellyfinDetails? {
        guard let id = JellyfinJSON.text(item, "Id"), let title = JellyfinJSON.text(item, "Name") else { return nil }
        let everyone = JellyfinJSON.objects(item, "People")
        func people(_ type: String) -> [JellyfinCastMember] {
            everyone.filter { JellyfinJSON.text($0, "Type") == type }.compactMap { p in
                JellyfinJSON.text(p, "Name").map { JellyfinCastMember(name: $0, role: JellyfinJSON.text(p, "Role")) }
            }
        }
        var external: [String: String] = [:]
        for (key, value) in JellyfinJSON.object(item, "ProviderIds") ?? [:] {
            let k = key.lowercased()
            if ["imdb", "tmdb", "tvdb"].contains(k), let v = value as? String, !v.isEmpty {
                external[k] = v
            }
        }
        let series = JellyfinJSON.text(item, "Type") == "Series"
        let backdrop = (item["BackdropImageTags"] as? [Any])?.first as? String
        return JellyfinDetails(
            title: title,
            kind: series ? .tv : .movie,
            year: JellyfinJSON.int(item, "ProductionYear").map(Int.init),
            description: JellyfinJSON.text(item, "Overview"),
            genres: (item["Genres"] as? [Any] ?? []).compactMap { $0 as? String },
            rating: JellyfinJSON.double(item, "CommunityRating"),
            certification: JellyfinJSON.text(item, "OfficialRating"),
            status: series ? JellyfinJSON.text(item, "Status") : nil,
            posterURL: primaryTag(item).map { JellyfinPaths.poster(base: base, id: id, tag: $0) },
            backdropURL: backdrop.map { JellyfinPaths.backdrop(base: base, id: id, tag: $0) },
            externalIDs: external,
            cast: people("Actor"),
            director: people("Director").first?.name,
            studio: JellyfinJSON.objects(item, "Studios").first.flatMap { JellyfinJSON.text($0, "Name") },
            runtimeMinutes: JellyfinJSON.int(item, "RunTimeTicks").flatMap {
                $0 > 0 ? Int((Double($0) / 600_000_000).rounded()) : nil
            }
        )
    }

    private static func userData(_ item: [String: Any]) -> (Int64, Bool) {
        let data = JellyfinJSON.object(item, "UserData")
        return (
            JellyfinJSON.int(data, "PlaybackPositionTicks").map(ticksToMs) ?? 0,
            JellyfinJSON.bool(data, "Played") ?? false
        )
    }

    private static func duration(_ item: [String: Any]) -> Int64? {
        JellyfinJSON.int(item, "RunTimeTicks").flatMap { $0 > 0 ? ticksToMs($0) : nil }
    }

    /// A show's episodes in the server's order, without specials (season 0) and missing ones (`Virtual`).
    public static func episodes(base: String, _ json: Any?) -> [JellyfinEpisode] {
        JellyfinJSON.items(json).enumerated().compactMap { index, item in
            guard JellyfinJSON.int(item, "ParentIndexNumber") != 0,
                  JellyfinJSON.text(item, "LocationType") != "Virtual",
                  let id = JellyfinJSON.text(item, "Id")
            else { return nil }
            let (position, played) = userData(item)
            return JellyfinEpisode(
                url: id,
                season: JellyfinJSON.int(item, "ParentIndexNumber").map(Int.init),
                number: JellyfinJSON.int(item, "IndexNumber").map(Double.init) ?? Double(index + 1),
                title: JellyfinJSON.text(item, "Name") ?? "",
                stillURL: primaryTag(item).map { JellyfinPaths.still(base: base, id: id, tag: $0) },
                summary: JellyfinJSON.text(item, "Overview"),
                airDateMs: JellyfinJSON.text(item, "PremiereDate").flatMap(dateMs),
                durationMs: duration(item),
                positionMs: position,
                played: played
            )
        }
    }

    /// A movie (or video) as its single episode.
    public static func movieEpisode(_ item: [String: Any]) -> JellyfinEpisode? {
        guard let id = JellyfinJSON.text(item, "Id") else { return nil }
        let (position, played) = userData(item)
        return JellyfinEpisode(
            url: id,
            season: nil,
            number: 1,
            title: JellyfinJSON.text(item, "Name") ?? "",
            stillURL: nil,
            summary: nil,
            airDateMs: JellyfinJSON.text(item, "PremiereDate").flatMap(dateMs),
            durationMs: duration(item),
            positionMs: position,
            played: played
        )
    }

    /// A local episode's watch state after a refresh: seen is never undone; the server's position wins when it has
    /// one.
    public static func mergeWatchState(
        localSeen: Bool,
        localPositionMs: Int64,
        played: Bool,
        serverPositionMs: Int64
    ) -> (seen: Bool, positionMs: Int64) {
        let seen = localSeen || played
        let position = seen ? 0 : (serverPositionMs > 0 ? serverPositionMs : localPositionMs)
        return (seen, position)
    }

    /// The server's container list as one name: `mp4` when the list names it, else its first entry.
    public static func container(_ raw: String) -> String {
        let list = raw.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces).lowercased() }
            .filter { !$0.isEmpty }
        if list.contains("mp4") {
            return "mp4"
        }
        return list.first ?? "mkv"
    }

    /// The height bucket a video track's size falls in.
    public static func quality(width: Int64, height: Int64) -> String? {
        if width >= 3800 || height >= 2000 {
            return "2160p"
        }
        if width >= 1900 || height >= 1000 {
            return "1080p"
        }
        if width >= 1260 || height >= 700 {
            return "720p"
        }
        return height > 0 ? "\(height)p" : nil
    }

    /// `PlaybackInfo` (or an item that carries `MediaSources`): the streams and the play session.
    public static func playbackInfo(base: String, itemID: String, _ json: [String: Any]) -> JellyfinPlaybackInfo {
        let streams = JellyfinJSON.objects(json, "MediaSources").compactMap { source -> JellyfinStream? in
            guard let sourceID = JellyfinJSON.text(source, "Id") else { return nil }
            let container = container(JellyfinJSON.text(source, "Container") ?? "")
            let tracks = JellyfinJSON.objects(source, "MediaStreams")
            func of(_ type: String) -> [[String: Any]] {
                tracks.filter { JellyfinJSON.text($0, "Type") == type }
            }
            let video = of("Video").first
            var audio: [String] = []
            for lang in of("Audio").compactMap({ JellyfinJSON.text($0, "Language") }) where !audio.contains(lang) {
                audio.append(lang)
            }
            let subtitles = of("Subtitle").compactMap { s -> JellyfinSubtitle? in
                guard JellyfinJSON.bool(s, "IsExternal") == true, JellyfinJSON.bool(s, "IsTextSubtitleStream") == true,
                      let index = JellyfinJSON.int(s, "Index")
                else { return nil }
                let lang = JellyfinJSON.text(s, "Language")
                return JellyfinSubtitle(
                    label: JellyfinJSON.text(s, "DisplayTitle") ?? JellyfinJSON.text(s, "Title") ?? lang
                        ?? "Track \(index)",
                    lang: lang,
                    url: JellyfinPaths.subtitle(base: base, item: itemID, mediaSource: sourceID, index: Int(index)),
                    isDefault: JellyfinJSON.bool(s, "IsDefault") ?? false
                )
            }
            return JellyfinStream(
                mediaSourceID: sourceID,
                url: JellyfinPaths.stream(base: base, item: itemID, mediaSource: sourceID, container: container),
                container: container,
                quality: video.flatMap {
                    quality(width: JellyfinJSON.int($0, "Width") ?? 0, height: JellyfinJSON.int($0, "Height") ?? 0)
                },
                label: JellyfinJSON.text(source, "Name"),
                sizeBytes: JellyfinJSON.int(source, "Size"),
                audioLangs: audio,
                subtitles: subtitles
            )
        }
        return JellyfinPlaybackInfo(playSessionID: JellyfinJSON.text(json, "PlaySessionId"), streams: streams)
    }

    public static func authResult(_ json: [String: Any]) -> JellyfinAuthResult? {
        guard let user = JellyfinJSON.object(json, "User"), let token = JellyfinJSON.text(json, "AccessToken"),
              let userID = JellyfinJSON.text(user, "Id")
        else { return nil }
        return JellyfinAuthResult(
            token: token,
            userID: userID,
            userName: JellyfinJSON.text(user, "Name") ?? "",
            serverID: JellyfinJSON.text(json, "ServerId") ?? JellyfinJSON.text(user, "ServerId")
        )
    }
}
