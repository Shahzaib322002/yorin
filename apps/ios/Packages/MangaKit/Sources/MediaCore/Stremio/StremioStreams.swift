import Foundation

/// A stream the player can play, with what Stremio adds on top of `MediaStream`.
public struct StremioPlayable: Sendable, Hashable {
    /// url, quality, label (= add-on name), container, request headers and subtitles.
    public var stream: MediaStream
    /// The player ranks a stream of the previous episode's group first so autoplay stays on the release.
    public var bingeGroup: String?
    public var filename: String?
    public var videoSize: Int64?
    public var videoHash: String?
    /// The add-on's own line, whitespace folded: "Show S01E02 · 1.1 GB".
    public var detail: String?
    /// The picker's subtitle: `detail`, then the container ("Show S01E02 · 1.1 GB · MP4").
    public var detailLine: String?

    public init(
        stream: MediaStream,
        bingeGroup: String? = nil,
        filename: String? = nil,
        videoSize: Int64? = nil,
        videoHash: String? = nil,
        detail: String? = nil,
        detailLine: String? = nil
    ) {
        self.stream = stream
        self.bingeGroup = bingeGroup
        self.filename = filename
        self.videoSize = videoSize
        self.videoHash = videoHash
        self.detail = detail
        self.detailLine = detailLine
    }

    public var addonName: String? {
        stream.label
    }

    /// The hints subtitle add-ons take; nil when the add-on gave none.
    public var fileHints: StremioFileHints? {
        let hints = StremioFileHints(filename: filename, videoSize: videoSize, videoHash: videoHash)
        return hints.isEmpty ? nil : hints
    }
}

/// A trailer (opens YouTube) or an external link (opens outside the app).
public struct StremioLink: Sendable, Hashable {
    public var title: String
    public var url: String
    public var addonName: String

    public init(title: String, url: String, addonName: String) {
        self.title = title
        self.url = url
        self.addonName = addonName
    }
}

/// What one add-on's (or several merged add-ons') streams give the app.
public struct StremioStreamResult: Sendable, Hashable {
    /// Grouped by add-on (in add-on order), best quality first within each.
    public var playable: [StremioPlayable]
    public var trailers: [StremioLink]
    public var externalLinks: [StremioLink]
    /// `infoHash` or `magnet:` streams: never resolved, only counted.
    public var hiddenTorrents: Int

    public init(
        playable: [StremioPlayable] = [],
        trailers: [StremioLink] = [],
        externalLinks: [StremioLink] = [],
        hiddenTorrents: Int = 0
    ) {
        self.playable = playable
        self.trailers = trailers
        self.externalLinks = externalLinks
        self.hiddenTorrents = hiddenTorrents
    }

    public var streams: [MediaStream] {
        playable.map(\.stream)
    }

    public var isEmpty: Bool {
        playable.isEmpty && trailers.isEmpty && externalLinks.isEmpty && hiddenTorrents == 0
    }
}

/// Turns add-on streams into what the app can use:
/// - `url` (http/https): played, labelled with the add-on's name; `proxyHeaders.request` become request headers;
///   `notWebReady` doesn't matter.
/// - `ytId`: a trailer link that opens YouTube. `externalUrl`: a link opened outside the app.
/// - `infoHash` or a `magnet:` url: counted and hidden. Torrents are never resolved.
public enum StremioStreams {
    private static let qualityTokens: [String: String] = [
        "4320p": "4320p", "2160p": "2160p", "4k": "2160p", "uhd": "2160p", "1440p": "1440p", "1080p": "1080p",
        "720p": "720p", "576p": "576p", "480p": "480p", "360p": "360p", "240p": "240p",
    ]

    public static func map(_ streams: [StremioStream], addonName: String) -> StremioStreamResult {
        var playable: [StremioPlayable] = []
        var result = StremioStreamResult()
        for stream in streams {
            if let url = stream.url, isPlayableURL(url) {
                playable.append(play(stream, url: url, addonName: addonName))
            } else if let ytId = stream.ytId {
                result.trailers.append(
                    StremioLink(
                        title: stream.title ?? stream.name ?? "Trailer",
                        url: youTubeURL(ytId),
                        addonName: addonName
                    )
                )
            } else if let external = stream.externalUrl {
                result.externalLinks.append(
                    StremioLink(title: stream.title ?? stream.name ?? external, url: external, addonName: addonName)
                )
            } else if stream.infoHash != nil || stream.url?.lowercased().hasPrefix("magnet:") == true {
                result.hiddenTorrents += 1
            }
        }
        result.playable = playable.enumerated().sorted { lhs, rhs in
            let left = StreamRanker.qualityHeight(lhs.element.stream.quality) ?? 0
            let right = StreamRanker.qualityHeight(rhs.element.stream.quality) ?? 0
            return left != right ? left > right : lhs.offset < rhs.offset
        }.map(\.element)
        return result
    }

