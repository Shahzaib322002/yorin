import Foundation

public enum SubtitleFormat: String, Sendable, Codable {
    case srt
    case vtt
    case ass
}

/// One cue. `text` keeps only `<i>` and `<b>` markup, lines separated by `\n`. `top` is set by `{\an7-9}`,
/// legacy `{\a5-7}` or a WebVTT `line:` setting in the upper half.
public struct SubtitleCue: Sendable, Hashable {
    public var startMs: Int64
    public var endMs: Int64
    public var text: String
    public var top: Bool

    public init(startMs: Int64, endMs: Int64, text: String, top: Bool = false) {
        self.startMs = startMs
        self.endMs = endMs
        self.text = text
        self.top = top
    }
}

public struct SubtitleDocument: Sendable, Hashable {
    public var format: SubtitleFormat
    /// Sorted by start time; cues with equal starts keep file order.
    public var cues: [SubtitleCue]
}

/// SRT, WebVTT and ASS/SSA (basics) parsing. Cues without text are dropped.
public enum SubtitleParser {
    public static func parse(data: Data) -> SubtitleDocument {
        parse(text: SubtitleEncoding.decode(data))
    }

    public static func parse(text raw: String) -> SubtitleDocument {
        let text = normalizeNewlines(raw)
        // MicroDVD `.sub` (frame based) is read as SRT cues.
        if SubtitleFiles.isMicroDVD(text) {
            return SubtitleDocument(format: .srt, cues: sortStable(SubtitleFiles.parseMicroDVD(text)))
        }
        let format = detectFormat(text)
        let cues: [SubtitleCue] = switch format {
        case .ass: ASSParser.parse(text)
        case .srt, .vtt: parseBlocks(text, isVTT: format == .vtt)
        }
        return SubtitleDocument(format: format, cues: sortStable(cues))
    }

    public static func detectFormat(_ text: String) -> SubtitleFormat {
        let head = text.drop(while: { $0 == "\u{FEFF}" || $0.isWhitespace })
        if head.hasPrefix("WEBVTT") {
            return .vtt
        }
        let lower = text.lowercased()
        if lower.contains("[script info]") || lower.contains("[events]") {
            return .ass
        }
        return .srt
    }

    // MARK: - SRT / WebVTT

    private static func parseBlocks(_ text: String, isVTT: Bool) -> [SubtitleCue] {
        let offset = isVTT ? timestampMapOffset(text) : 0
        var cues: [SubtitleCue] = []
        var block: [Substring] = []
        func flush() {
            defer { block.removeAll() }
            guard let timing = block.firstIndex(where: { $0.contains("-->") }) else { return }
            if isVTT, let first = block.first,
               first.hasPrefix("NOTE") || first.hasPrefix("STYLE") || first.hasPrefix("REGION") {
                return
            }
            let parts = block[timing].components(separatedBy: "-->")
            guard parts.count >= 2, let start = parseTimestamp(parts[0].trimmingCharacters(in: .whitespaces))
            else { return }
            let right = parts[1].split(whereSeparator: { $0 == " " || $0 == "\t" })
            guard let endToken = right.first, let end = parseTimestamp(String(endToken)) else { return }
            let settings = right.dropFirst().map(String.init)
            let body = block[(timing + 1)...].joined(separator: "\n")
            let (cleaned, braceTop) = cleanMarkup(body)
            let top = isVTT ? (vttLineIsTop(settings) ?? braceTop) : braceTop
            guard !cleaned.isEmpty else { return }
            cues.append(SubtitleCue(startMs: start + offset, endMs: end + offset, text: cleaned, top: top))
        }
        for line in text.split(separator: "\n", omittingEmptySubsequences: false) {
            if line.allSatisfy(\.isWhitespace) {
                flush()
            } else {
                block.append(line)
            }
        }
        flush()
        return cues
    }

    /// `X-TIMESTAMP-MAP=MPEGTS:<90 kHz ticks>,LOCAL:<timestamp>` (either order) shifts every cue by
    /// `MPEGTS / 90 - LOCAL` milliseconds.
    static func timestampMapOffset(_ text: String) -> Int64 {
        guard let line = text.split(separator: "\n").first(where: { $0.hasPrefix("X-TIMESTAMP-MAP=") })
        else { return 0 }
        var mpegts: Int64 = 0
        var local: Int64 = 0
        for pair in line.dropFirst("X-TIMESTAMP-MAP=".count).split(separator: ",") {
            let trimmed = pair.trimmingCharacters(in: .whitespaces)
            if trimmed.hasPrefix("MPEGTS:") {
                mpegts = Int64(trimmed.dropFirst(7)) ?? 0
            } else if trimmed.hasPrefix("LOCAL:") {
                local = parseTimestamp(String(trimmed.dropFirst(6))) ?? 0
            }
        }
        return mpegts / 90 - local
    }

