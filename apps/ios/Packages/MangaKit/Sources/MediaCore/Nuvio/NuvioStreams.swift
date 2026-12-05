import Foundation

/// A provider's stream, normalised (`docs/NUVIO_PLUGINS.md`, "Streams"). `url` is `http(s)://` or `magnet:`; a bare
/// `infoHash` becomes a magnet.
public struct NuvioStream: Sendable, Hashable {
    public var url: String
    /// The provider's label (`name`), e.g. "Provider A 1080p".
    public var name: String?
    /// The description line(s) (`title`, else `description`).
    public var title: String?
    /// As given: "1080p", "4K", "720", "Auto"…
    public var quality: String?
    /// As given: "1.4 GB", or a byte count as text.
    public var size: String?
    /// Request headers playback needs (`headers`, else `behaviorHints.proxyHeaders.request`, else
    /// `behaviorHints.headers`), without `Range` and blank values.
    public var headers: [String: String]
    /// Set for torrents: the lower-case info hash.
    public var infoHash: String?
    public var fileIdx: Int?
    /// `tracker:<url>` sources (a magnet's `tr=` and `sources`).
    public var sources: [String]
    public var filename: String?
    public var language: String?
    public var seeders: Int?
    public var subtitles: [StremioSubtitle]

    public init(
        url: String,
        name: String? = nil,
        title: String? = nil,
        quality: String? = nil,
        size: String? = nil,
        headers: [String: String] = [:],
        infoHash: String? = nil,
        fileIdx: Int? = nil,
        sources: [String] = [],
        filename: String? = nil,
        language: String? = nil,
        seeders: Int? = nil,
        subtitles: [StremioSubtitle] = []
    ) {
        self.url = url
        self.name = name
        self.title = title
        self.quality = quality
        self.size = size
        self.headers = headers
        self.infoHash = infoHash
        self.fileIdx = fileIdx
        self.sources = sources
        self.filename = filename
        self.language = language
        self.seeders = seeders
        self.subtitles = subtitles
    }

    public var isTorrent: Bool {
        infoHash != nil
    }
}

/// Reads providers' stream objects leniently and drops what can't play; turns them into add-on streams.
public enum NuvioStreams {
    /// The first streams kept per provider.
    public static let maxStreams = 100

    /// What `getStreams` resolved to (JSON text of an array) → the streams that can play, at most `maxStreams`.
    public static func normalize(json: String) throws -> [NuvioStream] {
        guard let list = try? JSONSerialization.jsonObject(with: Data(json.utf8), options: [.fragmentsAllowed])
            as? [Any] else { throw NuvioStreamsError.notAList }
        return Array(list.compactMap(normalize).prefix(maxStreams))
    }

    /// One stream object, or nil when it has nothing playable.
    public static func normalize(_ value: Any) -> NuvioStream? {
        guard let v = value as? [String: Any] else { return nil }
        let rawURL = text(v, "url") ?? (v["url"] as? [String: Any]).flatMap { text($0, "url") } ?? text(v, "link")
        let hints = v["behaviorHints"] as? [String: Any]
        var headers = stringMap(v["headers"])
        if headers.isEmpty {
            headers = stringMap((hints?["proxyHeaders"] as? [String: Any])?["request"])
        }
        if headers.isEmpty {
            headers = stringMap(hints?["headers"])
        }
        var sources = (v["sources"] as? [Any] ?? []).compactMap { $0 as? String }
        let fileIdx = (v["fileIdx"] as? NSNumber).flatMap { StremioJSON.isBool($0) ? nil : $0.intValue }
            .flatMap { $0 >= 0 ? $0 : nil }
        let hash = text(v, "infoHash").flatMap(TorrentMagnet.normalizeInfoHash)
            ?? rawURL.flatMap { $0.lowercased().hasPrefix("magnet:") ? TorrentMagnet.infoHash(ofMagnet: $0) : nil }
        let url: String
        if let hash {
            if let magnet = rawURL, magnet.lowercased().hasPrefix("magnet:") {
                sources += TorrentMagnet.trackers(ofMagnet: magnet).map { "tracker:" + $0 }
            }
            url = fileIdx.map { "magnet:?xt=urn:btih:\(hash)&so=\($0)" } ?? "magnet:?xt=urn:btih:\(hash)"
        } else if let rawURL, isHTTP(rawURL) {
            url = rawURL
        } else {
            return nil
        }
        let subtitles: [StremioSubtitle] = (v["subtitles"] as? [Any] ?? []).compactMap { item in
            guard let s = item as? [String: Any], let url = text(s, "url"), isHTTP(url) else { return nil }
            return StremioSubtitle(
                id: nil,
                url: url,
                lang: text(s, "lang") ?? text(s, "language"),
                label: text(s, "label") ?? text(s, "name")
            )
        }
        let seeders = (v["seeders"] as? NSNumber).flatMap { StremioJSON.isBool($0) ? nil : $0.intValue }
            .flatMap { $0 >= 0 ? $0 : nil }
        return NuvioStream(
            url: url,
            name: text(v, "name"),
            title: text(v, "title") ?? text(v, "description"),
            quality: text(v, "quality") ?? text(v, "resolution"),
            size: text(v, "size"),
            headers: headers,
            infoHash: hash,
            fileIdx: fileIdx,
            sources: sources,
            filename: text(v, "filename") ?? hints.flatMap { text($0, "filename") },
            language: text(v, "language"),
            seeders: seeders,
            subtitles: subtitles
        )
    }

