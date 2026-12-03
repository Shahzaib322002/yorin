import Foundation
import MangaCore

/// Recent browse and global searches, newest first, as shown under the search field.
enum SearchHistory {
    /// How many searches are kept.
    static let limit = 20

    /// `history` with `query` moved (or added) to the front. Case-insensitive duplicates are
    /// dropped, blank queries ignored, and the list capped at `limit`.
    static func adding(_ query: String, to history: [String], limit: Int = limit) -> [String] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return history }
        let rest = history.filter { $0.caseInsensitiveCompare(trimmed) != .orderedSame }
        return Array(([trimmed] + rest).prefix(limit))
    }

    static func removing(_ query: String, from history: [String]) -> [String] {
        history.filter { $0 != query }
    }

    /// Searches to suggest while typing: all of them for an empty field, else those containing
    /// the text (but not the exact text, which is already in the field).
    static func suggestions(for text: String, in history: [String]) -> [String] {
        let trimmed = text.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty else { return history }
        return history.filter {
            $0.localizedCaseInsensitiveContains(trimmed) && $0.caseInsensitiveCompare(trimmed) != .orderedSame
        }
    }
}

/// Which sources migration searches, and in what order. Mirrors J2K's `PreMigrationController`:
/// the saved list ("id/id/id") gives the enabled sources in order; with nothing saved, every
/// source that is not hidden is enabled.
enum MigrationSourceOrder {
    struct Entry: Identifiable, Equatable {
        let source: SourceItem
        var enabled: Bool

        var id: Int64 {
            source.id
        }
    }

    static func parse(_ saved: String) -> [Int64] {
        saved.split(separator: "/").compactMap { Int64($0) }
    }

    /// The saved form of the enabled entries, in order.
    static func encode(_ entries: [Entry]) -> String {
        entries.filter(\.enabled).map { String($0.source.id) }.joined(separator: "/")
    }

    /// Enabled sources first in the saved order, then the rest by name, as J2K lists them.
    /// Sources in disabled languages are left out; `excluding` (the manga's own source) too.
    static func entries(
        sources: [SourceItem],
        saved: String,
        hidden: Set<String>,
        languages: Set<String>,
        excluding: Int64?
    ) -> [Entry] {
        let order = parse(saved)
        let candidates = sources
            .filter { $0.id != excluding && languages.contains($0.lang) }
            .sorted { lhs, rhs in
                if lhs.lang != rhs.lang {
                    return lhs.lang < rhs.lang
                }
                return lhs.name.localizedCaseInsensitiveCompare(rhs.name) == .orderedAscending
            }
        func isEnabled(_ source: SourceItem) -> Bool {
            order.isEmpty ? !hidden.contains(String(source.id)) : order.contains(source.id)
        }
        // Stable: sources the saved list does not mention keep their place by language and name.
        let enabled = candidates.enumerated().filter { isEnabled($0.element) }.sorted { lhs, rhs in
            let left = order.firstIndex(of: lhs.element.id) ?? Int.max
            let right = order.firstIndex(of: rhs.element.id) ?? Int.max
            return left != right ? left < right : lhs.offset < rhs.offset
        }.map(\.element)
        let disabled = candidates.filter { !isEnabled($0) }
        return enabled.map { Entry(source: $0, enabled: true) } + disabled.map { Entry(source: $0, enabled: false) }
    }
}

/// How many chapters a manga has and the newest chapter number, to compare a migration
/// target with the current entry, as J2K's migration list shows.
struct ChapterSummary: Equatable {
    let count: Int
    /// The highest recognised chapter number, or nil when none is known.
    let latest: Double?

    init(count: Int, latest: Double?) {
        self.count = count
        self.latest = latest
    }

    /// From chapter numbers as sources and the database store them (-1 = unknown).
    init(numbers: [Double]) {
        count = numbers.count
        latest = numbers.filter { $0 >= 0 }.max()
    }

    /// From a source's chapter list, recognising numbers from names when the source gave none.
    init(chapters: [SChapter], mangaTitle: String) {
        self.init(numbers: chapters.map { chapter in
            chapter.chapterNumber >= 0
                ? Double(chapter.chapterNumber)
                : Double(ChapterRecognition.parseChapterNumber(name: chapter.name, mangaTitle: mangaTitle))
        })
    }

    var text: String {
        let chapters = count == 1 ? "1 chapter" : "\(count) chapters"
        guard let latest else { return chapters }
        return "\(chapters) · latest \(Self.format(latest))"
    }

    /// Whether this has more chapters or a newer one than `other`.
    func isAhead(of other: ChapterSummary) -> Bool {
        if let mine = latest, let theirs = other.latest, mine != theirs {
            return mine > theirs
        }
        return count > other.count
    }

    static func format(_ number: Double) -> String {
        number.rounded() == number ? String(Int(number)) : String(number)
    }
}
