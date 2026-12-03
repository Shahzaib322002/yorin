import MangaData
import Observation
import SwiftUI

/// The rows behind the Recents tab. History and updates page in as the list's end appears
/// (J2K's endless Recents); a search runs in the database, so it finds rows not loaded yet.
@MainActor
@Observable
final class RecentsModel {
    private(set) var history = RecentsPaging.Stream<HistoryEntry>()
    private(set) var updates = RecentsPaging.Stream<UpdateEntry>()
    private(set) var added: [MangaRecord] = []
    private(set) var chapters: [Int64: [ChapterRecord]] = [:]
    private(set) var trackedIDs: Set<Int64> = []
    private(set) var sourceNames: [Int64: String] = [:]
    private(set) var loaded = false
    /// The reading card's streak and weekly totals.
    private(set) var activity = ReadingActivity()
    /// A week or month that has ended with a recap not yet seen, for the "recap ready" card.
    private(set) var readyRecap: RecapPeriod?
    /// The search the loaded rows match.
    private(set) var query = ""
    private(set) var isLoadingMore = false
    /// Bumped by every reload, so a page that was loading for the old rows is dropped.
    private var generation = 0

    var input: RecentsLogic.Input {
        var input = RecentsLogic.Input()
        input.history = history.entries
        input.updates = updates.entries
        input.added = added
        input.chapters = chapters
        input.completeAfter = RecentsPaging.completeAfter(history: history, updates: updates)
        let aliases = TitleAliases.shared
        if !aliases.english.isEmpty {
            for title in input.history.map(\.manga.title) + input.updates.map(\.manga.title) + added.map(\.title) {
                if let english = aliases.englishTitle(title, kind: .manga) { input.englishTitles[title] = english }
            }
        }
        return input
    }

    /// Whether the view type has more rows to page in.
    func hasMore(for type: RecentsViewType, query: String) -> Bool {
        let paged = RecentsPaging.pagedStreams(type: type, query: query)
        return (paged.history && history.hasMore) || (paged.updates && updates.hasMore)
    }

    /// Changes in this tell the end-of-list row to ask for the next page.
    var depth: String {
        "\(generation)-\(history.entries.count)-\(updates.entries.count)"
    }

    /// Loads, or reloads, as deep as already loaded. A new `query` starts from the top.
    func load(app: AppModel, query: String? = nil) async {
        let database = app.database
        if let query, query != self.query {
            self.query = query
            history = .init()
            updates = .init()
        }
        generation += 1
        let generation = generation
        let search = self.query
        let historyLimit = history.reloadLimit
        let updatesLimit = updates.reloadLimit
        let log = await (try? database.readingLog()) ?? []
        let newHistory = await (try? database.historyUngrouped(limit: historyLimit, query: search)) ?? []
        let newUpdates = await (try? database.recentUpdates(limit: updatesLimit, query: search)) ?? []
        let newAdded = await (try? database.recentlyAdded(limit: 20, query: search)) ?? []
        let mangaIDs = Set(newHistory.compactMap(\.manga.id))
        let newChapters = await (try? database.chapters(mangaIDs: Array(mangaIDs))) ?? [:]
        let tracked = await (try? database.trackedMangaIDs()) ?? []
        // A cancelled load (the search changed meanwhile) may have read nothing; keep what's shown.
        guard generation == self.generation, !Task.isCancelled else { return }
        activity = ReadingActivity(entries: log, now: .now, calendar: .current)
        readyRecap = RecapReminder.ready(
            log: log,
            now: .now,
            calendar: RecapPeriod.calendar(),
            seen: RecapReminder.seen()
        )
        history.replace(with: newHistory, limit: historyLimit)
        updates.replace(with: newUpdates, limit: updatesLimit)
        added = newAdded
        chapters = newChapters
        trackedIDs = tracked
        await rememberSources(newHistory.map(\.manga) + newUpdates.map(\.manga), app: app)
        loaded = true
        scanDownloads(history: newHistory, updates: newUpdates, app: app)
    }

