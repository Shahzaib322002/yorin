// "Master playlist" is the HLS spec term (RFC 8216) and the name both apps share.
// swiftlint:disable inclusive_language

import Foundation

/// Why an HLS stream can't be saved for offline use.
public enum HLSDownloadError: Error, Equatable, Sendable {
    /// SAMPLE-AES, FairPlay or another key system: never downloaded.
    case protected
    /// No `#EXT-X-ENDLIST`: a live stream has no end to save.
    case live
    /// No segments at all.
    case empty

    public var message: String {
        switch self {
        case .protected: "This stream is protected and can't be downloaded."
        case .live: "Live streams can't be downloaded."
        case .empty: "The stream has nothing to download."
        }
    }
}

/// One file of a download: where it comes from and where it goes, relative to the episode's folder.
public struct DownloadResource: Sendable, Hashable, Codable {
    public var url: String
    public var path: String

    public init(url: String, path: String) {
        self.url = url
        self.path = path
    }
}

/// A media playlist rewritten to local files, with the files it needs.
public struct LocalizedPlaylist: Sendable, Equatable {
    public var text: String
    public var resources: [DownloadResource]
}

/// How an HLS stream is saved: one video variant (the one closest to the download quality), every audio and
/// subtitle rendition that variant uses, and each media playlist rewritten to relative local file names. Keys
/// (`AES-128`, a clear key the player already fetches) and init segments are saved too; anything that needs a key
/// system is refused.
public enum HLSDownloadPlan {
    /// The variant closest to `quality` (the taller on a tie); `nil` ("Best available") takes the tallest. Variants
    /// without a resolution come after those with one; among those, the highest bandwidth wins.
    public static func variant(_ master: HLSMaster, quality: Int?) -> HLSVariant? {
        master.variants.min { lhs, rhs in
            key(lhs, quality: quality).lexicographicallyPrecedes(key(rhs, quality: quality))
        }
    }

    private static func key(_ variant: HLSVariant, quality: Int?) -> [Int] {
        guard let height = variant.height else { return [1, 0, 0, -variant.bandwidth] }
        let distance = quality.map { abs(height - $0) } ?? 0
        return [0, distance, -height, -variant.bandwidth]
    }

    /// The renditions `variant` refers to, audio first, each with the folder its files go in.
    public static func renditions(
        _ master: HLSMaster,
        for variant: HLSVariant
    ) -> [(rendition: HLSRendition, folder: String)] {
        let audio = master.audio.filter { $0.groupId == variant.audioGroup && $0.url != nil }
        let subtitles = master.subtitles.filter { $0.groupId == variant.subtitleGroup && $0.url != nil }
        return audio.enumerated().map { ($0.element, "a\($0.offset)") }
            + subtitles.enumerated().map { ($0.element, "s\($0.offset)") }
    }

    /// The local master playlist: the kept variant pointing at `v/index.m3u8` and its renditions at
    /// `<folder>/index.m3u8`. Session keys other than `AES-128` mean a protected stream.
    public static func localMaster(
        _ text: String,
        baseURL: String,
        variant: HLSVariant,
        renditions: [(rendition: HLSRendition, folder: String)]
    ) throws -> String {
        let lines = normalizedLines(text)
        for line in lines where line.hasPrefix("#EXT-X-SESSION-KEY:") {
            try checkKey(HLSMasterParser.attributes(String(line.dropFirst("#EXT-X-SESSION-KEY:".count))))
        }
        var out = ["#EXTM3U"]
        for line in lines where line.hasPrefix("#EXT-X-VERSION:") || line == "#EXT-X-INDEPENDENT-SEGMENTS" {
            out.append(line)
        }
        for (rendition, folder) in renditions {
            guard let source = lines.first(where: { line in
                guard line.hasPrefix("#EXT-X-MEDIA:") else { return false }
                let attrs = HLSMasterParser.attributes(String(line.dropFirst("#EXT-X-MEDIA:".count)))
                return attrs["GROUP-ID"] == rendition.groupId && attrs["NAME"] == rendition.name
            }) else { continue }
            out.append(replacingURI(in: source, with: "\(folder)/index.m3u8"))
        }
        var pending: String?
        for line in lines {
            if line.hasPrefix("#EXT-X-STREAM-INF:") {
                pending = line
            } else if !line.hasPrefix("#"), let info = pending {
                pending = nil
                if HLSMasterParser.resolve(line, against: baseURL) == variant.url {
                    out.append(info)
                    out.append("v/index.m3u8")
                    break
                }
            }
        }
        if !out.contains("v/index.m3u8") {
            out.append("#EXT-X-STREAM-INF:BANDWIDTH=\(max(variant.bandwidth, 1))")
            out.append("v/index.m3u8")
        }
        return out.joined(separator: "\n") + "\n"
    }

