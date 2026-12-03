import Foundation
import MangaCore
import MangaData
import MangaSync
import Testing
import UIKit
@testable import Tachiyomi

/// Scheduled backups and background wake-ups.
@MainActor
struct BackupSchedulingTests {
    @Test func dueAfterEachChoiceOfInterval() {
        let last = Date(timeIntervalSince1970: 1_000_000)
        for hours in AutomaticBackups.intervals where hours > 0 {
            let interval = Double(hours) * 3600
            #expect(!AutomaticBackups.isDue(interval: hours, last: last, now: last.addingTimeInterval(interval - 60)))
            #expect(AutomaticBackups.isDue(interval: hours, last: last, now: last.addingTimeInterval(interval)))
        }
        #expect(AutomaticBackups.intervals == [0, 6, 12, 24, 168])
    }

    @Test func refreshRunsForWhicheverJobIsSooner() {
        #expect(LibraryUpdater.refreshInterval(updateHours: 24, backupHours: 6) == 6)
        #expect(LibraryUpdater.refreshInterval(updateHours: 12, backupHours: 168) == 12)
        // Updates off: backups still get background time.
        #expect(LibraryUpdater.refreshInterval(updateHours: 0, backupHours: 24) == 24)
        #expect(LibraryUpdater.refreshInterval(updateHours: 0, backupHours: 0) == nil)
    }

    @Test func aWakeUpForABackupDoesNotUpdateTheLibraryEarly() {
        let now = Date(timeIntervalSince1970: 10_000_000)
        let hourAgo = now.addingTimeInterval(-3600).timeIntervalSince1970
        #expect(!LibraryUpdater.isUpdateDue(intervalHours: 24, last: hourAgo, now: now))
        #expect(LibraryUpdater.isUpdateDue(
            intervalHours: 24,
            last: now.addingTimeInterval(-24 * 3600 + 60)
                .timeIntervalSince1970,
            now: now
        ))
        #expect(LibraryUpdater.isUpdateDue(intervalHours: 24, last: 0, now: now))
        #expect(!LibraryUpdater.isUpdateDue(intervalHours: 0, last: 0, now: now))
    }

    @Test func pruningKeepsTheNewestUpToTheLimit() {
        let folder = URL(fileURLWithPath: "/tmp/backups")
        let files = (1 ... 7).map { folder.appendingPathComponent("tachiyomi_2026-11-0\($0)_10-00.tachibk") }
            + [folder.appendingPathComponent("Shiori Sync"), folder.appendingPathComponent("mine.tachibk")]
        for keep in AutomaticBackups.slotRange {
            let pruned = Set(AutomaticBackups.toPrune(files.shuffled(), keep: keep).map(\.lastPathComponent))
            #expect(pruned.count == 7 - keep)
            #expect(!pruned.contains("tachiyomi_2026-11-07_10-00.tachibk"))
            #expect(!pruned.contains("mine.tachibk"))
        }
    }

    @Test func dueBackupRunsOnceAndRecordsItsTime() async throws {
        let app = AppModel.preview()
        let defaults = try #require(UserDefaults(suiteName: "tests.\(UUID().uuidString)"))
        let backups = AutomaticBackups(defaults: defaults)
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        backups.setFolder(folder)
        #expect(backups.usesPickedFolder)
        backups.interval = 6
        #expect(backups.nextBackup != nil)

        await backups.backUpIfDue(app: app)
        let first = try #require(backups.lastBackup)
        #expect(backups.backups().count == 1)
        // Not due again an hour later.
        await backups.backUpIfDue(app: app, now: first.addingTimeInterval(3600))
        #expect(backups.lastBackup == first)
        backups.interval = 0
        #expect(backups.nextBackup == nil)
        await backups.backUpIfDue(app: app, now: first.addingTimeInterval(100 * 3600))
        #expect(backups.lastBackup == first)
    }
}

/// Download ahead and automatic downloads of new chapters.
@MainActor
struct AutoDownloadTests {
    private func chapters(_ reads: [Bool]) -> [ChapterRecord] {
        reads.enumerated().map { index, read in
            var record = ChapterRecord(
                mangaID: 1,
                chapter: SChapter(url: "/c/\(index)", name: "Ch. \(index)"),
                sourceOrder: reads.count - index
            )
            record.id = Int64(index + 1)
            record.read = read
            return record
        }
    }