    /// Loads the next page of what the view type shows; for the all view, of the list that
    /// holds the others back.
    func loadMore(type: RecentsViewType, app: AppModel) async {
        guard loaded, !isLoadingMore else { return }
        let next = RecentsPaging.nextStream(history: history, updates: updates, type: type, query: query)
        guard next.history || next.updates else { return }
        isLoadingMore = true
        defer { isLoadingMore = false }
        let database = app.database
        let generation = generation
        let limit = RecentsPaging.pageSize
        if next.history {
            let page = try? await database.historyUngrouped(
                limit: limit,
                offset: history.entries.count,
                query: query
            )
            guard generation == self.generation else { return }
            guard let page else {
                // Scrolled away mid-load: try again when the end shows. Otherwise stop paging.
                if !Task.isCancelled {
                    history.hasMore = false
                }
                return
            }
            let newIDs = Set(page.compactMap(\.manga.id)).subtracting(chapters.keys)
            let newChapters = await (try? database.chapters(mangaIDs: Array(newIDs))) ?? [:]
            guard generation == self.generation, !Task.isCancelled else { return }
            chapters.merge(newChapters) { _, new in new }
            history.append(page, limit: limit)
            await rememberSources(page.map(\.manga), app: app)
            scanDownloads(history: page, updates: [], app: app)
        } else {
            let page = try? await database.recentUpdates(limit: limit, offset: updates.entries.count, query: query)
            guard generation == self.generation else { return }
            guard let page else {
                // Scrolled away mid-load: try again when the end shows. Otherwise stop paging.
                if !Task.isCancelled {
                    updates.hasMore = false
                }
                return
            }
            updates.append(page, limit: limit)
            await rememberSources(page.map(\.manga), app: app)
            scanDownloads(history: [], updates: page, app: app)
        }
    }

    private func rememberSources(_ manga: [MangaRecord], app: AppModel) async {
        for source in Set(manga.map(\.source)) where sourceNames[source] == nil {
            sourceNames[source] = await app.sourceName(id: source)
        }
    }

    /// Marks which shown chapters are on disk, one folder read per manga.
    private func scanDownloads(history: [HistoryEntry], updates: [UpdateEntry], app: AppModel) {
        var byManga: [Int64: (MangaRecord, [ChapterRecord])] = [:]
        for entry in updates {
            byManga[entry.manga.id ?? 0, default: (entry.manga, [])].1.append(entry.chapter)
        }
        for entry in history {
            let id = entry.manga.id ?? 0
            byManga[id] = (entry.manga, chapters[id] ?? [entry.chapter])
        }
        for (manga, chapters) in byManga.values {
            app.downloads.scan(chapters, manga: manga, sourceName: sourceNames[manga.source] ?? "")
        }
    }

    /// The recap card was opened or dismissed: don't offer that period again.
    func recapSeen() {
        if let readyRecap {
            RecapReminder.markSeen(readyRecap)
        }
        readyRecap = nil
    }

    func removeFromHistory(_ chapter: ChapterRecord, app: AppModel) async {
        guard let id = chapter.id else { return }
        try? await app.database.deleteHistory(chapterID: id)
        await load(app: app)
    }

    func removeAllHistory(of manga: MangaRecord, app: AppModel) async {
        guard let id = manga.id else { return }
        try? await app.database.deleteHistory(mangaID: id)
        await load(app: app)
    }

    /// J2K's "Clear history".
    func clearHistory(app: AppModel) async {
        try? await app.database.deleteAllHistory()
        await load(app: app)
    }

    func setRead(_ chapters: [ChapterRecord], _ read: Bool, app: AppModel) async {
        Haptics.play(.toggle)
        let finishedAt = read ? HabitStore.finishTime(markingRead: chapters.count) : nil
        try? await app.database.setRead(chapterIDs: chapters.compactMap(\.id), read, finishedAt: finishedAt)
        if read {
            app.tracking.chaptersMarkedRead(chapters, app: app)
            await HabitStore.shared.refresh(database: app.database)
        }
        await load(app: app)
    }
}
