import ExtensionRuntime
import Foundation
import MangaCore
import MangaData
import Observation
import SourceRuntime
import UIKit

/// What the viewer shows: pages, and transitions between chapters (J2K's `ChapterTransition`).
enum ReaderItem: Identifiable, Equatable {
    case page(ReaderPage)
    /// The end of `from`; `to` is the next chapter, or nil at the last one.
    case transition(from: ChapterRecord, to: ChapterRecord?)

    var id: String {
        switch self {
        case let .page(page): page.id
        case let .transition(from, _): "transition-\(from.id ?? 0)"
        }
    }

    static func == (lhs: ReaderItem, rhs: ReaderItem) -> Bool {
        lhs.id == rhs.id
    }
}

/// State of J2K's reader (`ReaderViewModel`): the chapters in reading order, the pages loaded so
/// far, the current position, and saving progress and history.
@MainActor
@Observable
final class ReaderModel {
    let mangaID: Int64
    private(set) var manga: MangaRecord?
    private(set) var source: (any Source)?
    /// Every chapter, oldest first.
    private(set) var chapters: [ChapterRecord] = []
    private(set) var items: [ReaderItem] = []
    /// The chapter of the item being shown.
    private(set) var currentChapter: ChapterRecord?
    private(set) var currentPageIndex = 0
    private(set) var currentPageCount = 0
    private(set) var error: String?
    /// Chapters whose pages are being fetched, for the transition page's spinner.
    private(set) var loadingChapters: Set<Int64> = []
    /// Why a chapter's pages could not be loaded, for the transition page's retry.
    private(set) var chapterErrors: [Int64: String] = [:]
    var scrollTarget: String?
    /// A short note to show over the pages, such as whether a finished chapter synced to trackers.
    var toast: String?
    /// The Reading plan's "that's N of this series today" card.
    var nudge: PlanNudge?
    /// The page long-pressed, for J2K's page actions (share, save, screenshots).
    var pressedPage: ReaderPage?
    /// The page being bookmarked, while its note is asked for.
    var bookmarkingPage: ReaderPage?
    /// Bumped each time a chapter's end (its transition) is reached, for the sleep timer.
    private(set) var chapterEndsReached = 0

    /// What pages are decoded for (`PageDownsample`); nil decodes them whole.
    @ObservationIgnored private(set) var decodeTarget: PageDecodeTarget?
    private var loadedChapters: Set<Int64> = []
    private(set) var sourceName = ""
    private weak var downloads: DownloadManager?
    private var readingSince = Date()
    /// Active reading time, idle stretches left out, for reading time per day.
    @ObservationIgnored private var clock = ReadingClock()
    private var preloadSize = 6
    private var incognito = false
    private var removeAfterReadSlots = -1
    /// Chapters already sent to trackers this session, so going back and forth over the last
    /// page does not sync (and toast) again.
    private var syncedChapters: Set<Int64> = []
    /// Progress writes, at most every few seconds (`ProgressWriteThrottle`).
    @ObservationIgnored private var progressThrottle = ProgressWriteThrottle()
    /// The page read last that is not written yet, with its chapter's last page index.
    @ObservationIgnored private var pendingProgress: (page: ReaderPage, last: Int)?
    @ObservationIgnored private var progressFlush: Task<Void, Never>?
    /// Chapters whose finish was already celebrated, so the transition page cheers once.
    @ObservationIgnored private var celebratedChapters: Set<Int64> = []
    /// The chapter last shared with the account's other devices (Continue on).
    @ObservationIgnored private var sharedChapterID: Int64?
    /// Discord presence: when this reader opened (the activity's start), the manga's AniList id (0: none, read once)
    /// and whether the reader closed (a lookup still running must not put the activity back).
    @ObservationIgnored private var presenceOpenedAtMs: Int64?
    @ObservationIgnored private var presenceAniListID: Int64?
    @ObservationIgnored private var presenceClosed = false
    /// The chapter the chapter buttons asked for, until its pages show: a second tap moves on from it.
    private(set) var openingChapter: ChapterRecord?
    /// Bumped by `open`, so a load it replaced drops its pages instead of adding them to the new chapter's.
    @ObservationIgnored private var generation = 0

