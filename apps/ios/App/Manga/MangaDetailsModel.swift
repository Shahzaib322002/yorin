import ExtensionRuntime
import Foundation
import MangaCore
import MangaData
import Observation

/// J2K's chapter list rules (`ChapterFilter`, `ChapterSort`, the start/continue button).
enum ChapterList {
    /// Chapters to show, filtered and sorted by the manga's chapter flags.
    static func displayed(_ chapters: [ChapterRecord], flags: ChapterFlags) -> [ChapterRecord] {
        let filtered = chapters.filter { chapter in
            switch flags.unreadFilter {
            case .only where chapter.read, .exclude where !chapter.read: return false
            default: break
            }
            switch flags.bookmarkedFilter {
            case .only where !chapter.bookmark, .exclude where chapter.bookmark: return false
            default: break
            }
            return true
        }
        // Each key sorts newest first when descending, as J2K's chapter list.
        let newestFirst: (ChapterRecord, ChapterRecord) -> Bool = switch flags.sorting {
        case .source: { $0.sourceOrder < $1.sourceOrder }
        case .number: { $0.chapterNumber > $1.chapterNumber }
        case .uploadDate: { $0.dateUpload > $1.dateUpload }
        }
        let sorted = filtered.sorted(by: newestFirst)
        return flags.sortDescending ? sorted : sorted.reversed()
    }

    /// The chapter "Start reading"/"Continue reading" opens: the oldest unread chapter in source
    /// order, or nil when everything is read.
    static func nextToRead(_ chapters: [ChapterRecord]) -> ChapterRecord? {
        chapters.sorted { $0.sourceOrder > $1.sourceOrder }.first { !$0.read }
    }

    /// Whether the button says "Continue" (something was read or started) or "Start".
    static func hasStarted(_ chapters: [ChapterRecord]) -> Bool {
        chapters.contains { $0.read || $0.lastPageRead > 0 }
    }

    /// The title a row shows: the name, or "Chapter N" when the manga displays numbers.
    static func title(_ chapter: ChapterRecord, flags: ChapterFlags) -> String {
        guard flags.displayNumber, chapter.isRecognizedNumber else { return chapter.name }
        let number = chapter.chapterNumber
        let formatted = number == number.rounded() ? String(Int(number)) : String(number)
        return "Chapter \(formatted)"
    }
}

/// State of J2K's manga details screen (`MangaDetailsPresenter`).
@MainActor
@Observable
final class MangaDetailsModel {
    let mangaID: Int64
    private(set) var manga: MangaRecord?
    /// Every stored chapter, the excluded scanlators' included.
    private(set) var allChapters: [ChapterRecord] = []
    private(set) var categories: [CategoryRecord] = []
    private(set) var mangaCategories: Set<Int64> = []
    private(set) var sourceName = ""
    /// Trackers this manga is linked to, for the header's tracking button.
    private(set) var trackedBy: [TrackerID] = []
    private(set) var refreshing = false
    var error: String?

    private var observation: Task<Void, Never>?
    /// Downloaded chapters' page counts, by chapter ID.
    @ObservationIgnored private var downloadedPages: [Int64: Int] = [:]

    init(mangaID: Int64) {
        self.mangaID = mangaID
    }

    var flags: ChapterFlags {
        manga?.chapterOptions ?? ChapterFlags(rawValue: 0)
    }

    var displayedChapters: [ChapterRecord] {
        ChapterList.displayed(chapters, flags: flags)
    }