    /// `line:N` counts from the top when N ≥ 0; `line:P%` is top when P < 50.
    static func vttLineIsTop(_ settings: [String]) -> Bool? {
        guard let setting = settings.first(where: { $0.hasPrefix("line:") }) else { return nil }
        let value = setting.dropFirst(5).split(separator: ",").first.map(String.init) ?? ""
        if value.hasSuffix("%") {
            guard let percent = Double(value.dropLast()) else { return nil }
            return percent < 50
        }
        guard let line = Double(value) else { return nil }
        return line >= 0
    }

    /// `[[h:]m:]s[.,]fff` → milliseconds. The fraction is read as a decimal (`.5` is 500 ms, `.05` is 50 ms).
    static func parseTimestamp(_ raw: String) -> Int64? {
        let parts = raw.split(separator: ":", omittingEmptySubsequences: false)
        guard (2 ... 3).contains(parts.count) else { return nil }
        let secondsPart = parts[parts.count - 1]
        let secFrac = secondsPart.split(
            maxSplits: 1, omittingEmptySubsequences: false, whereSeparator: { $0 == "," || $0 == "." }
        )
        guard let seconds = digits(secFrac[0]) else { return nil }
        var millis: Int64 = 0
        if secFrac.count == 2 {
            let frac = String(secFrac[1].prefix(3)).padding(toLength: 3, withPad: "0", startingAt: 0)
            guard let value = digits(Substring(frac)) else { return nil }
            millis = value
        }
        guard let minutes = digits(parts[parts.count - 2]) else { return nil }
        var hours: Int64 = 0
        if parts.count == 3 {
            guard let value = digits(parts[0]) else { return nil }
            hours = value
        }
        return ((hours * 60 + minutes) * 60 + seconds) * 1000 + millis
    }

    private static func digits(_ text: Substring) -> Int64? {
        guard !text.isEmpty, text.allSatisfy(\.isASCII), text.allSatisfy(\.isNumber) else { return nil }
        return Int64(text)
    }

    /// Drops `{…}` override blocks (reading their alignment) and every HTML-ish tag except `<i>`/`<b>`, decodes
    /// the common entities, trims each line and drops empty ones.
    static func cleanMarkup(_ raw: String) -> (String, Bool) {
        var top = false
        var out = ""
        var index = raw.startIndex
        while index < raw.endIndex {
            let char = raw[index]
            if char == "{", let close = raw[index...].firstIndex(of: "}") {
                if let aligned = overrideAlignmentTop(raw[raw.index(after: index) ..< close]) {
                    top = aligned
                }
                index = raw.index(after: close)
            } else if char == "<", let close = raw[index...].firstIndex(of: ">") {
                out += keptTag(raw[raw.index(after: index) ..< close])
                index = raw.index(after: close)
            } else {
                out.append(char)
                index = raw.index(after: index)
            }
        }
        return (tidyLines(decodeEntities(out)), top)
    }

    private static func keptTag(_ body: Substring) -> String {
        let closing = body.hasPrefix("/")
        let name = body.dropFirst(closing ? 1 : 0)
            .prefix(while: { $0 != "." && $0 != " " && $0 != "\t" }).lowercased()
        guard name == "i" || name == "b" else { return "" }
        return closing ? "</\(name)>" : "<\(name)>"
    }

    private static func decodeEntities(_ text: String) -> String {
        guard text.contains("&") else { return text }
        return text
            .replacingOccurrences(of: "&lt;", with: "<")
            .replacingOccurrences(of: "&gt;", with: ">")
            .replacingOccurrences(of: "&quot;", with: "\"")
            .replacingOccurrences(of: "&apos;", with: "'")
            .replacingOccurrences(of: "&nbsp;", with: " ")
            .replacingOccurrences(of: "&lrm;", with: "")
            .replacingOccurrences(of: "&rlm;", with: "")
            .replacingOccurrences(of: "&amp;", with: "&")
    }

    /// Reads `\anN` (top for 7–9) and legacy SSA `\aN` (top for 5–7) inside one override block. The last one wins;
    /// nil when the block sets no alignment.
    static func overrideAlignmentTop(_ block: Substring) -> Bool? {
        var result: Bool?
        for tag in overrideTags(block) {
            if tag.name == "an", let value = tag.value {
                result = (7 ... 9).contains(value)
            }
            if tag.name == "a", let value = tag.value {
                result = (5 ... 7).contains(value)
            }
        }
        return result
    }