    /// Where the chapter buttons and keys count from: the chapter being opened, else the one shown.
    var navigationChapter: ChapterRecord? {
        openingChapter ?? currentChapter
    }

    /// True the first time `chapter`'s transition page shows this session.
    func celebrateFinishing(_ chapter: ChapterRecord) -> Bool {
        guard let id = chapter.id else { return false }
        return celebratedChapters.insert(id).inserted
    }

    init(mangaID: Int64) {
        self.mangaID = mangaID
    }

    var readingMode: ReadingMode = .rightToLeft

    func start(chapterID: Int64, app: AppModel, preferences: AppPreferences) async {
        preloadSize = preferences.readerPreloadSize
        incognito = preferences.incognitoMode
        removeAfterReadSlots = preferences.removeAfterReadSlots
        manga = try? await app.database.manga(id: mangaID)
        guard let manga else { return }
        source = app.catalog(id: manga.source)
        sourceName = await app.sourceName(id: manga.source)
        downloads = app.downloads
        readingMode = ReadingMode.effective(viewerFlags: manga.viewerFlags, default: preferences.defaultReadingMode)
        clock.resume(at: .now)
        // The excluded scanlators' chapters are skipped by next and previous, as J2K's
        // `filterChaptersForReader`, except the one being opened.
        let stored = await (try? app.database.chapters(mangaID: mangaID)) ?? []
        chapters = ScanlatorFilter.visible(stored, manga: manga, keeping: chapterID)
            .sorted { $0.sourceOrder > $1.sourceOrder }
        guard let chapter = chapters.first(where: { $0.id == chapterID }) else {
            error = "Chapter not found."
            return
        }
        await load(chapter)
        // Resume where the reader stopped, as J2K does for unfinished chapters, or at the page
        // another device handed off.
        let resume = app.continuity.takeResumePage(chapterID: chapterID) ?? (chapter.read ? 0 : chapter.lastPageRead)
        if case let .page(page)? = items
            .first(where: {
                if case let .page(page) = $0 {
                    page.index == resume
                } else {
                    false
                }
            }) {
            scrollTarget = page.id
        }
    }

    /// Loads a chapter's page list and appends it (with its end transition) to the items.
    /// Downloaded chapters read from disk, as J2K's `ChapterLoader` prefers downloads.
    private func load(_ chapter: ChapterRecord) async {
        guard let id = chapter.id, !loadedChapters.contains(id) else { return }
        let started = generation
        loadedChapters.insert(id)
        loadingChapters.insert(id)
        chapterErrors[id] = nil
        defer { loadingChapters.remove(id) }
        do {
            let readerPages: [ReaderItem]
            if let manga, let files = downloads?.localPages(chapter, manga: manga, sourceName: sourceName) {
                readerPages = files.enumerated().map { index, file in
                    .page(ReaderPage(chapterID: id, page: Page(index: index), localURL: file))
                }
            } else {
                guard let source
                else {
                    throw SourceError.unsupported("This chapter is not downloaded and its extension is not installed.")
                }
                let pages: [Page]
                do {
                    pages = try await source.pages(chapter.sChapter)
                    guard !pages.isEmpty else { throw SourceError.parsing("No pages found") }
                    SourceHealthMonitor.shared.record(source.id, .pages)
                } catch {
                    SourceHealthMonitor.shared.record(source.id, .pages, error: error)
                    throw error
                }
                readerPages = pages.map { .page(ReaderPage(chapterID: id, page: $0)) }
            }
            // `open` moved to another chapter while this was fetched: these pages belong to the old run.
            guard started == generation else { return }
            for case let .page(page) in readerPages {
                page.decodeTarget = decodeTarget
            }
            items += readerPages + [.transition(from: chapter, to: next(after: chapter))]
            if currentChapter == nil {
                currentChapter = chapter
                currentPageCount = readerPages.count
            }
            error = nil
        } catch {
            guard started == generation else { return }
            loadedChapters.remove(id)
            chapterErrors[id] = error.localizedDescription
            if items.isEmpty {
                self.error = error.localizedDescription
            }
        }
    }