    /// Rewrites a media playlist so every segment, key and init segment points at a file in `folder`
    /// (`<folder>/<n>.<ext>`). A URL that repeats (byte ranges of one file) is saved once.
    public static func localize(_ text: String, baseURL: String, folder: String) throws -> LocalizedPlaylist {
        let lines = normalizedLines(text)
        guard lines.contains("#EXT-X-ENDLIST") else { throw HLSDownloadError.live }
        var resources: [DownloadResource] = []
        var byURL: [String: String] = [:]
        var segments = 0
        func local(_ reference: String) -> String {
            let absolute = HLSMasterParser.resolve(reference, against: baseURL)
            if let existing = byURL[absolute] {
                return existing
            }
            let name = "\(resources.count).\(fileExtension(absolute))"
            let path = folder.isEmpty ? name : "\(folder)/\(name)"
            byURL[absolute] = name
            resources.append(DownloadResource(url: absolute, path: path))
            return name
        }
        var out: [String] = []
        for line in lines {
            if line.hasPrefix("#EXT-X-KEY:") {
                let attrs = HLSMasterParser.attributes(String(line.dropFirst("#EXT-X-KEY:".count)))
                try checkKey(attrs)
                if let uri = attrs["URI"], attrs["METHOD"]?.uppercased() != "NONE" {
                    out.append(replacingURI(in: line, with: local(uri)))
                } else {
                    out.append(line)
                }
            } else if line.hasPrefix("#EXT-X-MAP:") {
                let attrs = HLSMasterParser.attributes(String(line.dropFirst("#EXT-X-MAP:".count)))
                out.append(attrs["URI"].map { replacingURI(in: line, with: local($0)) } ?? line)
            } else if line.hasPrefix("#") {
                out.append(line)
            } else {
                segments += 1
                out.append(local(line))
            }
        }
        guard segments > 0 else { throw HLSDownloadError.empty }
        return LocalizedPlaylist(text: out.joined(separator: "\n") + "\n", resources: resources)
    }

    /// Clear keys only: `NONE` and `AES-128` with the identity key format.
    static func checkKey(_ attrs: [String: String]) throws {
        let method = attrs["METHOD"]?.uppercased() ?? "NONE"
        guard method == "NONE" || method == "AES-128" else { throw HLSDownloadError.protected }
        if let format = attrs["KEYFORMAT"], format.lowercased() != "identity" {
            throw HLSDownloadError.protected
        }
        if let uri = attrs["URI"]?.lowercased(), uri.hasPrefix("skd:") {
            throw HLSDownloadError.protected
        }
    }

    static func normalizedLines(_ text: String) -> [String] {
        text.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
            .split(separator: "\n").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
    }

    static func replacingURI(in line: String, with uri: String) -> String {
        guard let start = line.range(of: "URI=\""),
              let end = line[start.upperBound...].firstIndex(of: "\"") else { return line }
        return line[..<start.upperBound] + uri + line[end...]
    }

    /// The URL path's extension (`ts`, `m4s`, `key` …), `bin` when it has none or an odd one.
    static func fileExtension(_ url: String) -> String {
        let path = StreamContainer.urlPath(url)
        let last = path.split(separator: "/").last.map(String.init) ?? ""
        guard let dot = last.lastIndex(of: ".") else { return "bin" }
        let ext = last[last.index(after: dot)...].lowercased()
        let valid = !ext.isEmpty && ext.count <= 5 && ext.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber) }
        return valid ? ext : "bin"
    }
}

// swiftlint:enable inclusive_language