    func load(app: AppModel) async {
        manga = try? await app.database.manga(id: mangaID)
        guard var manga else {
            error = "This manga no longer exists."
            return
        }
        // A local cover saved as an absolute path by an older build points into the old app
        // container after a reinstall; store it relative to the local folder instead.
        if manga.source == LocalSource.sourceID, let stored = manga.thumbnailURL,
           let migrated = LocalCoverPath.migrated(stored) {
            manga.thumbnailURL = migrated
            self.manga = await (try? app.database.save(manga)) ?? manga
        }
        sourceName = await app.sourceName(id: manga.source)
        categories = await (try? app.database.categories()) ?? []
        mangaCategories = await Set((try? app.database.categoryIDs(mangaID: mangaID)) ?? [])
        await loadTracks(app: app)
        await ReadingPaceStore.shared.refresh(database: app.database)
        observeChapters(app: app)
        let stored = await (try? app.database.chapters(mangaID: mangaID)) ?? []
        if !manga.initialized || stored.isEmpty {
            await refresh(app: app)
        }
    }

    private func observeChapters(app: AppModel) {
        observation?.cancel()
        let observed = app.database.observeChapters(mangaID: mangaID)
        observation = Task { [weak self] in
            do {
                for try await chapters in observed {
                    self?.allChapters = chapters
                    self?.updateTimeEstimates(app: app)
                }
            } catch {
                self?.error = error.localizedDescription
            }
        }
    }

    /// The chapter rows' time estimates (`ChapterTimeEstimate`), with downloaded chapters' page
    /// counts read from their files once each.
    private func updateTimeEstimates(app: AppModel) {
        guard let manga else { return }
        // One pass over the series' folder, as the list's own scan (which may not have run yet).
        app.downloads.scan(allChapters, manga: manga, sourceName: sourceName)
        for chapter in chapters where !chapter.read {
            guard let id = chapter.id, downloadedPages[id] == nil, app.downloads.downloaded.contains(id),
                  let files = app.downloads.localPages(chapter, manga: manga, sourceName: sourceName)
            else { continue }
            downloadedPages[id] = files.count
        }
        let store = ReadingPaceStore.shared
        store.setLabels(
            ChapterTimeEstimate.labels(chapters: chapters, downloaded: downloadedPages, pace: store.pace),
            chapterIDs: chapters.compactMap(\.id)
        )
    }

    /// Fetches details and chapters from the source, as J2K's pull to refresh.
    func refresh(app: AppModel) async {
        guard let manga, let source = app.catalog(id: manga.source) else {
            error = "The extension for \(sourceName) is not installed."
            return
        }
        refreshing = true
        defer { refreshing = false }
        do {
            let update: MangaUpdate
            do {
                update = try await source.mangaUpdate(
                    manga.sManga,
                    chapters: allChapters.map(\.sChapter),
                    fetchDetails: true,
                    fetchChapters: true
                )
                app.health.record(manga.source, .details)
            } catch {
                app.health.record(manga.source, .details, error: error)
                throw error
            }
            if let updated = try await app.database.updateDetails(mangaID: mangaID, from: update.manga) {
                self.manga = updated
            }
            if !update.chapters.isEmpty, let current = self.manga {
                try await app.database.syncChapters(update.chapters, manga: current)
                self.manga = try await app.database.manga(id: mangaID)
            }
            error = nil
        } catch {
            self.error = error.localizedDescription
        }
    }

    /// The manga as the source has it, without the user's edits, for the edit sheet.
    func sourceManga(app: AppModel) async -> MangaRecord? {
        guard let manga else { return nil }
        let custom = try? await app.database.customInfo(mangaID: mangaID)
        return custom?.sourceManga(manga) ?? manga
    }

    /// Saves J2K's "Edit" dialog: the details over the source's, and the cover change.
    func saveEdits(_ edit: MangaInfoEdit, cover: CoverChange, app: AppModel) async {
        do {
            if let updated = try await app.database.setCustomInfo(mangaID: mangaID, edit) {
                manga = updated
            }
            switch cover {
            case .keep: break
            case let .set(data): try CustomCovers.shared.set(data, mangaID: mangaID)
            case .reset: CustomCovers.shared.reset(mangaID: mangaID)
            }
            error = nil
        } catch {
            self.error = error.localizedDescription
        }
    }

