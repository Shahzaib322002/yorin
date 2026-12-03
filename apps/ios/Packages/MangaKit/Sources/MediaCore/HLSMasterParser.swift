// "Master playlist" is the HLS spec term (RFC 8216) and the name both apps share.
// swiftlint:disable inclusive_language

import Foundation

public struct HLSVariant: Sendable, Hashable {
    public var url: String
    public var bandwidth: Int
    public var averageBandwidth: Int?
    public var width: Int?
    public var height: Int?
    public var codecs: String?
    public var frameRate: Double?
    public var audioGroup: String?
    public var subtitleGroup: String?

    /// "1080p" from the resolution, else the bandwidth in kbps ("800 kbps").
    public var qualityLabel: String {
        if let height {
            return "\(height)p"
        }
        return "\(Int((Double(bandwidth) / 1000).rounded())) kbps"
    }
}

/// An `EXT-X-MEDIA` audio or subtitle rendition.
public struct HLSRendition: Sendable, Hashable {
    public var groupId: String
    public var name: String
    public var language: String?
    public var url: String?
    public var isDefault: Bool
    public var autoselect: Bool
    /// Leading channel count of `CHANNELS` ("6" or "16/JOC" → 6). Audio only.
    public var channels: Int?
}

public struct HLSMaster: Sendable, Hashable {
    /// False for a media playlist (no `EXT-X-STREAM-INF`); everything else is then empty.
    public var isMaster: Bool
    public var variants: [HLSVariant]
    public var audio: [HLSRendition]
    public var subtitles: [HLSRendition]
}

/// Reads an HLS master (multivariant) playlist: variants with their bandwidth, resolution and codecs, and the audio
/// and subtitle renditions. URIs are resolved against the playlist URL. I-frame playlists and closed captions are
/// ignored.
public enum HLSMasterParser {
    public static func parse(_ text: String, baseURL: String) -> HLSMaster {
        var variants: [HLSVariant] = []
        var audio: [HLSRendition] = []
        var subtitles: [HLSRendition] = []
        var pending: [String: String]?
        let lines = text.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
            .split(separator: "\n").map { $0.trimmingCharacters(in: .whitespaces) }
        for line in lines where !line.isEmpty {
            if line.hasPrefix("#EXT-X-STREAM-INF:") {
                pending = attributes(String(line.dropFirst("#EXT-X-STREAM-INF:".count)))
            } else if line.hasPrefix("#EXT-X-MEDIA:") {
                let attrs = attributes(String(line.dropFirst("#EXT-X-MEDIA:".count)))
                switch attrs["TYPE"]?.uppercased() {
                case "AUDIO": audio.append(rendition(attrs, isAudio: true, baseURL: baseURL))
                case "SUBTITLES": subtitles.append(rendition(attrs, isAudio: false, baseURL: baseURL))
                default: break
                }
            } else if !line.hasPrefix("#"), let attrs = pending {
                pending = nil
                variants.append(variant(attrs, uri: line, baseURL: baseURL))
            }
        }
        let isMaster = !variants.isEmpty
        return HLSMaster(
            isMaster: isMaster,
            variants: variants,
            audio: isMaster ? audio : [],
            subtitles: isMaster ? subtitles : []
        )
    }

    private static func rendition(_ attrs: [String: String], isAudio: Bool, baseURL: String) -> HLSRendition {
        HLSRendition(
            groupId: attrs["GROUP-ID"] ?? "",
            name: attrs["NAME"] ?? "",
            language: attrs["LANGUAGE"],
            url: attrs["URI"].map { resolve($0, against: baseURL) },
            isDefault: attrs["DEFAULT"]?.uppercased() == "YES",
            autoselect: attrs["AUTOSELECT"]?.uppercased() == "YES",
            channels: isAudio ? attrs["CHANNELS"].flatMap(leadingInt) : nil
        )
    }

    private static func variant(_ attrs: [String: String], uri: String, baseURL: String) -> HLSVariant {
        let resolution = attrs["RESOLUTION"]?.lowercased().split(separator: "x").compactMap { Int($0) } ?? []
        let hasResolution = resolution.count == 2
        return HLSVariant(
            url: resolve(uri, against: baseURL),
            bandwidth: attrs["BANDWIDTH"].flatMap { Int($0) } ?? 0,
            averageBandwidth: attrs["AVERAGE-BANDWIDTH"].flatMap { Int($0) },
            width: hasResolution ? resolution[0] : nil,
            height: hasResolution ? resolution[1] : nil,
            codecs: attrs["CODECS"],
            frameRate: attrs["FRAME-RATE"].flatMap { Double($0) },
            audioGroup: attrs["AUDIO"],
            subtitleGroup: attrs["SUBTITLES"]
        )
    }

    /// `KEY=value,KEY="quoted, value"` → dictionary with quotes removed.
    static func attributes(_ list: String) -> [String: String] {
        var result: [String: String] = [:]
        var key = ""
        var value = ""
        var readingKey = true
        var quoted = false
        func commit() {
            let trimmedKey = key.trimmingCharacters(in: .whitespaces)
            if !trimmedKey.isEmpty {
                result[trimmedKey] = value
            }
            key = ""
            value = ""
            readingKey = true
        }
        for char in list {
            if readingKey {
                if char == "=" {
                    readingKey = false
                } else if char == "," {
                    commit()
                } else {
                    key.append(char)
                }
            } else if char == "\"" {
                quoted.toggle()
            } else if char == ",", !quoted {
                commit()
            } else {
                value.append(char)
            }
        }
        commit()
        return result
    }

    /// RFC 3986 reference resolution; the reference is returned unchanged when either side does not parse.
    public static func resolve(_ reference: String, against base: String) -> String {
        guard let baseURL = URL(string: base), let url = URL(string: reference, relativeTo: baseURL) else {
            return reference
        }
        return url.absoluteString
    }

    private static func leadingInt(_ text: String) -> Int? {
        Int(text.prefix(while: { $0.isASCII && $0.isNumber }))
    }
}

// swiftlint:enable inclusive_language
