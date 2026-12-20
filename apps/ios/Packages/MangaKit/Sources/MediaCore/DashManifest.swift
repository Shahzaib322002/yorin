import Foundation
// swiftlint:disable inclusive_language function_body_length cyclomatic_complexity nesting

/// A static DASH manifest (`.mpd`) turned into HLS, because neither AVPlayer nor the bundled FFmpeg opens DASH.
///
/// Only what fragmented-MP4 sources use is read: one period, `SegmentTemplate` (with a `SegmentTimeline` or a fixed
/// `duration`), `BaseURL` at any level. The result is a master playlist (one variant per video representation, the
/// audio representations as renditions) and one media playlist per representation, with `EXT-X-MAP` for the init
/// segment. Live manifests and `SegmentBase`/`SegmentList` manifests return nil.
public enum DashManifest {
    public static func isManifest(_ data: Data) -> Bool {
        let head = String(bytes: data.prefix(512), encoding: .utf8) ?? ""
        return head.contains("<MPD") || (head.contains("<?xml") && head.contains("urn:mpeg:dash"))
    }

    /// The master playlist; `variant` gives the URL a representation's media playlist is fetched from.
    public static func master(_ data: Data, url: URL, variant: (String) -> URL) -> String? {
        guard let reps = representations(data, url: url),
              reps.contains(where: { $0.kind == .video }) else { return nil }
        let audio = reps.filter { $0.kind == .audio }
        var lines = ["#EXTM3U", "#EXT-X-VERSION:7", "#EXT-X-INDEPENDENT-SEGMENTS"]
        for (index, rep) in audio.enumerated() {
            let name = rep.lang ?? "Audio \(index + 1)"
            var line = "#EXT-X-MEDIA:TYPE=AUDIO,GROUP-ID=\"aud\",NAME=\"\(name)\",DEFAULT=\(index == 0 ? "YES" : "NO")"
            line += ",AUTOSELECT=YES"
            if let lang = rep.lang {
                line += ",LANGUAGE=\"\(lang)\""
            }
            lines.append(line + ",URI=\"\(variant(rep.id).absoluteString)\"")
        }
        for rep in reps where rep.kind == .video {
            var line = "#EXT-X-STREAM-INF:BANDWIDTH=\(rep.bandwidth + (audio.first?.bandwidth ?? 0))"
            if let width = rep.width, let height = rep.height {
                line += ",RESOLUTION=\(width)x\(height)"
            }
            let codecs = [rep.codecs, audio.first?.codecs].compactMap(\.self).joined(separator: ",")
            if !codecs.isEmpty {
                line += ",CODECS=\"\(codecs)\""
            }
            if !audio.isEmpty {
                line += ",AUDIO=\"aud\""
            }
            lines.append(line)
            lines.append(variant(rep.id).absoluteString)
        }
        return lines.joined(separator: "\n") + "\n"
    }

    /// The media playlist of one representation.
    public static func mediaPlaylist(_ data: Data, url: URL, representation id: String) -> String? {
        guard let rep = representations(data, url: url)?.first(where: { $0.id == id }), !rep.segments.isEmpty
        else { return nil }
        let target = Int(rep.segments.map(\.duration).max()?.rounded(.up) ?? 1)
        var lines = [
            "#EXTM3U", "#EXT-X-VERSION:7", "#EXT-X-TARGETDURATION:\(max(target, 1))",
            "#EXT-X-MEDIA-SEQUENCE:0", "#EXT-X-PLAYLIST-TYPE:VOD", "#EXT-X-INDEPENDENT-SEGMENTS",
        ]
        if let initial = rep.initialization {
            lines.append("#EXT-X-MAP:URI=\"\(initial)\"")
        }
        for segment in rep.segments {
            lines.append("#EXTINF:\(String(format: "%.5f", segment.duration)),")
            lines.append(segment.url)
        }
        lines.append("#EXT-X-ENDLIST")
        return lines.joined(separator: "\n") + "\n"
    }

    // MARK: Parsing

    struct Segment {
        var url: String
        var duration: Double
    }

    struct Representation {
        enum Kind { case video, audio }

        var id: String
        var kind: Kind
        var bandwidth: Int
        var width: Int?
        var height: Int?
        var codecs: String?
        var lang: String?
        var initialization: String?
        var segments: [Segment]
    }

    final class Node {
        let name: String
        let attributes: [String: String]
        var children: [Node] = []
        var text = ""

        init(name: String, attributes: [String: String]) {
            self.name = name
            self.attributes = attributes
        }
    }

    final class TreeBuilder: NSObject, XMLParserDelegate {
        var root: Node?
        private var stack: [Node] = []

        func parser(
            _: XMLParser,
            didStartElement name: String,
            namespaceURI _: String?,
            qualifiedName _: String?,
            attributes: [String: String]
        ) {
            let node = Node(name: name, attributes: attributes)
            stack.last?.children.append(node)
            if root == nil {
                root = node
            }
            stack.append(node)
        }

        func parser(_: XMLParser, foundCharacters string: String) {
            stack.last?.text += string
        }

        func parser(_: XMLParser, didEndElement _: String, namespaceURI _: String?, qualifiedName _: String?) {
            _ = stack.popLast()
        }
    }

