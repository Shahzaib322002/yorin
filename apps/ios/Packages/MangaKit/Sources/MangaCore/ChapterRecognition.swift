import Foundation

/// Guesses a chapter number from its name. Port of J2K's `util/chapter/ChapterRecognition.kt`;
/// the regular expressions and their order are unchanged.
public enum ChapterRecognition {
    /// All cases with Ch.xx: "Mokushiroku Alice Vol.1 Ch. 4: Misrepresentation" → 4
    private static let basic = compile(#"(?<=ch\.) *([0-9]+)(\.[0-9]+)?(\.?[a-z]+)?"#)
    /// Only one number: "Bleach 567: Down With Snowwhite" → 567
    private static let occurrence = compile(#"([0-9]+)(\.[0-9]+)?(\.?[a-z]+)?"#)
    /// After removing the title: "Solanin 028 Vol. 2" → "028 Vol.2" → 28
    private static let withoutManga = compile(#"^([0-9]+)(\.[0-9]+)?(\.?[a-z]+)?"#)
    /// Tags to drop: "Prison School 12 v.1 vol004 version1243 volume64" → "Prison School 12"
    private static let unwanted = compile(#"(?<![a-z])(v|ver|vol|version|volume|season|s).?[0-9]+"#)
    /// Whitespace to drop: "One Piece 12 special" → "One Piece 12special"
    private static let unwantedWhiteSpace = compile(#"(\s)(extra|special|omake)"#)

    /// Compiles one of the patterns above; they are constants, so failure is a programming error.
    private static func compile(_ pattern: String) -> NSRegularExpression {
        do {
            return try NSRegularExpression(pattern: pattern)
        } catch {
            preconditionFailure("Invalid chapter regex \(pattern): \(error)")
        }
    }

    /// The chapter number for `name` in a manga called `mangaTitle`, or `current` when the source
    /// already gave one (anything above -1, or -2 which means "not a number" upstream).
    public static func parseChapterNumber(name chapterName: String, mangaTitle: String, current: Float = -1) -> Float {
        if current == -2 || current > -1 {
            return current
        }

        var name = chapterName.lowercased()
            .replacingOccurrences(of: ",", with: ".")
            .replacingOccurrences(of: "-", with: ".")

        for match in matches(unwantedWhiteSpace, in: name) {
            name = name.replacingOccurrences(of: match, with: match.trimmingCharacters(in: .whitespaces))
        }
        for match in matches(unwanted, in: name) {
            name = name.replacingOccurrences(of: match, with: "")
        }

        if let number = number(from: basic, in: name) {
            return number
        }

        let occurrences = occurrence.matches(in: name, range: NSRange(name.startIndex..., in: name))
        if occurrences.count == 1, let number = number(from: occurrences[0], in: name) {
            return number
        }

        let nameWithoutManga = name.replacingOccurrences(of: mangaTitle.lowercased(), with: "")
            .trimmingCharacters(in: .whitespaces)
        if let number = number(from: withoutManga, in: nameWithoutManga) {
            return number
        }
        if let number = number(from: occurrence, in: nameWithoutManga) {
            return number
        }
        return current
    }

    private static func matches(_ regex: NSRegularExpression, in text: String) -> [String] {
        regex.matches(in: text, range: NSRange(text.startIndex..., in: text)).compactMap { result in
            Range(result.range, in: text).map { String(text[$0]) }
        }
    }

    private static func number(from regex: NSRegularExpression, in text: String) -> Float? {
        regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)).flatMap { number(from: $0, in: text) }
    }

    private static func number(from match: NSTextCheckingResult, in text: String) -> Float? {
        func group(_ index: Int) -> String? {
            Range(match.range(at: index), in: text).map { String(text[$0]) }
        }
        guard let initial = group(1).flatMap(Float.init) else { return nil }
        return initial + decimal(group(2), alpha: group(3))
    }

    private static func decimal(_ decimal: String?, alpha: String?) -> Float {
        if let decimal, !decimal.isEmpty, let value = Float(decimal) {
            return value
        }
        guard let alpha, !alpha.isEmpty else { return 0 }
        if alpha.contains("extra") {
            return 0.99
        }
        if alpha.contains("omake") {
            return 0.98
        }
        if alpha.contains("special") {
            return 0.97
        }
        let letter = alpha.first == "." ? alpha.dropFirst().first : alpha.first
        guard let letter, let ascii = letter.asciiValue else { return 0 }
        // x.a → x.1, x.b → x.2, …, as upstream's ("0." + (code - 96)).toFloat()
        return Float("0.\(Int(ascii) - 96)") ?? 0
    }
}

/// Cleans chapter names. Port of J2K's `ChapterSanitizer`: trims, drops a leading manga title,
/// then trims whitespace and the separators `-`, `_`, `,` and `:`.
public enum ChapterSanitizer {
    private static let trimCharacters = CharacterSet.whitespacesAndNewlines
        .union(
            CharacterSet(charactersIn: "\u{0085}\u{00A0}\u{1680}\u{2000}\u{2028}\u{2029}\u{202F}\u{205F}\u{3000}-_,:")
        )

    public static func sanitize(_ name: String, mangaTitle: String) -> String {
        var name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        if !mangaTitle.isEmpty, name.hasPrefix(mangaTitle) {
            name.removeFirst(mangaTitle.count)
        }
        return name.trimmingCharacters(in: trimCharacters)
    }
}
