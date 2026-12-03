import Foundation
import MangaData
import Observation

/// Automatic download settings: J2K's "download new chapters" categories and "download ahead
/// while reading". Keys are J2K's where it has them; the Wi-Fi switches are this app's.
@MainActor
@Observable
final class DownloadOptions {
    static let shared = DownloadOptions()

    @ObservationIgnored let defaults: UserDefaults

    /// Unread chapters after the one being read to download ahead; 0 is off.
    var downloadAhead: Int {
        didSet { defaults.set(downloadAhead, forKey: Keys.downloadAhead) }
    }

    var downloadAheadOnlyOnWiFi: Bool {
        didSet { defaults.set(downloadAheadOnlyOnWiFi, forKey: Keys.downloadAheadOnlyOnWiFi) }
    }

    /// Categories whose new chapters download; empty means all. Category row IDs as strings, as
    /// J2K stores them; 0 is the default category.
    var newChapterCategories: Set<String> {
        didSet { defaults.set(newChapterCategories.sorted(), forKey: Keys.newChapterCategories) }
    }

    /// Categories whose new chapters never download, winning over `newChapterCategories`.
    var newChapterExcluded: Set<String> {
        didSet { defaults.set(newChapterExcluded.sorted(), forKey: Keys.newChapterExcluded) }
    }

    var newChaptersOnlyOnWiFi: Bool {
        didSet { defaults.set(newChaptersOnlyOnWiFi, forKey: Keys.newChaptersOnlyOnWiFi) }
    }

    /// Days after reading that downloaded chapters are deleted (`DownloadCleanup`); 0 is off.
    var deleteAfterDays: Int {
        didSet { defaults.set(deleteAfterDays, forKey: Keys.deleteAfterDays) }
    }

    /// Bookmarked chapters stay when read chapters are cleaned up.
    var cleanupKeepsBookmarked: Bool {
        didSet { defaults.set(cleanupKeepsBookmarked, forKey: Keys.cleanupKeepsBookmarked) }
    }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        downloadAhead = defaults.object(forKey: Keys.downloadAhead) as? Int ?? 1
        downloadAheadOnlyOnWiFi = defaults.object(forKey: Keys.downloadAheadOnlyOnWiFi) as? Bool ?? true
        newChapterCategories = Set(defaults.stringArray(forKey: Keys.newChapterCategories) ?? [])
        newChapterExcluded = Set(defaults.stringArray(forKey: Keys.newChapterExcluded) ?? [])
        newChaptersOnlyOnWiFi = defaults.object(forKey: Keys.newChaptersOnlyOnWiFi) as? Bool ?? true
        deleteAfterDays = defaults.integer(forKey: Keys.deleteAfterDays)
        cleanupKeepsBookmarked = defaults.object(forKey: Keys.cleanupKeepsBookmarked) as? Bool ?? true
    }

    /// Picks up values another device synced into the defaults.
    func reload() {
        let fresh = DownloadOptions(defaults: defaults)
        if downloadAhead != fresh.downloadAhead {
            downloadAhead = fresh.downloadAhead
        }
        if downloadAheadOnlyOnWiFi != fresh.downloadAheadOnlyOnWiFi {
            downloadAheadOnlyOnWiFi = fresh.downloadAheadOnlyOnWiFi
        }
        if newChaptersOnlyOnWiFi != fresh.newChaptersOnlyOnWiFi {
            newChaptersOnlyOnWiFi = fresh.newChaptersOnlyOnWiFi
        }
        if deleteAfterDays != fresh.deleteAfterDays {
            deleteAfterDays = fresh.deleteAfterDays
        }
        if cleanupKeepsBookmarked != fresh.cleanupKeepsBookmarked {
            cleanupKeepsBookmarked = fresh.cleanupKeepsBookmarked
        }
    }

    enum Keys {
        static let downloadAhead = "auto_download_while_reading"
        static let downloadAheadOnlyOnWiFi = "auto_download_while_reading_wifi"
        static let newChapterCategories = "download_new_categories"
        static let newChapterExcluded = "download_new_categories_exclude"
        static let newChaptersOnlyOnWiFi = "download_new_wifi"
        static let deleteAfterDays = "download_delete_after_days"
        static let cleanupKeepsBookmarked = "download_cleanup_keep_bookmarked"
    }
}