    /// Whether a chapter's pages are already in the reader.
    func isLoaded(_ chapter: ChapterRecord) -> Bool {
        chapter.id.map(loadedChapters.contains) ?? false && !loadingChapters.contains(chapter.id ?? -1)
    }

    func isDownloaded(_ chapter: ChapterRecord) -> Bool {
        guard let manga else { return false }
        return downloads?.localPages(chapter, manga: manga, sourceName: sourceName) != nil
    }

    /// Where a chapter would be read from and its page count when known (its pages are in the
    /// reader, or it is downloaded), for the long strip's transition card.
    func handoff(for chapter: ChapterRecord) -> (availability: ChapterHandoff.Availability, pages: Int?) {
        let files = manga.flatMap { downloads?.localPages(chapter, manga: $0, sourceName: sourceName) }
        var pages = files?.count
        if let id = chapter.id, isLoaded(chapter) {
            pages = items.count {
                if case let .page(page) = $0 {
                    page.chapterID == id
                } else {
                    false
                }
            }
        }
        let availability: ChapterHandoff.Availability = if manga?.source == LocalSource.sourceID {
            .onDevice
        } else if files != nil {
            .downloaded
        } else {
            .online
        }
        return (availability, pages)
    }

    /// Tries a chapter that failed to load again (the transition page's Retry).
    func retryChapter(_ chapter: ChapterRecord) {
        Task { await load(chapter) }
    }

    /// J2K's missing chapters warning: whole chapter numbers skipped between two chapters.
    nonisolated static func missingChapters(from: ChapterRecord, to: ChapterRecord) -> Int {
        guard from.chapterNumber > 0, to.chapterNumber > 0 else { return 0 }
        return max(0, Int(to.chapterNumber.rounded(.down) - from.chapterNumber.rounded(.down)) - 1)
    }

    func next(after chapter: ChapterRecord) -> ChapterRecord? {
        guard let index = chapters.firstIndex(where: { $0.id == chapter.id }),
              index + 1 < chapters.count else { return nil }
        return chapters[index + 1]
    }

    func previous(before chapter: ChapterRecord) -> ChapterRecord? {
        guard let index = chapters.firstIndex(where: { $0.id == chapter.id }), index > 0 else { return nil }
        return chapters[index - 1]
    }

    /// Called by the viewer when an item becomes the one being read.
    func didShow(_ item: ReaderItem, app: AppModel) async {
        switch item {
        case let .page(page):
            DownloadAhead.pageShown(chapterID: page.chapterID, manga: manga, chapters: chapters, app: app)
            if page.chapterID != currentChapter?.id, let chapter = chapters.first(where: { $0.id == page.chapterID }) {
                await finishReading(app: app)
                currentChapter = chapter
                currentPageCount = items
                    .count {
                        if case let .page(other) = $0 {
                            other.chapterID == page.chapterID
                        } else {
                            false
                        }
                    }
            }
            let chapterChanged = page.chapterID != sharedChapterID
            presenceClosed = false
            currentPageIndex = page.index
            clock.activity(at: .now, calendar: .current)
            preload(around: page)
            await saveProgress(page: page, app: app)
            shareNowPlaying(app: app, immediately: chapterChanged)
        case let .transition(_, next):
            chapterEndsReached += 1
            if let next {
                await load(next)
            }
        }
    }

    /// The reader closed: Discord presence clears (`docs/discord-presence.md`).
    func closePresence(app: AppModel) {
        presenceClosed = true
        app.discord.stop()
    }

    /// Discord Rich Presence: the chapter and page being read. Not in incognito, and not with an NSFW source.
    private func sharePresence(app: AppModel, manga: MangaRecord, chapter: ChapterRecord, immediately: Bool) {
        guard app.discord.enabled else { return }
        let openedAt = presenceOpenedAtMs ?? Int64(Date().timeIntervalSince1970 * 1000)
        presenceOpenedAtMs = openedAt
        var event = DiscordPresence.Event(kind: .manga, title: manga.title)
        event.episode = chapter.isRecognizedNumber ? chapter.chapterNumber : nil
        event.unitTitle = chapter.name
        event.page = currentPageIndex + 1
        event.pageCount = currentPageCount
        event.openedAtMs = openedAt
        event.cover = manga.thumbnailURL
        event.adult = DiscordPresence
            .looksAdult(genres: manga.genre) || ((source as? any InstalledSource)?.isNSFW ?? false)
        let mangaID = manga.id
        Task { [weak self] in
            guard let self else { return }
            if presenceAniListID == nil, let mangaID {
                let tracks = await (try? app.database.tracks(mangaID: mangaID)) ?? []
                presenceAniListID = tracks.first { $0.syncID == TrackerID.aniList.rawValue }?.mediaID ?? 0
            }
            guard !presenceClosed else { return }
            event.anilistId = presenceAniListID.flatMap { $0 > 0 ? $0 : nil }
            app.discord.update(event, debounced: !immediately)
        }
    }