    /// `\name<digits>` pairs in an override block (`\an8` → ("an", 8), `\pos(…)` → ("pos", nil)).
    static func overrideTags(_ block: Substring) -> [(name: String, value: Int?)] {
        var tags: [(String, Int?)] = []
        var index = block.startIndex
        while let slash = block[index...].firstIndex(of: "\\") {
            var cursor = block.index(after: slash)
            let nameStart = cursor
            while cursor < block.endIndex, block[cursor].isASCII, block[cursor].isLetter {
                cursor = block.index(after: cursor)
            }
            let name = block[nameStart ..< cursor].lowercased()
            let digitStart = cursor
            while cursor < block.endIndex, block[cursor].isASCII, block[cursor].isNumber {
                cursor = block.index(after: cursor)
            }
            tags.append((name, Int(block[digitStart ..< cursor])))
            index = cursor
        }
        return tags
    }

    static func tidyLines(_ text: String) -> String {
        text.split(separator: "\n", omittingEmptySubsequences: false)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
            .joined(separator: "\n")
    }

    static func normalizeNewlines(_ text: String) -> String {
        var result = text.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
        if result.hasPrefix("\u{FEFF}") {
            result.removeFirst()
        }
        return result
    }

    static func sortStable(_ cues: [SubtitleCue]) -> [SubtitleCue] {
        cues.enumerated()
            .sorted { lhs, rhs in
                lhs.element.startMs != rhs.element.startMs
                    ? lhs.element.startMs < rhs.element.startMs
                    : lhs.offset < rhs.offset
            }
            .map(\.element)
    }
}

/// ASS/SSA `[Events]` reader: `Dialogue:` lines laid out by the section's `Format:` line.
enum ASSParser {
    private static let defaultFormat = [
        "layer", "start", "end", "style", "name", "marginl", "marginr", "marginv", "effect", "text",
    ]

    static func parse(_ text: String) -> [SubtitleCue] {
        var inEvents = false
        var format = defaultFormat
        var cues: [SubtitleCue] = []
        for rawLine in text.split(separator: "\n") {
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            if line.hasPrefix("[") {
                inEvents = line.lowercased() == "[events]"
                continue
            }
            guard inEvents, let colon = line.firstIndex(of: ":") else { continue }
            let key = line[..<colon].lowercased()
            let value = line[line.index(after: colon)...].drop(while: { $0 == " " })
            if key == "format" {
                format = value.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces).lowercased() }
            } else if key == "dialogue", let cue = dialogue(value, format: format) {
                cues.append(cue)
            }
        }
        return cues
    }

    private static func dialogue(_ value: Substring, format: [String]) -> SubtitleCue? {
        guard let startIndex = format.firstIndex(of: "start"), let endIndex = format.firstIndex(of: "end"),
              let textIndex = format.firstIndex(of: "text")
        else { return nil }
        let fields = value.split(separator: ",", maxSplits: format.count - 1, omittingEmptySubsequences: false)
        guard fields.count == format.count,
              let start = SubtitleParser.parseTimestamp(fields[startIndex].trimmingCharacters(in: .whitespaces)),
              let end = SubtitleParser.parseTimestamp(fields[endIndex].trimmingCharacters(in: .whitespaces))
        else { return nil }
        let (text, top) = cleanText(fields[textIndex])
        guard !text.isEmpty else { return nil }
        return SubtitleCue(startMs: start, endMs: end, text: text, top: top)
    }

    /// `\N` is a line break; `\n` and `\h` read as spaces. Override blocks are dropped after reading alignment and
    /// drawing mode (`\p1` … `\p0` text is vector drawing, not words).
    static func cleanText(_ raw: Substring) -> (String, Bool) {
        var out = ""
        var top = false
        var drawing = false
        var index = raw.startIndex
        while index < raw.endIndex {
            let char = raw[index]
            let next = raw.index(after: index)
            if char == "{", let close = raw[index...].firstIndex(of: "}") {
                let block = raw[next ..< close]
                if let aligned = SubtitleParser.overrideAlignmentTop(block) {
                    top = aligned
                }
                if let mode = SubtitleParser.overrideTags(block).last(where: { $0.name == "p" && $0.value != nil }) {
                    drawing = (mode.value ?? 0) > 0
                }
                index = raw.index(after: close)
            } else if char == "\\", next < raw.endIndex, "Nnh".contains(raw[next]) {
                if !drawing {
                    out += raw[next] == "N" ? "\n" : " "
                }
                index = raw.index(after: next)
            } else {
                if !drawing {
                    out.append(char)
                }
                index = next
            }
        }
        return (SubtitleParser.tidyLines(out), top)
    }
}
