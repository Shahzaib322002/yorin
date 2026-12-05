import Foundation

/// Subtitle files the viewer loads during playback ("Load subtitle file…", like Stremio): which files are accepted,
/// the track's label, the one file taken from a zip, and MicroDVD `.sub` text turned into cues.
public enum SubtitleFiles {
    /// Extensions the picker accepts; `zip` must hold one of the others.
    public static let extensions = ["srt", "ass", "ssa", "vtt", "sub", "zip"]

    public static func isSupported(_ fileName: String) -> Bool {
        extensions.contains(fileExtension(fileName))
    }

    public static func fileExtension(_ fileName: String) -> String {
        (fileName as NSString).pathExtension.lowercased()
    }

    /// "Custom · Movie.en.srt".
    public static func label(fileName: String) -> String {
        "Custom · \(fileName)"
    }

    public static func isCustom(label: String) -> Bool {
        label.hasPrefix("Custom · ")
    }

    /// The format a loaded file is shown as: `ass` for ASS/SSA, `vtt`, else `srt` (MicroDVD becomes SRT cues).
    public static func format(fileName: String) -> String {
        switch fileExtension(fileName) {
        case "ass", "ssa": "ass"
        case "vtt": "vtt"
        default: "srt"
        }
    }

    /// The subtitle inside a zip, from its entry paths: the first SRT, then ASS/SSA, VTT, SUB; folders and macOS
    /// resource forks skipped. nil when the zip has none.
    public static func entryInZip(_ paths: [String]) -> String? {
        let files = paths.filter { !$0.hasSuffix("/") && !$0.hasPrefix("__MACOSX/") }
            .sorted { $0.localizedStandardCompare($1) == .orderedAscending }
        for ext in ["srt", "ass", "ssa", "vtt", "sub"] {
            if let path = files.first(where: { fileExtension($0) == ext }) {
                return path
            }
        }
        return nil
    }

    /// The language a file name hints at (`Movie.en.srt`, `Show_S01E02_ger.ass`): a 2- or 3-letter part before the
    /// extension that is a known language code.
    public static func language(fileName: String) -> String? {
        let base = (fileName as NSString).deletingPathExtension
        let parts = base.split(whereSeparator: { $0 == "." || $0 == "_" || $0 == "-" || $0 == " " })
        guard parts.count > 1, let last = parts.last.map({ String($0).lowercased() }),
              (2 ... 3).contains(last.count), last.allSatisfy(\.isLetter) else { return nil }
        let name = MediaLanguage.displayName(last)
        return name.uppercased() == last.uppercased() ? nil : last
    }

    // MARK: MicroDVD

