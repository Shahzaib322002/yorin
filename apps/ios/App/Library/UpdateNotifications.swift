import Foundation
import MangaData
import UIKit
import UserNotifications

/// A series that got new chapters in a library update.
struct UpdatedSeries: Codable, Sendable, Equatable {
    struct Chapter: Codable, Sendable, Equatable {
        var id: Int64
        var name: String
        /// Below 0 when the name has no recognisable number.
        var number: Double
    }

    var mangaID: Int64
    var title: String
    var coverURL: String?
    /// The source's site, sent as `Referer` for the cover.
    var referer: String?
    /// Newest first.
    var chapters: [Chapter]
}

@MainActor
extension UpdatedSeries {
    /// From a chapter sync's new chapters.
    init(manga: MangaRecord, added: [ChapterRecord], referer: String?) {
        self.init(
            mangaID: manga.id ?? 0,
            title: manga.displayTitle,
            coverURL: manga.coverURL,
            referer: referer,
            chapters: added.sorted { $0.sourceOrder < $1.sourceOrder }.compactMap { chapter in
                chapter.id.map { Chapter(id: $0, name: chapter.name, number: chapter.chapterNumber) }
            }
        )
    }
}

/// What library update notifications say, kept apart from posting them so it can be tested.
enum UpdateNotificationText {
    /// Up to this many updated series get a notification each, besides the summary.
    static let perSeriesLimit = 5

    /// "Chapter 201", or the chapter's name when it has no number.
    static func chapterLabel(_ chapter: UpdatedSeries.Chapter) -> String {
        guard chapter.number >= 0 else { return chapter.name }
        let number = chapter.number
        let formatted = number == number.rounded() ? String(Int(number)) : String(number)
        return "Chapter \(formatted)"
    }

    /// "Chapter 201", or "Chapter 201 · and 2 more" for the newest of several.
    static func body(_ series: UpdatedSeries) -> String {
        guard let newest = series.chapters.first else { return "" }
        let more = series.chapters.count - 1
        return more > 0 ? "\(chapterLabel(newest)) · and \(more) more" : chapterLabel(newest)
    }

    /// One chapter opens in the reader; several open the manga.
    static func link(_ series: UpdatedSeries) -> AppLink {
        if series.chapters.count == 1, let chapter = series.chapters.first {
            return .reader(mangaID: series.mangaID, chapterID: chapter.id)
        }
        return .manga(series.mangaID)
    }

    /// The summary, and a notification per series when there are few enough to read them all.
    static func plan(_ updated: [UpdatedSeries]) -> (summary: (title: String, body: String)?, series: [UpdatedSeries]) {
        let updated = updated.filter { !$0.chapters.isEmpty }
        let summary = LibraryUpdateLogic.summary(updated.map { (title: $0.title, newChapters: $0.chapters.count) })
        return (summary, updated.count <= perSeriesLimit ? updated : [])
    }

    /// What Siri says for "What's new in my library": the last update's chapters still unread.
    static func whatsNew(_ unread: [UpdatedSeries]) -> String {
        let unread = unread.filter { !$0.chapters.isEmpty }
        guard !unread.isEmpty else { return "No new chapters waiting from the last library update." }
        let total = unread.reduce(0) { $0 + $1.chapters.count }
        let chapters = total == 1 ? "1 new chapter" : "\(total) new chapters"
        let titles = unread.map(\.title)
        let named = switch titles.count {
        case 1: titles[0]
        case 2 ... 3: titles.dropLast().joined(separator: ", ") + " and " + titles[titles.count - 1]
        default: titles.prefix(3).joined(separator: ", ") + " and \(titles.count - 3) more"
        }
        let series = unread.count == 1 ? "" : " across \(unread.count) series"
        return "\(chapters)\(series): \(named)."
    }
}

/// Posts library update notifications and remembers the last update's new chapters.
@MainActor
enum UpdateNotifier {
    private static let lastUpdateKey = "library_update_last_new"

    static func post(_ updated: [UpdatedSeries]) async {
        let plan = UpdateNotificationText.plan(updated)
        let center = UNUserNotificationCenter.current()
        if let summary = plan.summary {
            let content = UNMutableNotificationContent()
            content.title = summary.title
            content.body = summary.body
            content.threadIdentifier = "library-update"
            content.userInfo = [AppLink.userInfoKey: AppLink.updates.rawValue]
            try? await center.add(UNNotificationRequest(identifier: "library-update", content: content, trigger: nil))
        }
        for series in plan.series {
            let content = UNMutableNotificationContent()
            content.title = series.title
            content.body = UpdateNotificationText.body(series)
            // Grouped per manga in Notification Center.
            content.threadIdentifier = "manga-\(series.mangaID)"
            content.userInfo = [AppLink.userInfoKey: UpdateNotificationText.link(series).rawValue]
            if let attachment = await coverAttachment(series) {
                content.attachments = [attachment]
            }
            let identifier = "library-update-\(series.mangaID)-\(series.chapters.first?.id ?? 0)"
            try? await center.add(UNNotificationRequest(identifier: identifier, content: content, trigger: nil))
        }
    }

    /// The cover, from the image cache (or the site) written to a temporary file, which the
    /// notification system then moves into its own store.
    private static func coverAttachment(_ series: UpdatedSeries) async -> UNNotificationAttachment? {
        guard let url = series.coverURL else { return nil }
        let referer = series.referer
        guard let image = try? await SourceHealthMonitor.withTimeout(5, {
            try await ImageLoader.shared.image(for: url, referer: referer)
        }), let data = image.jpegData(compressionQuality: 0.85) else { return nil }
        let file = FileManager.default.temporaryDirectory
            .appendingPathComponent("notification-cover-\(UUID().uuidString).jpg")
        do {
            try data.write(to: file)
            return try UNNotificationAttachment(identifier: "cover", url: file)
        } catch {
            try? FileManager.default.removeItem(at: file)
            return nil
        }
    }

    // MARK: The last update

    static func remember(_ updated: [UpdatedSeries], defaults: UserDefaults = .standard) {
        let data = try? JSONEncoder().encode(updated.filter { !$0.chapters.isEmpty })
        defaults.set(data, forKey: lastUpdateKey)
    }

    /// The last update's new chapters that are still unread.
    /// The series the last update found new chapters for.
    static func lastUpdate(defaults: UserDefaults = .standard) -> [UpdatedSeries] {
        defaults.data(forKey: lastUpdateKey).flatMap { try? JSONDecoder().decode([UpdatedSeries].self, from: $0) } ?? []
    }

    static func lastUpdateUnread(database: AppDatabase, defaults: UserDefaults = .standard) async -> [UpdatedSeries] {
        var unread: [UpdatedSeries] = []
        for var series in lastUpdate(defaults: defaults) {
            let stored = await (try? database.chapters(mangaID: series.mangaID)) ?? []
            let unreadIDs = Set(stored.filter { !$0.read }.compactMap(\.id))
            series.chapters = series.chapters.filter { unreadIDs.contains($0.id) }
            if !series.chapters.isEmpty {
                unread.append(series)
            }
        }
        return unread
    }
}