    static func representations(_ data: Data, url: URL) -> [Representation]? {
        let builder = TreeBuilder()
        let parser = XMLParser(data: data)
        parser.delegate = builder
        guard parser.parse(), let mpd = builder.root, mpd.name == "MPD" else { return nil }
        if let type = mpd.attributes["type"], type != "static" {
            return nil
        }
        guard let period = mpd.children.first(where: { $0.name == "Period" }) else { return nil }
        let total = duration(period.attributes["duration"]) ?? duration(mpd.attributes["mediaPresentationDuration"])
        var base = url.absoluteString
        base = baseURL([mpd, period], from: base)
        var result: [Representation] = []
        for set in period.children where set.name == "AdaptationSet" {
            let setBase = baseURL([set], from: base)
            for rep in set.children where rep.name == "Representation" {
                guard let built = build(rep, in: set, base: baseURL([rep], from: setBase), total: total)
                else { continue }
                result.append(built)
            }
        }
        return result.isEmpty ? nil : result
    }

    private static func build(_ rep: Node, in set: Node, base: String, total: Double?) -> Representation? {
        func attr(_ key: String) -> String? {
            rep.attributes[key] ?? set.attributes[key]
        }
        let mime = attr("mimeType") ?? set.attributes["contentType"] ?? ""
        let kind: Representation.Kind
        if mime.hasPrefix("video") || set.attributes["contentType"] == "video" {
            kind = .video
        } else if mime.hasPrefix("audio") || set.attributes["contentType"] == "audio" {
            kind = .audio
        } else {
            return nil
        }
        guard let id = rep.attributes["id"],
              let template = rep.children.first(where: { $0.name == "SegmentTemplate" })
              ?? set.children.first(where: { $0.name == "SegmentTemplate" })
        else { return nil }
        let bandwidth = Int(rep.attributes["bandwidth"] ?? "") ?? 0
        let fill: (String, Int?, Int?) -> String = { pattern, number, time in
            substitute(pattern, id: id, bandwidth: bandwidth, number: number, time: time)
        }
        let scale = Double(template.attributes["timescale"] ?? "") ?? 1
        guard scale > 0, let media = template.attributes["media"] else { return nil }
        let start = Int(template.attributes["startNumber"] ?? "") ?? 1
        var times: [(time: Int, duration: Int)] = []
        if let timeline = template.children.first(where: { $0.name == "SegmentTimeline" }) {
            var cursor = 0
            for entry in timeline.children where entry.name == "S" {
                guard let length = Int(entry.attributes["d"] ?? ""), length > 0 else { return nil }
                cursor = Int(entry.attributes["t"] ?? "") ?? cursor
                var repeats = Int(entry.attributes["r"] ?? "") ?? 0
                if repeats < 0, let total {
                    repeats = max(0, Int((total * scale - Double(cursor)) / Double(length)) - 1)
                }
                for _ in 0 ... max(repeats, 0) {
                    times.append((cursor, length))
                    cursor += length
                }
            }
        } else if let length = Int(template.attributes["duration"] ?? ""), length > 0, let total {
            let count = Int((total * scale / Double(length)).rounded(.up))
            times = (0 ..< count).map { ($0 * length, length) }
        } else {
            return nil
        }
        let segments = times.enumerated().map { index, entry in
            Segment(
                url: HLSMasterParser.resolve(fill(media, start + index, entry.time), against: base),
                duration: Double(entry.duration) / scale
            )
        }
        let initial = template.attributes["initialization"].map {
            HLSMasterParser.resolve(fill($0, nil, nil), against: base)
        }
        return Representation(
            id: id,
            kind: kind,
            bandwidth: bandwidth,
            width: Int(rep.attributes["width"] ?? ""),
            height: Int(rep.attributes["height"] ?? ""),
            codecs: attr("codecs"),
            lang: set.attributes["lang"],
            initialization: initial,
            segments: segments
        )
    }

    private static func baseURL(_ nodes: [Node], from base: String) -> String {
        var current = base
        for node in nodes {
            if let text = node.children.first(where: { $0.name == "BaseURL" })?.text
                .trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty {
                current = HLSMasterParser.resolve(text, against: current)
            }
        }
        return current
    }

    /// `$RepresentationID$`, `$Bandwidth$`, `$Number$` and `$Time$`, each with an optional `%0Nd`; `$$` is a dollar.
    static func substitute(_ pattern: String, id: String, bandwidth: Int, number: Int?, time: Int?) -> String {
        var output = ""
        let parts = pattern.components(separatedBy: "$")
        for (index, part) in parts.enumerated() {
            guard index % 2 == 1 else {
                output += part
                continue
            }
            if part.isEmpty {
                output += "$"
                continue
            }
            let name = part.components(separatedBy: "%").first ?? part
            let width = part.contains("%0") ? Int(part.dropFirst(name.count + 2).dropLast()) ?? 0 : 0
            let value: String? = switch name {
            case "RepresentationID": id
            case "Bandwidth": String(bandwidth)
            case "Number": number.map(String.init)
            case "Time": time.map(String.init)
            default: nil
            }
            guard let value else {
                output += "$\(part)$"
                continue
            }
            output += String(repeating: "0", count: max(0, width - value.count)) + value
        }
        return output
    }

    /// An ISO 8601 duration such as `PT23M40.0S`, in seconds.
    static func duration(_ text: String?) -> Double? {
        guard var rest = text?.dropFirst(0), rest.hasPrefix("P") else { return nil }
        rest = rest.dropFirst()
        var seconds = 0.0
        var number = ""
        var inTime = false
        for character in rest {
            switch character {
            case "T": inTime = true
            case "0" ... "9", ".": number.append(character)
            default:
                guard let value = Double(number) else { return nil }
                number = ""
                switch (character, inTime) {
                case ("D", _): seconds += value * 86400
                case ("H", true): seconds += value * 3600
                case ("M", true): seconds += value * 60
                case ("S", true): seconds += value
                default: return nil
                }
            }
        }
        return seconds
    }
}
// swiftlint:enable inclusive_language function_body_length cyclomatic_complexity nesting