    /// Continue on: the chapter and page being read, for the account's other devices. Not in incognito.
    func shareNowPlaying(app: AppModel, immediately: Bool) {
        guard !incognito, let manga, let chapter = currentChapter, currentPageCount > 0 else { return }
        sharedChapterID = chapter.id
        sharePresence(app: app, manga: manga, chapter: chapter, immediately: immediately)
        let finished = next(after: chapter) == nil && currentPageIndex >= currentPageCount - 1
        app.nowPlaying.shareReading(
            app.nowPlaying.readingRecord(
                manga: manga,
                chapter: chapter,
                page: currentPageIndex,
                pageCount: currentPageCount,
                sourceName: sourceName,
                finished: finished
            ),
            immediately: immediately || finished
        )
    }

    private func preload(around current: ReaderPage) {
        guard let position = items.firstIndex(of: .page(current)) else { return }
        // Fetch the next chapter a few pages before the end, as J2K does, so reading on is seamless.
        if current.chapterID == currentChapter?.id, current.index >= currentPageCount - 5,
           let chapter = currentChapter, let next = next(after: chapter) {
            Task { await load(next) }
        }
        let source = source
        let window = position ... min(items.count - 1, position + preloadSize)
        for index in window {
            if case let .page(page) = items[index] {
                Task { await page.load(from: source) }
            }
        }
        // Keep memory bounded: drop images well behind or ahead of the reader, and the farthest
        // ones past the budget (very large pages), never those being preloaded.
        var loaded: [(page: ReaderPage, cost: (distance: Int, bytes: Int))] = []
        for (index, item) in items.enumerated() {
            guard case let .page(page) = item else { continue }
            if abs(index - position) > preloadSize + 6 {
                page.unload()
            } else if page.state == .ready {
                // Pages behind count a little farther than those ahead, which are read next.
                let distance = index < position ? (position - index) * 2 : index - position
                loaded.append((page, (distance, page.imageBytes)))
            }
        }
        let free = PageMemoryBudget.pagesToFree(
            loaded.map(\.cost),
            keep: preloadSize,
            limit: PageMemoryBudget.limit()
        )
        for index in free {
            loaded[index].page.unload()
        }
    }

    /// Decodes pages for `target` from now on (the reader's size, side padding or mode changed).
    /// Pages already decoded smaller than a notably larger target are decoded again.
    func setDecodeTarget(_ target: PageDecodeTarget?) {
        guard target != decodeTarget else { return }
        decodeTarget = target
        let source = source
        for case let .page(page) in items {
            page.decodeTarget = target
            if page.needsRedecode {
                Task { await page.redecode(from: source) }
            }
        }
    }

    func retry(_ page: ReaderPage) {
        Task { [source] in await page.load(from: source) }
    }

    private func saveProgress(page: ReaderPage, app: AppModel) async {
        let last = currentPageCount - 1
        if page.index >= last {
            app.sync.chapterFinished(app: app)
            removeDownloadAfterReading(chapterID: page.chapterID, app: app)
            if !incognito, !syncedChapters.contains(page.chapterID),
               let chapter = chapters.first(where: { $0.id == page.chapterID }) {
                syncedChapters.insert(page.chapterID)
                let results = await app.tracking.chapterRead(
                    mangaID: mangaID,
                    chapterNumber: chapter.chapterNumber,
                    app: app
                )
                if results.contains(where: { $0.error != nil }) {
                    syncedChapters.remove(page.chapterID)
                }
                if let message = TrackSyncResult.message(for: results) {
                    Haptics.play(Haptics.event(forSyncFailures: results.count { $0.error != nil }))
                    toast = message
                }
            }
        }
        switch progressThrottle.decide(at: .now, force: page.index >= last) {
        case .now:
            pendingProgress = nil
            await writeProgress(page: page, last: last, app: app)
        case let .later(delay):
            pendingProgress = (page, last)
            guard progressFlush == nil else { return }
            progressFlush = Task { [weak self] in
                try? await Task.sleep(for: .seconds(delay))
                guard !Task.isCancelled else { return }
                // Not cancelled by the flush below, which would cancel the write too.
                self?.progressFlush = nil
                await self?.flushProgress(app: app)
            }
        }
    }

