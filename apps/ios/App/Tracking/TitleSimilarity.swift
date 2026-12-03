import Foundation

/// How alike two series titles are, 0–100, for matching library series to tracker entries.
/// Kept identical to the Android app's matcher, so both pick the same entries.
///
/// Normalising: NFKD with accent marks dropped, lowercase, "&" → "and", "×" → "x", apostrophes
/// dropped, split on anything that isn't a letter or digit. A leading "the"/"a"/"an" and every
/// "the" go; ordinals and roman numerals II–IX (not V) become digits ("2nd", "II" → "2"); when
/// the title has a number, "season"/"part"/"vol"/"volume" go; and romanised long vowels are
/// folded ("ou"/"oo" → "o", "uu" → "u", the particle "wo" → "o").
///
/// Scoring: 100 when the words are the same in any order, or the same with spaces removed;
/// otherwise the mean of the token-set and token-sort ratios (ratio = 2·LCS / (|a| + |b|)),
/// rounded. Different numbers cap it: at 60 when both titles have numbers, at 80 when only one
/// does. A hit through an alternative title counts 95 % unless it's exact.
enum TitleSimilarity {
    /// A best match at or above this is a "strong" match, confirmable in bulk.
    static let strongThreshold = 90
    /// The cap when both titles have numbers and they differ ("Season 2" vs "Season 3").
    static let bothNumbersCap = 60
    /// The cap when only one title has a number (a sequel vs the first series).
    static let oneNumberCap = 80
    /// What a fuzzy hit through an alternative title is worth.
    static let alternativeWeight = 0.95

    // MARK: Scoring

    /// The entry's score for a series: our title against its title, or any of our alternative
    /// titles against any of its titles (95 % unless exact).
    nonisolated static func score(title: String, alternatives: [String] = [], media: TrackerMedia) -> Int {
        score(title: title, alternatives: alternatives, remoteTitle: media.title, remoteAlternatives: media.altTitles)
    }

    nonisolated static func score(
        title: String,
        alternatives: [String] = [],
        remoteTitle: String,
        remoteAlternatives: [String] = []
    ) -> Int {
        var best = score(title, remoteTitle)
        guard best < 100 else { return best }
        let pairs = alternatives.map { ($0, remoteTitle) }
            + ([title] + alternatives).flatMap { mine in remoteAlternatives.map { (mine, $0) } }
        for (mine, theirs) in pairs {
            let pair = score(mine, theirs)
            best = max(best, pair == 100 ? 100 : Int((Double(pair) * alternativeWeight).rounded()))
            if best == 100 {
                break
            }
        }
        return best
    }

    /// The similarity of two titles, 0–100.
    nonisolated static func score(_ first: String, _ second: String) -> Int {
        let left = tokens(first)
        let right = tokens(second)
        guard !left.isEmpty, !right.isEmpty else { return 0 }
        if left.sorted() == right.sorted() || left.joined() == right.joined() {
            return 100
        }
        let mean = (tokenSetRatio(Set(left), Set(right)) + tokenSortRatio(left, right)) / 2
        var result = Int(mean.rounded())
        let leftNumbers = numbers(left)
        let rightNumbers = numbers(right)
        if leftNumbers != rightNumbers {
            let cap = !leftNumbers.isEmpty && !rightNumbers.isEmpty ? bothNumbersCap : oneNumberCap
            result = min(result, cap)
        }
        return result
    }

    /// rapidfuzz's `token_set_ratio` on token sets, 0–100 unrounded.
    nonisolated static func tokenSetRatio(_ left: Set<String>, _ right: Set<String>) -> Double {
        let common = left.intersection(right).sorted().joined(separator: " ")
        let onlyLeft = left.subtracting(right).sorted().joined(separator: " ")
        let onlyRight = right.subtracting(left).sorted().joined(separator: " ")
        let combinedLeft = [common, onlyLeft].filter { !$0.isEmpty }.joined(separator: " ")
        let combinedRight = [common, onlyRight].filter { !$0.isEmpty }.joined(separator: " ")
        var best = ratio(combinedLeft, combinedRight)
        if !common.isEmpty {
            best = max(best, ratio(common, combinedLeft), ratio(common, combinedRight))
        }
        return best
    }

    /// rapidfuzz's `token_sort_ratio`, 0–100 unrounded.
    nonisolated static func tokenSortRatio(_ left: [String], _ right: [String]) -> Double {
        ratio(left.sorted().joined(separator: " "), right.sorted().joined(separator: " "))
    }