    @Test func downloadsTheNextUnreadChapters() {
        let list = chapters([true, false, false, false, false])
        let picked = DownloadAhead.selection(after: list[1], in: list, count: 2) { _ in false }
        #expect(picked.map(\.url) == ["/c/2", "/c/3"])
        #expect(DownloadAhead.selection(after: list[1], in: list, count: 0) { _ in false }.isEmpty)
    }

    @Test func skipsReadChaptersAndOnesAlreadyDownloaded() {
        let list = chapters([false, true, false, false, true, false])
        // Read chapters do not count towards the number ahead; downloaded ones count but are skipped.
        let picked = DownloadAhead.selection(after: list[0], in: list, count: 3) { $0.url == "/c/2" }
        #expect(picked.map(\.url) == ["/c/3", "/c/5"])
        // At the end of the list there is nothing ahead.
        #expect(DownloadAhead.selection(after: list[5], in: list, count: 3) { _ in false }.isEmpty)
        // A chapter the list doesn't have picks nothing.
        var stray = list[0]
        stray.id = 99
        #expect(DownloadAhead.selection(after: stray, in: list, count: 3) { _ in false }.isEmpty)
    }

    @Test func newChaptersDownloadByCategory() {
        func should(
            _ categories: [Int64],
            include: Set<String> = [],
            exclude: Set<String> = [],
            favorite: Bool = true
        ) -> Bool {
            AutoDownloadNew.shouldDownload(
                favorite: favorite,
                categories: categories,
                included: include,
                excluded: exclude
            )
        }
        // Nothing chosen: every library manga.
        #expect(should([]))
        #expect(should([3]))
        #expect(!should([3], favorite: false))
        // Included categories only; no category counts as Default (0).
        #expect(should([3], include: ["3"]))
        #expect(!should([4], include: ["3"]))
        #expect(should([], include: ["0"]))
        #expect(!should([], include: ["3"]))
        // Excluded wins, even when the manga is also in an included category.
        #expect(!should([3, 4], include: ["3"], exclude: ["4"]))
        #expect(!should([], exclude: ["0"]))
        #expect(should([5], exclude: ["4"]))
    }

    @Test func categoryPickerCyclesIncludeExcludeOff() {
        var included: Set<String> = []
        var excluded: Set<String> = []
        AutoDownloadCategoriesView.cycle("2", included: &included, excluded: &excluded)
        #expect(included == ["2"] && excluded.isEmpty)
        AutoDownloadCategoriesView.cycle("2", included: &included, excluded: &excluded)
        #expect(included.isEmpty && excluded == ["2"])
        AutoDownloadCategoriesView.cycle("2", included: &included, excluded: &excluded)
        #expect(included.isEmpty && excluded.isEmpty)

        var reading = CategoryRecord(name: "Reading", order: 1)
        reading.id = 2
        #expect(AutoDownloadCategoriesView.summary(included: [], excluded: [], categories: [reading]) == "All")
        #expect(AutoDownloadCategoriesView.summary(included: ["0"], excluded: ["2"], categories: [reading])
            == "Default; not Reading")
    }

    @Test func libraryUpdateDownloadsOnlyChosenCategories() async throws {
        let defaults = try #require(UserDefaults(suiteName: "tests.\(UUID().uuidString)"))
        let options = DownloadOptions(defaults: defaults)
        options.newChaptersOnlyOnWiFi = false
        let preferences = AppPreferences(defaults: defaults)
        #expect(await AutoDownloadGate.current(preferences: preferences, options: options) == nil)
        preferences.downloadNewChapters = true
        options.newChapterCategories = ["3"]
        options.newChapterExcluded = ["4"]
        let gate = try #require(await AutoDownloadGate.current(preferences: preferences, options: options))
        var manga = MangaRecord(source: 1, manga: SManga(url: "/m", title: "M"))
        manga.favorite = true
        #expect(gate.allows(manga, categories: [3]))
        #expect(!gate.allows(manga, categories: [3, 4]))
        #expect(!gate.allows(manga, categories: []))
    }
}
