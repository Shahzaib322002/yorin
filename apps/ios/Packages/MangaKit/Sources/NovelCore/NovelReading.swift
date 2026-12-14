import Foundation

/// Reading-time arithmetic and chapter naming for the Novels screens, the same on every platform
/// (docs/NOVELS_PLAN.md, "Behaviour" 4): 230 words a minute until the reader's own speed is known.
public enum NovelReadingMath {
    public static let defaultWordsPerMinute = 230.0
    /// Reading time needed before the measured speed replaces the default.
    public static let measuredAfterMs: Int64 = 10 * 60 * 1000
    /// Sanity limits on the measured speed, so a skimmed chapter does not give absurd estimates.
    public static let wordsPerMinuteRange = 80.0 ... 600.0
    /// Words in a chapter nothing is known about (about 9 minutes at 230 wpm).
    public static let fallbackChapterWords = 2070

    /// The speed to use: the measured one after 10 minutes of reading, else the default.
    public static func wordsPerMinute(wordsRead: Double, readMs: Int64) -> Double {
        guard readMs >= measuredAfterMs, wordsRead > 0 else { return defaultWordsPerMinute }
        let measured = wordsRead / (Double(readMs) / 60000)
        return min(wordsPerMinuteRange.upperBound, max(wordsPerMinuteRange.lowerBound, measured))
    }

    /// Words in a chapter's HTML (tags dropped, entities left as they are: the count is an estimate).
    public static func wordCount(html: String) -> Int {
        var count = 0
        var inTag = false
        var inWord = false
        for scalar in html.unicodeScalars {
            if scalar == "<" {
                inTag = true
                inWord = false
            } else if scalar == ">" {
                inTag = false
            } else if !inTag {
                if CharacterSet.whitespacesAndNewlines.contains(scalar) {
                    inWord = false
                } else if !inWord {
                    inWord = true
                    count += 1
                }
            }
        }
        return count
    }

    public static func minutes(words: Double, wordsPerMinute: Double = defaultWordsPerMinute) -> Double {
        max(0, words) / max(1, wordsPerMinute)
    }

    /// "6 min left", "about 3 h left", "1 h 20 min left"; empty at zero.
    public static func timeLeftLabel(minutes: Double) -> String {
        let rounded = Int(minutes.rounded())
        if minutes <= 0.05 || rounded <= 0 {
            return minutes > 0 ? "under 1 min left" : ""
        }
        if rounded < 60 {
            return "\(rounded) min left"
        }
        let hours = rounded / 60
        let rest = rounded % 60
        if hours >= 10 || rest == 0 {
            return "about \(hours + (rest >= 30 && hours >= 10 ? 1 : 0)) h left"
        }
        return rest < 5 ? "about \(hours) h left" : "\(hours) h \(rest) min left"
    }

    /// "40% · 6 min left in chapter".
    public static func chapterStatus(progression: Double, chapterWords: Int, wordsPerMinute: Double) -> String {
        let clamped = min(1, max(0, progression))
        let percent = "\(Int((clamped * 100).rounded()))%"
        let left = timeLeftLabel(minutes: minutes(
            words: Double(chapterWords) * (1 - clamped),
            wordsPerMinute: wordsPerMinute
        ))
        return left.isEmpty ? percent : "\(percent) · \(left) in chapter"
    }

    /// "15%" for a progress value; nil under 0.5%, which would read as "0%" for a book that was opened.
    public static func percentLabel(_ progress: Double) -> String? {
        let percent = Int((min(1, max(0, progress)) * 100).rounded())
        return percent > 0 ? "\(percent)%" : nil
    }

    /// "15% · about 3 h left" for the title page; no "0%" at the very start.
    public static func bookStatus(progress: Double, minutesLeft: Double) -> String {
        let left = timeLeftLabel(minutes: minutesLeft)
        guard let percent = percentLabel(progress) else { return left.isEmpty ? "Just started" : left }
        return left.isEmpty ? percent : "\(percent) · \(left)"
    }
}

/// Volume and number from a plugin's chapter name ("Vol. 3 Ch. 12", "Volume 2 - Chapter 7.5").
public enum NovelChapterNaming {
    public static func volume(in name: String) -> Double? {
        number(after: #"(?i)\bvol(?:ume)?\.?\s*"#, in: name)
    }

    public static func chapterNumber(in name: String) -> Double? {
        number(after: #"(?i)\b(?:ch(?:apter)?|ep(?:isode)?)\.?\s*"#, in: name)
    }

    private static func number(after prefix: String, in name: String) -> Double? {
        guard let regex = try? NSRegularExpression(pattern: prefix + #"(\d+(?:\.\d+)?)"#),
              let match = regex.firstMatch(in: name, range: NSRange(name.startIndex..., in: name)),
              let range = Range(match.range(at: 1), in: name)
        else { return nil }
        return Double(name[range])
    }
}

/// Chapters grouped by volume for the title page. Chapters with no volume form one unnamed group, after the volumes.
public struct NovelVolumeGroup<Element: Sendable>: Sendable {
    /// `nil` for chapters with no volume.
    public var volume: Double?
    public var items: [Element]

    public var title: String {
        guard let volume else { return "Chapters" }
        return volume == volume.rounded() ? "Volume \(Int(volume))" : "Volume \(volume)"
    }
}

public enum NovelChapterGrouping {
    /// Groups in the order of first appearance (the list's own order); a book with no volumes at all gives one group
    /// with `volume == nil`, which the screens show without a header.
    public static func groups<Element: Sendable>(
        _ items: [Element],
        volume: (Element) -> Double
    ) -> [NovelVolumeGroup<Element>] {
        var order: [Double?] = []
        var buckets: [Double?: [Element]] = [:]
        for item in items {
            let value = volume(item)
            let key: Double? = value >= 0 ? value : nil
            if buckets[key] == nil {
                order.append(key)
            }
            buckets[key, default: []].append(item)
        }
        return order.map { NovelVolumeGroup(volume: $0, items: buckets[$0] ?? []) }
    }
}