    /// The indel similarity, 2·LCS / (|a| + |b|), 0–100 unrounded (rapidfuzz's `ratio`).
    nonisolated static func ratio(_ first: String, _ second: String) -> Double {
        let left = Array(first.unicodeScalars)
        let right = Array(second.unicodeScalars)
        let total = left.count + right.count
        guard total > 0 else { return 100 }
        guard !left.isEmpty, !right.isEmpty else { return 0 }
        var previous = [Int](repeating: 0, count: right.count + 1)
        var current = previous
        for leftScalar in left {
            for (index, rightScalar) in right.enumerated() {
                current[index + 1] = leftScalar == rightScalar
                    ? previous[index] + 1
                    : max(previous[index + 1], current[index])
            }
            swap(&previous, &current)
        }
        return Double(2 * previous[right.count]) / Double(total) * 100
    }

    // MARK: Normalising

    private static let romanNumerals: [String: String] = [
        "ii": "2", "iii": "3", "iv": "4", "vi": "6", "vii": "7", "viii": "8", "ix": "9",
    ]
    private static let volumeWords: Set<String> = ["season", "part", "vol", "volume"]

    /// The title's normalised words, in order.
    nonisolated static func tokens(_ title: String) -> [String] {
        let scalars = title.decomposedStringWithCompatibilityMapping.unicodeScalars
            .filter { $0.properties.generalCategory != .nonspacingMark }
        let folded = String(String.UnicodeScalarView(scalars))
            .lowercased()
            .replacingOccurrences(of: "&", with: " and ")
            .replacingOccurrences(of: "×", with: "x")
            .replacingOccurrences(of: "'", with: "")
            .replacingOccurrences(of: "’", with: "")
        let characters: [Character] = folded.unicodeScalars
            .map { CharacterSet.alphanumerics.contains($0) ? Character($0) : " " }
        var words: [String] = characters.split(separator: " ").map { String($0) }
        if let first = words.first, ["the", "a", "an"].contains(first) {
            words.removeFirst()
        }
        words = words.filter { $0 != "the" }.map(numbered)
        if words.contains(where: isNumber) {
            words = words.filter { !volumeWords.contains($0) }
        }
        return words.map(romanised)
    }

    /// Ordinals and roman numerals as digits.
    private static func numbered(_ word: String) -> String {
        if let digits = romanNumerals[word] {
            return digits
        }
        let number = word.dropLast(2)
        if ["st", "nd", "rd", "th"].contains(word.suffix(2)), !number.isEmpty, number.allSatisfy(\.isNumber) {
            return String(number)
        }
        return word
    }

    private static func romanised(_ word: String) -> String {
        if word == "wo" {
            return "o"
        }
        var folded = word
        for (long, short) in [("ou", "o"), ("oo", "o"), ("uu", "u")] {
            folded = folded.replacingOccurrences(of: long, with: short)
        }
        return folded
    }

    private static func isNumber(_ word: String) -> Bool {
        !word.isEmpty && word.allSatisfy(\.isNumber)
    }

    private static func numbers(_ tokens: [String]) -> Set<String> {
        Set(tokens.filter(isNumber))
    }

    // MARK: Queries

    /// The title without its subtitle (after ":" or " - ") and a trailing "(…)", for searching
    /// only; it's never scored.
    nonisolated static func searchableMainTitle(_ title: String) -> String {
        var main = title
        if main.hasSuffix(")"), let open = main.lastIndex(of: "("), open > main.startIndex {
            main = String(main[..<open])
        }
        for separator in [":", " - "] {
            if let range = main.range(of: separator), range.lowerBound > main.startIndex {
                main = String(main[..<range.lowerBound])
            }
        }
        return main.trimmingCharacters(in: .whitespaces)
    }

    /// Alternative titles a source lists in the description: lines like "Alternative Titles:",
    /// "Associated Names:", "Alt Name:" or "aka:", with the names after the label (split on
    /// ",", ";", "/" or "|") or on the following lines until a blank line or another label.
    nonisolated static func alternativeTitles(inDescription description: String?) -> [String] {
        guard let description else { return [] }
        let labels = ["alternative titles", "alternative title", "associated names", "alt names", "alt name", "aka"]
        var result: [String] = []
        var collecting = false
        for rawLine in description.components(separatedBy: .newlines) {
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            let lowered = line.lowercased()
            if let label = labels.first(where: { lowered.hasPrefix($0 + ":") }) {
                let rest = line.dropFirst(label.count + 1)
                let names = rest.split(whereSeparator: { ",;/|".contains($0) })
                    .map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
                result += names
                collecting = names.isEmpty
            } else if collecting {
                if line.isEmpty || line.hasSuffix(":") || line.contains(": ") {
                    collecting = false
                } else {
                    result.append(line)
                }
            }
        }
        return result
    }
}
