import Foundation
import MangaData
import Observation

/// Titles compared the way a reader would: case, accents, width, punctuation and spacing don't
/// matter, so "Kaguya-sama: Love Is War" and "kaguya sama love is war" are the same series.
enum TitleNormalizer {
    static func normalize(_ title: String) -> String {
        let folded = title.folding(
            options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive],
            locale: Locale(identifier: "en_US_POSIX")
        )
        // Letters and digits of any script survive; everything else separates words, and the
        // separators are then dropped so "Re:Zero" and "Re Zero" meet.
        let scalars = folded.unicodeScalars.map { CharacterSet.alphanumerics.contains($0) ? Character($0) : " " }
        return String(scalars).split(separator: " ").joined()
    }
}

/// J2K's duplicate check when adding to the library (`getDuplicateLibraryManga`), widened to
/// normalised titles and every source.
enum DuplicateFinder {
    /// Library entries that are probably the same series as `manga`: another row whose
    /// normalised title equals one of `manga`'s. Entries on other sources come first.
    static func duplicates(of manga: MangaRecord, in library: [MangaRecord]) -> [MangaRecord] {
        let wanted = Set(titles(of: manga).map(TitleNormalizer.normalize).filter { !$0.isEmpty })
        guard !wanted.isEmpty else { return [] }
        let matches = library.filter { candidate in
            guard candidate.favorite, candidate.id != manga.id else { return false }
            return titles(of: candidate).contains { wanted.contains(TitleNormalizer.normalize($0)) }
        }
        return matches.enumerated().sorted { lhs, rhs in
            let left = lhs.element.source == manga.source
            let right = rhs.element.source == manga.source
            return left != right ? right : lhs.offset < rhs.offset
        }.map(\.element)
    }

    /// The titles a manga is known by. Sources store no alternative titles in the database, so
    /// this is the title alone; kept separate so alternatives can join in one place.
    static func titles(of manga: MangaRecord) -> [String] {
        [manga.title]
    }
}

/// Runs the duplicate check before an add and holds the dialog's state while it is open.
@MainActor
@Observable
final class DuplicateCheck {
    struct Match: Identifiable, Hashable {
        let manga: MangaRecord
        let sourceName: String

        var id: Int64 {
            manga.id ?? 0
        }
    }

    struct Pending: Identifiable {
        let id = UUID()
        /// The manga being added.
        let manga: MangaRecord
        let matches: [Match]
        /// Adds it after all.
        let proceed: @MainActor () -> Void
    }

    var pending: Pending?

    /// Calls `proceed` straight away when the check is off or nothing matches; otherwise shows
    /// the dialog, whose "Add anyway" calls it.
    func run(
        _ manga: MangaRecord,
        app: AppModel,
        preferences: AppPreferences,
        proceed: @escaping @MainActor () -> Void
    ) async {
        guard preferences.warnDuplicatesOnAdd,
              let library = try? await app.database.library().map(\.manga) else {
            proceed()
            return
        }
        let found = DuplicateFinder.duplicates(of: manga, in: library)
        guard !found.isEmpty else {
            proceed()
            return
        }
        var matches: [Match] = []
        for duplicate in found {
            await matches.append(Match(manga: duplicate, sourceName: app.sourceName(id: duplicate.source)))
        }
        pending = Pending(manga: manga, matches: matches, proceed: proceed)
    }
}

extension AppPreferences {
    private static let duplicateKey = "library_duplicate_warning"

    /// Warn when adding a manga whose title is already in the library. On by default.
    var warnDuplicatesOnAdd: Bool {
        get {
            access(keyPath: \.warnDuplicatesOnAdd)
            return defaults.object(forKey: Self.duplicateKey) as? Bool ?? true
        }
        set {
            withMutation(keyPath: \.warnDuplicatesOnAdd) { defaults.set(newValue, forKey: Self.duplicateKey) }
        }
    }
}
