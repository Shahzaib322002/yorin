import Foundation
import MangaData

/// "Delete downloaded chapters N days after reading": read chapters whose last read is older
/// than the setting are deleted, bookmarked ones kept if asked. Runs when the app opens, at most
/// every few hours. Works alongside "after reading", which deletes as the reader moves on.
@MainActor
enum DownloadCleanup {
    static let dayChoices = [0, 1, 3, 7, 30]
    static let lastRunKey = "download_cleanup_last_run"
    /// The shortest gap between two runs.
    static let interval: TimeInterval = 6 * 3600

    static func title(days: Int) -> String {
        switch days {
        case 0: "Off"
        case 1: "1 day"
        default: "\(days) days"
        }
    }

    static func runIfDue(app: AppModel, options: DownloadOptions = .shared, defaults: UserDefaults = .standard) async {
        let days = options.deleteAfterDays
        guard days > 0 else { return }
        let last = defaults.double(forKey: lastRunKey)
        let now = Date()
        guard now.timeIntervalSince1970 - last >= interval else { return }
        defaults.set(now.timeIntervalSince1970, forKey: lastRunKey)

        let model = DownloadsModel()
        await model.load(app: app)
        let records = model.items.flatMap { $0.chapters.compactMap(\.record) }
        let readTimes = await (try? app.database.lastReadTimes(chapterIDs: records.compactMap(\.id))) ?? [:]
        let expired = DownloadCleanupLogic.expired(
            records.compactMap { record in
                record.id.map {
                    DownloadCleanupLogic.Candidate(
                        chapterID: $0,
                        read: record.read,
                        bookmarked: record.bookmark,
                        lastRead: readTimes[$0]
                    )
                }
            },
            days: days,
            keepBookmarked: options.cleanupKeepsBookmarked,
            now: Millis(now.timeIntervalSince1970 * 1000)
        )
        guard !expired.isEmpty else { return }
        for item in model.items {
            let chapters = item.chapters.filter { $0.record?.id.map(expired.contains) ?? false }
            if !chapters.isEmpty {
                model.delete(chapters, of: item, app: app)
            }
        }
    }
}

/// Which downloaded chapters the cleanup deletes.
enum DownloadCleanupLogic {
    struct Candidate: Equatable, Sendable {
        let chapterID: Int64
        let read: Bool
        let bookmarked: Bool
        /// When it was last read; nil when it never was (marked read by hand, say).
        let lastRead: Millis?
    }

    static let day: Millis = 86_400_000

    /// Read chapters last read at least `days` ago; bookmarked ones stay when `keepBookmarked`.
    /// Chapters without a read time are kept: there is nothing to count from.
    static func expired(_ candidates: [Candidate], days: Int, keepBookmarked: Bool, now: Millis) -> Set<Int64> {
        guard days > 0 else { return [] }
        let cutoff = now - Millis(days) * day
        return Set(candidates.filter { candidate in
            guard candidate.read, let lastRead = candidate.lastRead, lastRead <= cutoff else { return false }
            return !(keepBookmarked && candidate.bookmarked)
        }.map(\.chapterID))
    }
}