    /// Several add-ons' results in add-on order; a repeated URL (stream or link) is kept only the first time.
    public static func merge(_ results: [StremioStreamResult]) -> StremioStreamResult {
        var seen = Set<String>()
        var merged = StremioStreamResult()
        for result in results {
            merged.playable += result.playable.filter { seen.insert($0.stream.url).inserted }
            merged.trailers += result.trailers.filter { seen.insert($0.url).inserted }
            merged.externalLinks += result.externalLinks.filter { seen.insert($0.url).inserted }
            merged.hiddenTorrents += result.hiddenTorrents
        }
        return merged
    }

    /// "3 torrent streams hidden" / "1 torrent stream hidden"; nil for none.
    public static func hiddenTorrentsText(_ count: Int) -> String? {
        switch count {
        case ..<1: nil
        case 1: "1 torrent stream hidden"
        default: "\(count) torrent streams hidden"
        }
    }

    public static func youTubeURL(_ ytId: String) -> String {
        "https://www.youtube.com/watch?v=\(ytId)"
    }

    /// "1080p" from a stream's text ("4k" and "uhd" read as 2160p); nil when none says.
    public static func quality(_ text: String) -> String? {
        let tokens = text.lowercased().split { !($0.isLetter || $0.isNumber || $0 == "_") }
        for token in tokens {
            if let quality = qualityTokens[String(token)] {
                return quality
            }
        }
        return nil
    }

    /// From the URL, else the file name the add-on gave.
    public static func container(url: String, filename: String?) -> StreamContainer {
        let fromURL = StreamContainer.sniff(url)
        guard fromURL == .unknown, let filename else { return fromURL }
        return StreamContainer.sniff("https://file/" + filename)
    }

    /// For the next episode: streams of the same binge group first, order otherwise unchanged.
    public static func preferGroup(_ streams: [StremioPlayable], bingeGroup: String?) -> [StremioPlayable] {
        guard let bingeGroup else { return streams }
        return streams.filter { $0.bingeGroup == bingeGroup } + streams.filter { $0.bingeGroup != bingeGroup }
    }

    /// Subtitle refs from several add-ons: repeated URLs dropped, repeated language names numbered ("English 2").
    public static func subtitleRefs(_ subtitles: [StremioSubtitle]) -> [SubtitleRef] {
        var seen = Set<String>()
        var counts: [String: Int] = [:]
        return subtitles.compactMap { subtitle in
            guard seen.insert(subtitle.url).inserted else { return nil }
            let name = MediaLanguage.displayName(subtitle.lang)
            let count = (counts[name] ?? 0) + 1
            counts[name] = count
            return SubtitleRef(url: subtitle.url, label: count == 1 ? name : "\(name) \(count)", lang: subtitle.lang)
        }
    }

    private static func isPlayableURL(_ url: String) -> Bool {
        let lower = url.lowercased()
        return lower.hasPrefix("http://") || lower.hasPrefix("https://")
    }

    private static func play(_ stream: StremioStream, url: String, addonName: String) -> StremioPlayable {
        let text = [stream.name, stream.title, stream.description, stream.filename].compactMap(\.self)
            .joined(separator: " ")
        let container = container(url: url, filename: stream.filename)
        let media = MediaStream(
            url: url,
            quality: quality(text),
            label: addonName,
            container: container,
            headers: stream.headers,
            subtitles: stream.subtitles.map {
                SubtitleRef(url: $0.url, label: MediaLanguage.displayName($0.lang), lang: $0.lang)
            }
        )
        let detail = detail(stream)
        // The container once: "Tears of Steel · MP4" stays as it is.
        var containerName: String? = container == .unknown ? nil : container.rawValue.uppercased()
        if let name = containerName, detail?.uppercased().hasSuffix(name) == true {
            containerName = nil
        }
        let line = [detail, containerName].compactMap(\.self).joined(separator: " · ")
        return StremioPlayable(
            stream: media,
            bingeGroup: stream.bingeGroup,
            filename: stream.filename,
            videoSize: stream.videoSize,
            videoHash: stream.videoHash,
            detail: detail,
            detailLine: line.isEmpty ? nil : line
        )
    }

    /// The stream's title (else description, else name), its lines trimmed and joined with " · ".
    private static func detail(_ stream: StremioStream) -> String? {
        guard let text = stream.title ?? stream.description ?? stream.name else { return nil }
        let line = text.split(whereSeparator: \.isNewline)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
            .joined(separator: " · ")
        return line.isEmpty ? nil : line
    }
}