    /// Writes the page read last when it is not written yet.
    func flushProgress(app: AppModel) async {
        progressFlush?.cancel()
        progressFlush = nil
        guard let (page, last) = pendingProgress else { return }
        pendingProgress = nil
        progressThrottle.wrote(at: .now)
        await writeProgress(page: page, last: last, app: app)
    }

    private func writeProgress(page: ReaderPage, last: Int, app: AppModel) async {
        let finished = await (try? app.database.setProgress(
            chapterID: page.chapterID,
            lastPageRead: page.index,
            pagesLeft: max(0, last - page.index),
            read: page.index >= last,
            finishedAt: incognito ? nil : .now
        )) ?? false
        ReadingPositionSync.pageSaved(app: app)
        if finished {
            await HabitStore.shared.refresh(database: app.database)
            let followUp = await HabitPlan.shared.afterFinishing(app: app, manga: manga, wantsToast: toast == nil)
            toast = followUp.toast ?? toast
            nudge = followUp.nudge ?? nudge
        }
    }

    /// J2K's "remove after read": once a chapter is finished, delete the download `slots`
    /// chapters back in reading order (0 = the chapter just finished).
    private func removeDownloadAfterReading(chapterID: Int64, app: AppModel) {
        guard removeAfterReadSlots >= 0, let manga,
              let index = chapters.firstIndex(where: { $0.id == chapterID }), index - removeAfterReadSlots >= 0
        else { return }
        app.downloads.delete([chapters[index - removeAfterReadSlots]], manga: manga, sourceName: sourceName)
    }

    /// Records history for the chapter being left (unless incognito), as J2K on page change.
    func finishReading(app: AppModel) async {
        await save(leaving(), app: app)
    }

    /// What the chapter being left still has to save, taken at once so the reader can move on before it is written.
    private struct Leaving {
        var progress: (page: ReaderPage, last: Int)?
        var chapterID: Int64?
        var spent: Millis = 0
        var readingTime: [String: Millis] = [:]
    }

    private func leaving() -> Leaving {
        progressFlush?.cancel()
        progressFlush = nil
        var left = Leaving(progress: pendingProgress)
        if pendingProgress != nil {
            pendingProgress = nil
            progressThrottle.wrote(at: .now)
        }
        if let id = currentChapter?.id, !incognito {
            left.chapterID = id
            left.spent = Millis(Date().timeIntervalSince(readingSince) * 1000)
            readingSince = Date()
            left.readingTime = clock.takePending()
        }
        return left
    }

    private func save(_ left: Leaving, app: AppModel) async {
        if let (page, last) = left.progress {
            await writeProgress(page: page, last: last, app: app)
        }
        guard let id = left.chapterID else { return }
        try? await app.database.recordRead(chapterID: id, timeRead: left.spent)
        try? await app.database.addReadingTime(left.readingTime)
    }

    /// Stops the active reading clock (the app went away or the reader closed).
    func pauseReadingClock() {
        clock.pause(at: .now, calendar: .current)
    }

    /// Restarts the reading clock when the reader comes back to the foreground, so time spent
    /// with the app in the background or the phone locked isn't counted (J2K pauses on onPause).
    func resumeReadingClock() {
        readingSince = Date()
        clock.resume(at: .now)
    }

    /// Jumps to a page of the current chapter (the slider).
    func jump(toPage index: Int) {
        guard let chapterID = currentChapter?.id else { return }
        scrollTarget = "\(chapterID)-\(index)"
    }