    /// MicroDVD lines: `{start}{end}Text|Second line` in frames.
    public static func isMicroDVD(_ text: String) -> Bool {
        let first = text.split(whereSeparator: \.isNewline).first { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
        guard let first else { return false }
        return first.trimmingCharacters(in: .whitespaces).range(of: #"^\{\d+\}\{\d*\}"#, options: .regularExpression)
            != nil
    }

    /// Cues from MicroDVD text. A first line `{1}{1}23.976` gives the frame rate; otherwise `fps` (23.976).
    public static func parseMicroDVD(_ text: String, fps defaultFPS: Double = 23.976) -> [SubtitleCue] {
        var fps = defaultFPS
        var cues: [SubtitleCue] = []
        let pattern = #"^\{(\d+)\}\{(\d*)\}(.*)$"#
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return [] }
        for (index, raw) in text.split(whereSeparator: \.isNewline).enumerated() {
            let line = raw.trimmingCharacters(in: .whitespaces)
            let range = NSRange(line.startIndex..., in: line)
            guard let match = regex.firstMatch(in: line, range: range),
                  let startRange = Range(match.range(at: 1), in: line),
                  let endRange = Range(match.range(at: 2), in: line),
                  let bodyRange = Range(match.range(at: 3), in: line),
                  let start = Double(line[startRange]) else { continue }
            let body = String(line[bodyRange])
            if index == 0, let rate = Double(body.trimmingCharacters(in: .whitespaces)), rate > 1, rate < 200 {
                fps = rate
                continue
            }
            let end = Double(line[endRange]) ?? start + fps * 3
            let cleaned = body
                .replacingOccurrences(of: #"\{[^}]*\}"#, with: "", options: .regularExpression)
                .split(separator: "|")
                .map { $0.hasPrefix("/") ? $0.dropFirst() : $0 }
                .map { $0.trimmingCharacters(in: .whitespaces) }
                .joined(separator: "\n")
            guard !cleaned.isEmpty else { continue }
            cues.append(SubtitleCue(
                startMs: Int64((start / fps * 1000).rounded()),
                endMs: Int64((end / fps * 1000).rounded()),
                text: cleaned
            ))
        }
        return cues
    }
}

/// The subtitle languages online results show (Settings › Watching › Subtitle languages), and their flags.
public enum SubtitleLanguages {
    /// The starting list: the device's languages (primary subtag) then English, without repeats.
    public static func defaults(preferred: [String]) -> [String] {
        var result: [String] = []
        for code in preferred + ["en"] {
            let primary = code.lowercased().replacingOccurrences(of: "_", with: "-")
            let short = primary.hasPrefix("pt-br") ? "pt-br" : primary.hasPrefix("es-419") ? "es-419"
                : String(primary.split(separator: "-").first ?? "")
            guard !short.isEmpty, !result.contains(where: { MediaLanguage.matches($0, short) }) else { continue }
            result.append(short)
        }
        return result
    }

    /// The refs in a wanted language; all of them when `showAll` or nothing is wanted. Refs without a language stay.
    public static func filter(_ refs: [SubtitleRef], languages: [String], showAll: Bool) -> [SubtitleRef] {
        guard !showAll, !languages.isEmpty else { return refs }
        return refs.filter { ref in
            guard let lang = ref.lang, !lang.isEmpty else { return true }
            return languages.contains { MediaLanguage.matches($0, lang) }
        }
    }

    /// What the player's subtitle panel lists of `refs` (`docs/subtitle-languages.md`): tracks in a wanted language
    /// (all of them until the list is `chosen`, or with `showAll`), the selected one always, and tracks with no known
    /// language apart under Other. `hidden` counts the ones left out.
    public struct Shown: Equatable, Sendable {
        public var known: [SubtitleRef]
        public var other: [SubtitleRef]
        public var hidden: Int

        public var all: [SubtitleRef] {
            known + other
        }
    }

    public static func shown(
        _ refs: [SubtitleRef],
        languages: [String],
        chosen: Bool,
        showAll: Bool,
        selected: SubtitleRef?
    ) -> Shown {
        var result = Shown(known: [], other: [], hidden: 0)
        let filters = chosen && !showAll && !languages.isEmpty
        for ref in refs {
            // A track without a code may still be named after its language ("English").
            let lang = MediaLanguage.isKnown(ref.lang) ? ref.lang : MediaLanguage.isKnown(ref.label) ? ref.label : nil
            if lang == nil {
                result.other.append(ref)
            } else if !filters || ref == selected || languages.contains(where: { MediaLanguage.matches($0, lang) }) {
                result.known.append(ref)
            } else {
                result.hidden += 1
            }
        }
        return result
    }

    /// A flag emoji for a language code (the country it is most spoken in), nil when there's no sensible one.
    public static func flag(_ code: String?) -> String? {
        guard let code else { return nil }
        let normalized = code.lowercased().replacingOccurrences(of: "_", with: "-")
        let region: String? = if let direct = regions[normalized] {
            direct
        } else if let primary = normalized.split(separator: "-").first {
            regions[String(primary)] ?? englishName(String(primary)).flatMap { regionsByName[$0] }
        } else {
            nil
        }
        guard let region, region.count == 2 else { return nil }
        let base: UInt32 = 0x1F1E6
        var flag = ""
        for scalar in region.uppercased().unicodeScalars {
            guard let symbol = Unicode.Scalar(base + scalar.value - 65) else { return nil }
            flag.unicodeScalars.append(symbol)
        }
        return flag
    }

    private static func englishName(_ code: String) -> String? {
        let name = MediaLanguage.displayName(code)
        return name.uppercased() == code.uppercased() ? nil : name
    }

    private static let regions: [String: String] = [
        "en": "GB", "es": "ES", "es-419": "MX", "es-mx": "MX", "pt": "PT", "pt-br": "BR", "pb": "BR", "pob": "BR",
        "fr": "FR", "de": "DE", "it": "IT", "ru": "RU", "ar": "SA", "tr": "TR", "pl": "PL", "id": "ID", "vi": "VN",
        "th": "TH", "ja": "JP", "ko": "KR", "zh": "CN", "zh-tw": "TW", "zh-hk": "HK", "nl": "NL", "sv": "SE",
        "cs": "CZ", "hu": "HU", "ro": "RO", "el": "GR", "he": "IL", "hi": "IN", "uk": "UA", "et": "EE", "fi": "FI",
        "da": "DK", "no": "NO", "nb": "NO", "bg": "BG", "hr": "HR", "sr": "RS", "sk": "SK", "sl": "SI", "lt": "LT",
        "lv": "LV", "ms": "MY", "fa": "IR", "bn": "BD", "ta": "IN", "te": "IN", "ur": "PK", "ka": "GE", "is": "IS",
        "sq": "AL", "mk": "MK", "bs": "BA", "hy": "AM", "az": "AZ", "kk": "KZ", "tl": "PH", "fil": "PH", "ca": "ES",
        "eu": "ES", "gl": "ES",
    ]

    /// Three-letter codes resolve through the English name ("ger" → German → DE).
    private static let regionsByName: [String: String] = {
        var map: [String: String] = [:]
        for (code, region) in regions where code.count == 2 {
            map[MediaLanguage.displayName(code)] = map[MediaLanguage.displayName(code)] ?? region
        }
        return map
    }()
}
