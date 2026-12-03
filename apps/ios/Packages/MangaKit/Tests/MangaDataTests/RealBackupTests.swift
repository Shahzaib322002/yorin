import Foundation
import Testing
@testable import MangaData

/// Restores a real Android backup when `REAL_BACKUP` points at one. Prints counts only, never
/// titles, since a backup is personal data. The file stays out of git (.gitignore).
struct RealBackupTests {
    static let path = ProcessInfo.processInfo.environment["REAL_BACKUP"]

    @Test(.enabled(if: path != nil, "set REAL_BACKUP to a .tachibk file"))
    func decodesAndRestoresARealBackup() async throws {
        let data = try Data(contentsOf: URL(fileURLWithPath: #require(Self.path)))
        let backup = try Backup.decode(data)
        let chapters = backup.manga.reduce(0) { $0 + $1.chapters.count }
        let read = backup.manga.reduce(0) { $0 + $1.chapters.count(where: \.read) }
        let history = backup.manga.reduce(0) { $0 + $1.history.count }
        let tracking = Dictionary(grouping: backup.manga.flatMap(\.tracking), by: \.syncID).mapValues(\.count)
        print("""
        backup: \(backup.manga.count) manga (\(backup.manga.count(where: \.favorite)) in library), \
        \(chapters) chapters (\(read) read), \(history) history, \(backup.categories.count) categories, \
        \(backup.sources.count) sources, tracking by tracker id: \(tracking)
        """)
        #expect(!backup.manga.isEmpty)
        #expect(backup.manga.allSatisfy { !$0.url.isEmpty && $0.source != 0 })

        let database = try AppDatabase.inMemory()
        let result = try await database.restore(backup)
        let library = try await database.library()
        print(
            "restore: \(result.mangaRestored) manga, \(result.chaptersAdded) chapters,",
            "\(result.categoriesCreated) categories, \(result.errors.count) errors; library now \(library.count)"
        )
        #expect(result.errors.isEmpty)
        #expect(result.mangaRestored == backup.manga.count)
        #expect(library.count == backup.manga.count(where: \.favorite))

        // Writing it back out and reading it again keeps everything J2K stores.
        let again = try await Backup.decode(database.createBackup().encoded())
        print("re-export: \(again.manga.count) manga, \(again.manga.reduce(0) { $0 + $1.chapters.count }) chapters")
        #expect(again.manga.count == backup.manga.count(where: \.favorite))
    }
}