/// Download ahead while reading: when a chapter opens, the next few unread chapters of a library
/// manga download quietly through the normal queue.
@MainActor
enum DownloadAhead {
    /// The chapter last handled, so turning pages within it does nothing.
    private static var lastChapterID: Int64?

    /// The reader's hook, called for every page shown; acts once per chapter.
    /// `chapters` is oldest first.
    static func pageShown(chapterID: Int64, manga: MangaRecord?, chapters: [ChapterRecord], app: AppModel) {
        guard chapterID != lastChapterID, let chapter = chapters.first(where: { $0.id == chapterID }) else { return }
        lastChapterID = chapterID
        chapterOpened(chapter, manga: manga, chapters: chapters, app: app)
    }

    /// `chapter` just became the one being read. `chapters` is oldest first.
    static func chapterOpened(
        _ chapter: ChapterRecord,
        manga: MangaRecord?,
        chapters: [ChapterRecord],
        app: AppModel,
        options: DownloadOptions = .shared
    ) {
        guard let manga, manga.favorite, options.downloadAhead > 0 else { return }
        let count = options.downloadAhead
        let onlyOnWiFi = options.downloadAheadOnlyOnWiFi
        Task {
            guard await LibraryUpdater.networkAllowsAutomaticUpdate(onlyOnWiFi: onlyOnWiFi) else { return }
            let sourceName = await app.sourceName(id: manga.source)
            let downloads = app.downloads
            let picked = selection(after: chapter, in: chapters, count: count) { candidate in
                downloads.status(of: candidate) != nil
                    || downloads.isDownloaded(candidate, manga: manga, sourceName: sourceName)
            }
            if !picked.isEmpty {
                downloads.enqueue(picked, manga: manga, app: app)
            }
        }
    }

    /// The next `count` unread chapters after `current` (in reading order), less those already
    /// downloaded or queued. Chapters the reader cannot place are ignored.
    nonisolated static func selection(
        after current: ChapterRecord,
        in chapters: [ChapterRecord],
        count: Int,
        isDownloaded: (ChapterRecord) -> Bool
    ) -> [ChapterRecord] {
        guard count > 0, let index = chapters.firstIndex(where: { $0.id == current.id }) else { return [] }
        let upcoming = chapters[(index + 1)...].filter { !$0.read }.prefix(count)
        return upcoming.filter { !isDownloaded($0) }
    }
}

/// J2K's `shouldDownloadNewChapters`: which library manga get their new chapters downloaded.
enum AutoDownloadNew {
    /// `categories` are the manga's category IDs (none means the default category, 0).
    static func shouldDownload(
        favorite: Bool,
        categories: [Int64],
        included: Set<String>,
        excluded: Set<String>
    ) -> Bool {
        guard favorite else { return false }
        let ids = Set((categories.isEmpty ? [CategoryRecord.defaultID] : categories).map(String.init))
        if !ids.isDisjoint(with: excluded) {
            return false
        }
        return included.isEmpty || !ids.isDisjoint(with: included)
    }
}

/// Whether this library update downloads new chapters, and for which manga: decided once per
/// run (the Wi-Fi check), then asked per manga.
struct AutoDownloadGate {
    let included: Set<String>
    let excluded: Set<String>

    /// Nil when new chapters are not downloaded on this run.
    @MainActor
    static func current(
        preferences: AppPreferences,
        options: DownloadOptions = .shared
    ) async -> AutoDownloadGate? {
        guard preferences.downloadNewChapters,
              await LibraryUpdater.networkAllowsAutomaticUpdate(onlyOnWiFi: options.newChaptersOnlyOnWiFi)
        else { return nil }
        return AutoDownloadGate(included: options.newChapterCategories, excluded: options.newChapterExcluded)
    }

    func allows(_ manga: MangaRecord, categories: [Int64]) -> Bool {
        AutoDownloadNew.shouldDownload(
            favorite: manga.favorite,
            categories: categories,
            included: included,
            excluded: excluded
        )
    }
}
