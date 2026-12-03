import Foundation

/// Typo-tolerant library search. Text is compared folded (case, accents and width ignored)
/// with punctuation as spaces, so "Kimetsu no Yaiba!" matches "kimetsu yaiba" and "Pokémon"
/// matches "pokemon". Every query word has to match some field, by whole word, word start,
/// anywhere, or within a typo or two for longer words; the score ranks the matches. A word
/// starting with "-" excludes series containing it, as the plain search did.
enum FuzzySearch {
    /// Something a series is known by, and how much a match in it counts.
    struct Field {
        var text: String
        var weight: Double
        /// Whether near misses count (not for genres, where "drama" would find "dream").
        var allowsTypos = true
    }

    /// A query split once, to score many series against.
    struct Query {
        let words: [String]
        let excluded: [String]
        /// The words joined, for whole-phrase bonuses.
        let phrase: String

        init(_ raw: String) {
            var words: [String] = []
            var excluded: [String] = []
            for term in raw.split(whereSeparator: \.isWhitespace) {
                if term.hasPrefix("-"), term.count > 1 {
                    let normalized = FuzzySearch.normalize(String(term.dropFirst()))
                    if !normalized.isEmpty {
                        excluded.append(normalized)
                    }
                } else {
                    words += FuzzySearch.words(String(term))
                }
            }
            self.words = words
            self.excluded = excluded
            phrase = words.joined(separator: " ")
        }

        var isEmpty: Bool {
            words.isEmpty && excluded.isEmpty
        }
    }

    /// Lower case, no accents or width variants, punctuation to spaces (apostrophes vanish, so
    /// "Don't" is "dont"), single spaces.
    static func normalize(_ text: String) -> String {
        let folded = text.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil)
        var result = ""
        result.reserveCapacity(folded.count)
        var lastWasSpace = true
        for character in folded {
            if character == "'" || character == "’" || character == "`" {
                continue
            }
            if character.isLetter || character.isNumber {
                result.append(character)
                lastWasSpace = false
            } else if !lastWasSpace {
                result.append(" ")
                lastWasSpace = true
            }
        }
        if result.hasSuffix(" ") {
            result.removeLast()
        }
        return result
    }

    static func words(_ text: String) -> [String] {
        normalize(text).split(separator: " ").map(String.init)
    }

    /// How well `fields` match `query`, higher is better; nil when they don't. Fields after
    /// the first count as alternative titles for the phrase bonus when their weight is high.
    static func score(_ query: Query, fields: [Field]) -> Double? {
        let prepared = fields.compactMap { field -> PreparedField? in
            let text = normalize(field.text)
            return text.isEmpty ? nil : PreparedField(field: field, text: text)
        }
        for excluded in query.excluded where prepared.contains(where: { $0.text.contains(excluded) }) {
            return nil
        }
        guard !query.words.isEmpty else { return query.excluded.isEmpty ? nil : 0 }
        var total = 0.0
        for word in query.words {
            let best = prepared.map { $0.score(word) * $0.field.weight }.max() ?? 0
            guard best > 0 else { return nil }
            total += best
        }
        var score = total / Double(query.words.count)
        // The query as typed, as the start of a title or anywhere in one, ranks first.
        let titles = prepared.filter { $0.field.weight >= titleWeight }
        if titles.contains(where: { $0.text.hasPrefix(query.phrase) }) {
            score += 0.5
        } else if titles.contains(where: { $0.text.contains(query.phrase) }) {
            score += 0.25
        }
        return score
    }

    /// Fields weighted at least this count as titles.
    static let titleWeight = 0.9

    private struct PreparedField {
        let field: Field
        let text: String
        let words: [String]
        let joined: String

        init(field: Field, text: String) {
            self.field = field
            self.text = text
            words = text.split(separator: " ").map(String.init)
            joined = words.joined()
        }

        /// 1 for a whole word, then word start, anywhere, and near misses.
        func score(_ query: String) -> Double {
            if words.contains(query) {
                return 1
            }
            if words.contains(where: { $0.hasPrefix(query) }) {
                return 0.9
            }
            if text.contains(query) || joined.contains(query) {
                return 0.75
            }
            guard field.allowsTypos else { return 0 }
            return words.map { FuzzySearch.typoScore(query, $0) }.max() ?? 0
        }
    }

    /// Edits allowed for a word of this length: none up to 3 letters, one up to 5, then two.
    static func allowedTypos(_ length: Int) -> Int {
        switch length {
        case ..<4: 0
        case ..<6: 1
        default: 2
        }
    }

    /// A near miss of `query` against `word`, or against its start for words still being
    /// typed ("berserl" for "berserk", "kimetzu" for "kimetsu"); 0 when too far off.
    static func typoScore(_ query: String, _ word: String) -> Double {
        let allowed = allowedTypos(query.count)
        guard allowed > 0 else { return 0 }
        let whole = distance(query, word, limit: allowed)
        if whole <= allowed {
            return 0.65 - 0.1 * Double(whole - 1)
        }
        if word.count > query.count {
            let start = distance(query, String(word.prefix(query.count)), limit: allowed)
            if start <= allowed {
                return 0.55 - 0.1 * Double(start - 1)
            }
        }
        return 0
    }

    /// Optimal string alignment distance (Levenshtein plus swapped neighbours), giving up past
    /// `limit` (returning `limit + 1`).
    static func distance(_ lhs: String, _ rhs: String, limit: Int = .max) -> Int {
        let left = Array(lhs)
        let right = Array(rhs)
        if abs(left.count - right.count) > limit {
            return limit == .max ? limit : limit + 1
        }
        if left.isEmpty || right.isEmpty {
            return max(left.count, right.count)
        }
        var previous2 = [Int](repeating: 0, count: right.count + 1)
        var previous = Array(0 ... right.count)
        var current = [Int](repeating: 0, count: right.count + 1)
        for row in 1 ... left.count {
            current[0] = row
            var rowBest = current[0]
            for column in 1 ... right.count {
                let cost = left[row - 1] == right[column - 1] ? 0 : 1
                var value = min(previous[column] + 1, current[column - 1] + 1, previous[column - 1] + cost)
                if row > 1, column > 1, left[row - 1] == right[column - 2], left[row - 2] == right[column - 1] {
                    value = min(value, previous2[column - 2] + 1)
                }
                current[column] = value
                rowBest = min(rowBest, value)
            }
            if limit != .max, rowBest > limit {
                return limit + 1
            }
            (previous2, previous, current) = (previous, current, previous2)
        }
        return previous[right.count]
    }
}