    /// "1080p", "4K", "720", "2160p HDR" → the height label the ranker uses ("1080p"); nil for "Auto" or unknown.
    public static func qualityLabel(_ quality: String) -> String? {
        let lower = quality.lowercased()
        if lower.contains("4k") || lower.contains("uhd") {
            return "2160p"
        }
        guard let digits = lower.split(whereSeparator: { !$0.isASCII || !$0.isNumber })
            .first(where: { (3 ... 4).contains($0.count) }), let height = Int(String(digits)),
            (144 ... 4320).contains(height) else { return nil }
        return "\(height)p"
    }

    /// "1.4 GB", "700MB", "1,2 GiB", or a plain byte count → bytes.
    public static func sizeBytes(_ size: String) -> Int64? {
        let s = size.trimmingCharacters(in: .whitespaces)
        if let n = Int64(s) {
            return n > 0 ? n : nil
        }
        guard let split = s.firstIndex(where: { $0.isASCII && $0.isLetter }),
              let number = Double(s[..<split].trimmingCharacters(in: .whitespaces)
                  .replacingOccurrences(of: ",", with: ".")) else { return nil }
        let multiplier: Double
        switch s[split...].trimmingCharacters(in: .whitespaces).uppercased() {
        case "TB", "TIB": multiplier = pow(1024, 4)
        case "GB", "GIB": multiplier = pow(1024, 3)
        case "MB", "MIB": multiplier = pow(1024, 2)
        case "KB", "KIB": multiplier = 1024
        default: return nil
        }
        return Int64(number * multiplier)
    }

    /// A plugin stream as an add-on stream, so it gets the add-on treatment (`StremioStreams.map`): quality and size
    /// from its text, request headers, torrents kept apart (and gated) like add-on torrents.
    public static func stremioStream(_ s: NuvioStream) -> StremioStream {
        let quality = s.quality.flatMap(qualityLabel)
        let size = s.size.flatMap(sizeBytes)
        var title = s.title.flatMap { $0 == s.name ? nil : $0 }
        // The size as a line of its own when the text doesn't say it, so it is shown with the stream.
        if let bytes = size, let text = s.size?.trimmingCharacters(in: .whitespaces) {
            let shown = [s.name, title].compactMap(\.self).contains { line in
                line.split(whereSeparator: \.isNewline).contains { sizeBytes(String($0)) != nil }
                    || line.range(
                        of: #"\d[\d.,]*\s?(GB|MB|GiB|MiB|TB)"#,
                        options: [.regularExpression, .caseInsensitive]
                    )
                    != nil
            }
            if !shown {
                let line = Int64(text) != nil ? String(format: "%.2f GB", Double(bytes) / pow(1024, 3)) : text
                title = title.map { "\($0)\n\(line)" } ?? line
            }
        }
        var extra: [String] = []
        if let quality {
            extra.append(quality)
        }
        if let seeders = s.seeders {
            extra.append("👤 \(seeders)")
        }
        return StremioStream(
            url: s.url,
            infoHash: s.infoHash,
            fileIdx: s.fileIdx,
            sources: s.sources,
            name: s.name,
            title: title,
            // Read for the quality and seeders; the picker shows the title.
            description: extra.isEmpty ? nil : extra.joined(separator: " "),
            headers: s.headers,
            filename: s.filename,
            videoSize: size,
            subtitles: s.subtitles
        )
    }

    /// One provider's streams in the stream list: grouped under the provider's name like an add-on's.
    public static func result(_ streams: [NuvioStream], providerName: String) -> StremioStreamResult {
        StremioStreams.map(streams.map(stremioStream), addonName: providerName)
    }

    // MARK: Reading

    /// Text; "[object …" strings are a provider bug and read as missing.
    static func text(_ obj: [String: Any], _ key: String) -> String? {
        switch obj[key] {
        case let value as String:
            let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
            return trimmed.isEmpty || trimmed.contains("[object") ? nil : trimmed
        case let value as NSNumber where !StremioJSON.isBool(value):
            return value.stringValue
        default:
            return nil
        }
    }

    static func stringMap(_ value: Any?) -> [String: String] {
        guard let map = value as? [String: Any] else { return [:] }
        var out: [String: String] = [:]
        for (key, raw) in map {
            let value: String
            switch raw {
            case let text as String: value = text
            case let number as NSNumber: value = StremioJSON.isBool(number)
                ? (number.boolValue ? "true" : "false") : number.stringValue
            default: continue
            }
            let name = key.trimmingCharacters(in: .whitespaces)
            guard !name.isEmpty, name.lowercased() != "range",
                  !value.trimmingCharacters(in: .whitespaces).isEmpty,
                  !value.contains(where: \.isNewline) else { continue }
            out[name] = value
        }
        return out
    }

    static func isHTTP(_ url: String) -> Bool {
        let lower = url.trimmingCharacters(in: .whitespaces).lowercased()
        return lower.hasPrefix("https://") || lower.hasPrefix("http://")
    }
}

public enum NuvioStreamsError: Error, Sendable, LocalizedError {
    case notAList

    public var errorDescription: String? {
        "The provider returned unexpected data"
    }
}
