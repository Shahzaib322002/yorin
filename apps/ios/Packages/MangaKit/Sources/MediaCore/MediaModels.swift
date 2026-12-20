import Foundation

/// How a stream is packaged. `unknown` streams are still tried; only MKV needs a dedicated engine.
public enum StreamContainer: String, Sendable, Codable, CaseIterable {
    case hls
    case mp4
    case mkv
    case unknown

    /// Guesses the container from the URL path (query and fragment ignored): the last path segment's extension
    /// first, then any `.m3u8` anywhere in the path.
    public static func sniff(_ url: String) -> StreamContainer {
        let path = urlPath(url).lowercased()
        let last = path.split(separator: "/", omittingEmptySubsequences: false).last.map(String.init) ?? ""
        if let dot = last.lastIndex(of: ".") {
            switch last[last.index(after: dot)...] {
            // A DASH manifest is served to the players as HLS (`DashManifest`).
            case "m3u8", "m3u", "mpd": return .hls
            case "mp4", "m4v", "mov": return .mp4
            case "mkv": return .mkv
            default: break
            }
        }
        return path.contains(".m3u8") ? .hls : .unknown
    }

    /// The path part of a URL string without query, fragment, scheme or host. Empty when there is no path.
    static func urlPath(_ url: String) -> String {
        var rest = Substring(url)
        if let cut = rest.firstIndex(where: { $0 == "?" || $0 == "#" }) {
            rest = rest[..<cut]
        }
        guard let scheme = rest.range(of: "://") else { return String(rest) }
        rest = rest[scheme.upperBound...]
        guard let slash = rest.firstIndex(of: "/") else { return "" }
        return String(rest[slash...])
    }
}

/// Which audio a stream carries, as the source labels it.
public enum StreamKind: String, Sendable, Codable, CaseIterable {
    case sub
    case dub
    case raw
    case unknown

    public init(raw: String?) {
        self = StreamKind(rawValue: (raw ?? "").lowercased()) ?? .unknown
    }
}

/// A subtitle track offered alongside a stream (or found by an add-on).
public struct SubtitleRef: Sendable, Hashable, Codable {
    public var url: String
    public var label: String
    /// Language code as the provider gave it (ISO 639-1 or 639-2), or a site's label ("English"), when known.
    public var lang: String?
    /// `vtt`, `srt` or `ass` when the source said (media sources always do); nil means sniff it.
    public var format: String?
    /// The source marks this track as the one to show first.
    public var isDefault: Bool?

    public init(url: String, label: String, lang: String? = nil, format: String? = nil, isDefault: Bool? = nil) {
        self.url = url
        self.label = label
        self.lang = lang
        self.format = format
        self.isDefault = isDefault
    }
}

/// The kinds of skippable interval AniSkip (and sources) report.
public enum SkipType: String, Sendable, Codable, CaseIterable {
    case op
    case ed
    case mixedOp = "mixed-op"
    case mixedEd = "mixed-ed"
    case recap
}

/// One skippable interval, in milliseconds.
public struct SkipSegment: Sendable, Hashable, Codable {
    public var type: SkipType
    public var startMs: Int64
    public var endMs: Int64

    public init(type: SkipType, startMs: Int64, endMs: Int64) {
        self.type = type
        self.startMs = startMs
        self.endMs = endMs
    }
}

/// One playable stream returned by a media source's `getVideoSources`.
public struct MediaStream: Sendable, Hashable, Codable {
    public var url: String
    public var quality: String?
    public var label: String?
    public var container: StreamContainer
    public var headers: [String: String]
    public var kind: StreamKind
    public var audioLang: String?
    public var subtitles: [SubtitleRef]
    public var skips: [SkipSegment]

    /// `container` defaults to a guess from the URL.
    public init(
        url: String,
        quality: String? = nil,
        label: String? = nil,
        container: StreamContainer? = nil,
        headers: [String: String] = [:],
        kind: StreamKind = .unknown,
        audioLang: String? = nil,
        subtitles: [SubtitleRef] = [],
        skips: [SkipSegment] = []
    ) {
        self.url = url
        self.quality = quality
        self.label = label
        self.container = container ?? StreamContainer.sniff(url)
        self.headers = headers
        self.kind = kind
        self.audioLang = audioLang
        self.subtitles = subtitles
        self.skips = skips
    }
}