    func setFavorite(_ favorite: Bool, categories chosen: Set<Int64>, app: AppModel) async {
        Haptics.play(favorite ? .success : .toggle)
        try? await app.database.setFavorite(mangaID: mangaID, favorite, categories: Array(chosen))
        MediaModeStore.shared.libraryChanged()
        await reloadCategories(app: app)
        manga = try? await app.database.manga(id: mangaID)
        mangaCategories = favorite ? chosen : []
    }

    /// Reloads which trackers the manga is linked to, after the tracking sheet closes.
    func loadTracks(app: AppModel) async {
        let tracks = await (try? app.database.tracks(mangaID: mangaID)) ?? []
        trackedBy = TrackerID.mangaTrackers.filter { tracker in tracks.contains { $0.syncID == tracker.rawValue } }
    }

    /// The names of the manga's categories, in the library's order, for J2K's favourite button.
    var categoryNames: [String] {
        categories.filter { mangaCategories.contains($0.id ?? -1) }.map(\.name)
    }

    /// The category sheet can create categories, so the list is read again after it.
    func reloadCategories(app: AppModel) async {
        categories = await (try? app.database.categories()) ?? categories
    }

    func setCategories(_ chosen: Set<Int64>, app: AppModel) async {
        try? await app.database.setCategories(mangaIDs: [mangaID], categoryIDs: Array(chosen))
        await reloadCategories(app: app)
        mangaCategories = chosen
    }

    func setFlags(_ flags: ChapterFlags, app: AppModel) async {
        guard var manga else { return }
        manga.chapterOptions = flags
        // Shown at once, so the sheet's next change (a scanlator) starts from this one.
        self.manga = manga
        _ = try? await app.database.save(manga)
    }

    func setRead(_ chapters: [ChapterRecord], _ read: Bool, app: AppModel, removeDownloads: Bool = false) async {
        let finishedAt = read ? HabitStore.finishTime(markingRead: chapters.count) : nil
        try? await app.database.setRead(chapterIDs: chapters.compactMap(\.id), read, finishedAt: finishedAt)
        if read {
            app.tracking.chaptersMarkedRead(chapters, app: app)
            await HabitStore.shared.refresh(database: app.database)
        }
        // J2K's "remove when marked as read".
        if read, removeDownloads, let manga {
            app.downloads.delete(chapters, manga: manga, sourceName: sourceName)
        }
    }

    func setBookmark(_ chapters: [ChapterRecord], _ bookmark: Bool, app: AppModel) async {
        try? await app.database.setBookmark(chapterIDs: chapters.compactMap(\.id), bookmark)
    }

    /// Marks every chapter before this one (in source order) as read, as J2K's "Mark previous as read".
    func markPreviousRead(_ chapter: ChapterRecord, app: AppModel) async {
        let previous = chapters.filter { $0.sourceOrder > chapter.sourceOrder && !$0.read }
        await setRead(previous, true, app: app)
    }
}

// MARK: Scanlator filter

extension MangaDetailsModel {
    /// The chapters the series shows, J2K's filtered scanlators taken out: what the list, the
    /// start/continue button, the counts and the bulk actions work on.
    var chapters: [ChapterRecord] {
        ScanlatorFilter.visible(allChapters, excluded: excludedScanlators)
    }

    var excludedScanlators: Set<String> {
        manga?.excludedScanlators ?? []
    }

    /// Every scanlator in the series' chapters, for the filter sheet.
    var scanlators: [String] {
        ScanlatorFilter.scanlators(in: allChapters)
    }

    /// How many of the series' scanlators are hidden, for the chapter header's hint.
    var hiddenScanlatorCount: Int {
        let excluded = excludedScanlators
        return excluded.isEmpty ? 0 : scanlators.count { excluded.contains($0) }
    }

    func setExcludedScanlators(_ excluded: Set<String>, app: AppModel) async {
        guard excluded != excludedScanlators else { return }
        // Shown at once; the database write changes only this column of the stored row.
        manga?.excludedScanlators = excluded
        do {
            try await app.database.setExcludedScanlators(excluded, mangaID: mangaID)
        } catch {
            self.error = error.localizedDescription
        }
    }
}