    /// Opens another chapter from scratch (the chapter buttons and chapter list).
    ///
    /// The chapter being left is saved alongside, not first: waiting for its progress, history and the reading
    /// plan held the next chapter back by seconds, and a second tap then counted from the old chapter again.
    /// Pages already fetched for `chapter` (read ahead near the end) are kept instead of fetched again.
    func open(_ chapter: ChapterRecord, app: AppModel) async {
        guard let id = chapter.id else { return }
        let left = leaving()
        Task { await save(left, app: app) }
        generation += 1
        openingChapter = chapter
        let fetched = items.filter {
            if case let .page(page) = $0 {
                page.chapterID == id
            } else {
                false
            }
        }
        items = []
        loadedChapters = []
        currentChapter = nil
        currentPageIndex = 0
        if fetched.isEmpty {
            let started = generation
            await load(chapter)
            guard started == generation else { return }
        } else {
            loadedChapters.insert(id)
            items = fetched + [.transition(from: chapter, to: next(after: chapter))]
            currentChapter = chapter
            currentPageCount = fetched.count
            error = nil
        }
        openingChapter = nil
        scrollTarget = items.first?.id
    }

    /// Bookmarks or unbookmarks a chapter, and updates the reader's copy so the menu and the
    /// chapter list show the change at once.
    func toggleBookmark(_ chapter: ChapterRecord, app: AppModel) async {
        guard let id = chapter.id else { return }
        let bookmark = !(chapters.first { $0.id == id }?.bookmark ?? chapter.bookmark)
        do {
            try await app.database.setBookmark(chapterIDs: [id], bookmark)
        } catch {
            return
        }
        if let index = chapters.firstIndex(where: { $0.id == id }) {
            chapters[index].bookmark = bookmark
        }
        if currentChapter?.id == id {
            currentChapter?.bookmark = bookmark
        }
    }

    /// The chapter's page on the source's site, for "Open in WebView".
    func webURL(for chapter: ChapterRecord, app: AppModel) -> URL? {
        guard let manga else { return nil }
        return Self.webURL(chapterURL: chapter.url, baseURL: app.source(id: manga.source)?.baseURL)
    }

    /// Chapter URLs are usually relative to the source's site, as J2K's `getChapterUrl`.
    nonisolated static func webURL(chapterURL: String, baseURL: String?) -> URL? {
        if chapterURL.hasPrefix("http://") || chapterURL.hasPrefix("https://") {
            return URL(string: chapterURL)
        }
        guard let baseURL, !baseURL.isEmpty else { return nil }
        let base = baseURL.hasSuffix("/") ? String(baseURL.dropLast()) : baseURL
        let path = chapterURL.hasPrefix("/") ? chapterURL : "/" + chapterURL
        return URL(string: base + path)
    }

    /// The series' own reader settings (J2K's viewer flags, with this app's extra fields).
    var seriesFlags: SeriesReaderFlags {
        SeriesReaderFlags(viewerFlags: manga?.viewerFlags ?? 0)
    }

    /// Sets the series' reading mode (J2K's per-series viewer); `.default` follows the app default.
    func setReadingMode(_ mode: ReadingMode, app: AppModel, preferences: AppPreferences) async {
        var flags = seriesFlags
        flags.readingMode = mode
        await setSeriesFlags(flags, app: app, preferences: preferences)
    }

    /// Saves the series' own reader settings and switches to the reading mode they lead to.
    func setSeriesFlags(_ flags: SeriesReaderFlags, app: AppModel, preferences: AppPreferences) async {
        guard var manga else { return }
        manga.viewerFlags = flags.applied(to: manga.viewerFlags)
        readingMode = ReadingMode.effective(viewerFlags: manga.viewerFlags, default: preferences.defaultReadingMode)
        // Shown at once; the database catches up.
        self.manga = manga
        if let saved = try? await app.database.save(manga) {
            self.manga = saved
        }
    }

    /// Follows a change of the app's default reading mode while the series has none of its own.
    func defaultReadingModeChanged(_ preferences: AppPreferences) {
        readingMode = ReadingMode.effective(
            viewerFlags: manga?.viewerFlags ?? 0,
            default: preferences.defaultReadingMode
        )
    }
}
