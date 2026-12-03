import Foundation
import GRDB

/// Scanlators hidden per series, as J2K's `filtered_scanlators` and Mihon's
/// `excluded_scanlators`: their chapters leave the chapter list, the start/continue button, the
/// reader's next and previous chapter and the library's unread counts. Chapters without a
/// scanlator are never hidden.
public enum ScanlatorFilter {
    /// The stored form, `[a][b]` as in J2K, sorted so equal sets store equally; nil when empty.
    public static func encode(_ scanlators: Set<String>) -> String? {
        let names = scanlators.filter { !$0.isEmpty }
        guard !names.isEmpty else { return nil }
        return names.sorted().map { "[\($0)]" }.joined()
    }

    /// The set a stored value holds. A value without brackets is one scanlator.
    public static func decode(_ stored: String?) -> Set<String> {
        guard let stored, !stored.isEmpty else { return [] }
        guard stored.hasPrefix("["), stored.hasSuffix("]"), stored.count >= 2 else { return [stored] }
        let inner = stored.dropFirst().dropLast()
        return Set(inner.components(separatedBy: "][").filter { !$0.isEmpty })
    }

    /// The scanlator a chapter is filtered by, or nil when it names none.
    public static func scanlator(of chapter: ChapterRecord) -> String? {
        guard let name = chapter.scanlator, !name.trimmingCharacters(in: .whitespaces).isEmpty else { return nil }
        return name
    }

    public static func isExcluded(_ chapter: ChapterRecord, excluded: Set<String>) -> Bool {
        guard !excluded.isEmpty, let name = scanlator(of: chapter) else { return false }
        return excluded.contains(name)
    }

    /// The chapters left once the excluded scanlators' are taken out.
    public static func visible(_ chapters: [ChapterRecord], excluded: Set<String>) -> [ChapterRecord] {
        guard !excluded.isEmpty else { return chapters }
        return chapters.filter { !isExcluded($0, excluded: excluded) }
    }

    /// The chapters a manga shows, its excluded scanlators taken out. `keeping` stays even when
    /// excluded: the chapter being read or just finished, which next and previous count from.
    public static func visible(
        _ chapters: [ChapterRecord],
        manga: MangaRecord?,
        keeping chapterID: Int64? = nil
    ) -> [ChapterRecord] {
        let excluded = manga?.excludedScanlators ?? []
        guard !excluded.isEmpty else { return chapters }
        return chapters.filter { $0.id == chapterID || !isExcluded($0, excluded: excluded) }
    }

    /// Every scanlator in the chapters, alphabetically, for the filter's checkboxes.
    public static func scanlators(in chapters: [ChapterRecord]) -> [String] {
        Set(chapters.compactMap(scanlator(of:)))
            .sorted { $0.localizedStandardCompare($1) == .orderedAscending }
    }

    /// An SQL condition true when chapter alias `chapter` is not hidden by manga alias `manga`.
    static func visibleSQL(chapter: String, manga: String) -> String {
        "COALESCE(instr(\(manga).filtered_scanlators, '[' || \(chapter).scanlator || ']'), 0) = 0"
    }
}

public extension MangaRecord {
    /// The scanlators hidden from this manga's chapters.
    var excludedScanlators: Set<String> {
        get { ScanlatorFilter.decode(filteredScanlators) }
        set { filteredScanlators = ScanlatorFilter.encode(newValue) }
    }
}

public extension AppDatabase {
    /// Stores the scanlators hidden for a manga, returning the updated manga.
    @discardableResult
    func setExcludedScanlators(_ scanlators: Set<String>, mangaID: Int64) async throws -> MangaRecord? {
        try await writer.write { db in
            guard var manga = try MangaRecord.fetchOne(db, key: mangaID) else { return nil }
            manga.excludedScanlators = scanlators
            try manga.update(db)
            return manga
        }
    }
}
