import Foundation
import MangaCore
import MangaData
import Observation

extension TVModel: TrackingDatabaseHost {}

/// The reading choices the TV keeps. The default direction uses the key iOS stores it under.
enum TVReaderSettings {
    static let defaultModeKey = "pref_default_reading_mode_key"

    /// The directions the remote offers, in the order the overlay cycles them.
    static let modes: [ReadingMode] = [.rightToLeft, .leftToRight, .vertical, .webtoon]

    static var defaultMode: ReadingMode {
        get {
            ReadingMode(rawValue: UserDefaults.standard.object(forKey: defaultModeKey) as? Int ?? 2) ?? .rightToLeft
        }
        set { UserDefaults.standard.set(newValue.rawValue, forKey: defaultModeKey) }
    }

    static func title(_ mode: ReadingMode) -> String {
        mode.isWebtoon ? "Long strip" : mode.title
    }
}

/// The TV reader's state: the chapters in reading order, the pages of the one being read, the position in it, and
/// saving progress, history and tracker updates to the same tables the iOS reader writes.
@MainActor
@Observable
final class TVReaderModel {
    enum Phase: Equatable {
        case loading, ready
        case failed(String)
    }

    /// The long strip's page width, in points.
    static let stripWidth: CGFloat = 1280

    let mangaID: Int64
    private(set) var manga: MangaRecord?
    private(set) var phase = Phase.loading
    /// Every readable chapter, oldest first.
    private(set) var chapters: [ChapterRecord] = []
    private(set) var current: ChapterRecord?
    private(set) var pages: [TVReaderPage] = []
    private(set) var pageIndex = 0
    private(set) var mode = ReadingMode.rightToLeft
    /// The last chapter was finished: "You're up to date".
    private(set) var endReached = false
    /// A short note over the pages: the next chapter's name, whether trackers were updated.
    private(set) var toast: String?
    /// Bumped when a different chapter's pages are shown, so the strip starts at its top.
    private(set) var chapterRevision = 0
    /// The page the strip should scroll to when a chapter opens.
    private(set) var startPage = 0

    @ObservationIgnored private var app: TVModel?
    @ObservationIgnored private var source: (any Source)?
    @ObservationIgnored private var target: TVPageTarget?
    @ObservationIgnored private var viewSize = CGSize(width: 1920, height: 1080)
    @ObservationIgnored private var viewScale: CGFloat = 1
    @ObservationIgnored private var upcoming: (chapterID: Int64, pages: [TVReaderPage])?
    @ObservationIgnored private var throttle = ProgressWriteThrottle()
    @ObservationIgnored private var pending: (page: TVReaderPage, last: Int)?
    @ObservationIgnored private var flushTask: Task<Void, Never>?
    @ObservationIgnored private var toastTask: Task<Void, Never>?
    @ObservationIgnored private var readingSince = Date()
    @ObservationIgnored private var synced: Set<Int64> = []
    @ObservationIgnored private var started = false
    /// How many pages ahead are fetched and decoded.
    private let ahead = 4

    init(mangaID: Int64) {
        self.mangaID = mangaID
    }

    var isStrip: Bool {
        mode.isWebtoon
    }

    var flow: ReaderFlow {
        switch mode {
        case .leftToRight: .leftToRight
        case .vertical: .vertical
        default: .rightToLeft
        }
    }

    var nextChapter: ChapterRecord? {
        current.flatMap { chapter in
            chapters.firstIndex { $0.id == chapter.id }.flatMap { $0 + 1 < chapters.count ? chapters[$0 + 1] : nil }
        }
    }

    var previousChapter: ChapterRecord? {
        current.flatMap { chapter in
            chapters.firstIndex { $0.id == chapter.id }.flatMap { $0 > 0 ? chapters[$0 - 1] : nil }
        }
    }

    // MARK: Opening

    func start(chapterID: Int64, app: TVModel) async {
        guard !started else { return }
        started = true
        self.app = app
        await app.manga.start()
        guard let record = try? await app.database.manga(id: mangaID) else {
            phase = .failed("This title is no longer in your library.")
            return
        }
        manga = record
        source = app.manga.source(id: record.source)
        mode = ReadingMode.effective(viewerFlags: record.viewerFlags, default: TVReaderSettings.defaultMode)
        #if DEBUG
            if TVSeed.enabled, let name = TVSeed.value("-tvMangaMode") {
                mode = ["rtl": .rightToLeft, "ltr": .leftToRight, "vertical": .vertical, "webtoon": .webtoon][name] ??
                    mode
            }
        #endif
        let stored = await (try? app.database.chapters(mangaID: mangaID)) ?? []
        chapters = ScanlatorFilter.visible(stored, manga: record, keeping: chapterID)
            .sorted { $0.sourceOrder > $1.sourceOrder }
        guard let chapter = chapters.first(where: { $0.id == chapterID }) else {
            phase = .failed("Chapter not found.")
            return
        }
        await open(chapter, at: .resume)
    }

    enum Start {
        case resume, first, last
    }

    /// Opens a chapter: its page list, then the page to start on. A chapter fetched ahead opens at once.
    func open(_ chapter: ChapterRecord, at start: Start) async {
        guard let app, let id = chapter.id else { return }
        await finishReading()
        let first = current == nil
        if first {
            phase = .loading
        }
        endReached = false
        let list: [TVReaderPage]
        // A prefetch still in flight holds an empty list: fetch instead of opening a blank chapter.
        if let upcoming, upcoming.chapterID == id, !upcoming.pages.isEmpty {
            list = upcoming.pages
        } else {
            do {
                list = try await pageList(chapter)
            } catch {
                if first {
                    phase = .failed(TVPlayerModel.text(error))
                } else {
                    show(toast: "Couldn't open \(chapter.name). \(TVPlayerModel.text(error))")
                }
                return
            }
        }
        upcoming = nil
        let fresh = await (try? app.database.chapters(mangaID: mangaID))?.first { $0.id == id } ?? chapter
        for page in list {
            page.target = target
        }
        pages = list
        current = fresh
        readingSince = Date()
        let index: Int = switch start {
        case .first: 0
        case .last: max(0, list.count - 1)
        case .resume: fresh.read ? 0 : min(max(0, fresh.lastPageRead), max(0, list.count - 1))
        }
        pageIndex = index
        startPage = index
        chapterRevision += 1
        phase = .ready
        if !first {
            show(toast: fresh.name)
        }
        didShow(index)
    }

    private func pageList(_ chapter: ChapterRecord) async throws -> [TVReaderPage] {
        guard let source else { throw SourceError.unsupported("The source for this title is not installed.") }
        let pages = try await source.pages(chapter.sChapter)
        guard !pages.isEmpty else { throw SourceError.parsing("No pages found") }
        return pages.map { TVReaderPage(chapterID: chapter.id ?? 0, page: $0) }
    }

    // MARK: Size

    /// Tells the reader the size it is shown at, so pages decode no larger than that.
    func configure(size: CGSize, scale: CGFloat) {
        viewSize = size
        viewScale = scale
        let pixels = min(max(scale, 1), 2)
        let next = isStrip
            ? TVPageTarget(width: (Self.stripWidth * min(pixels, 1.5)).rounded())
            : TVPageTarget(width: (size.width * pixels).rounded(), height: (size.height * pixels).rounded())
        guard next != target else { return }
        target = next
        for page in pages {
            page.target = next
            if page.isLoaded {
                // Shown at another size now: decoded again when it is next needed.
                page.unload()
            }
        }
        if phase == .ready {
            ensureLoaded(around: pageIndex)
        }
    }

    // MARK: Turning

    /// Paged: one page forward or back. Past the last page the next chapter opens; before the first, the previous.
    func turn(by step: Int) async {
        guard phase == .ready, step != 0 else { return }
        let target = pageIndex + step
        if target >= pages.count {
            await advance()
        } else if target < 0 {
            if let previous = previousChapter {
                await open(previous, at: .last)
            }
        } else {
            show(page: target)
        }
    }

    /// The next chapter, or the end of the manga.
    func advance() async {
        if let next = nextChapter {
            await open(next, at: .first)
        } else {
            // Make sure the last page counts as read, then say so.
            if let page = pages.last {
                await saveProgress(page: page, last: pages.count - 1, chapter: current, force: true)
            }
            endReached = true
        }
    }

    func goPrevious() async {
        if let previous = previousChapter {
            await open(previous, at: .first)
        }
    }

    func show(page index: Int) {
        guard pages.indices.contains(index), index != pageIndex else { return }
        pageIndex = index
        didShow(index)
    }

    /// The strip's window moved onto `index`.
    func stripShowing(page index: Int) {
        show(page: index)
    }

    private func didShow(_ index: Int) {
        guard pages.indices.contains(index) else { return }
        ensureLoaded(around: index)
        if index >= pages.count - 3 {
            prepareNext()
        }
        // The page count and chapter are taken now: a chapter switch may run before the task does.
        let page = pages[index]
        let last = pages.count - 1
        let chapter = current
        Task { await saveProgress(page: page, last: last, chapter: chapter, force: false) }
    }

    // MARK: Loading pages

    /// Fetches the pages to read next and frees the ones far behind.
    func ensureLoaded(around index: Int, behind: Int = 1, ahead: Int? = nil) {
        guard !pages.isEmpty else { return }
        let reach = ahead ?? self.ahead
        let window = max(0, index - behind) ... min(pages.count - 1, index + reach)
        let source = source
        for page in pages[window] {
            Task { await page.load(from: source) }
        }
        let keep = max(0, index - behind - 2) ... min(pages.count - 1, index + reach + 2)
        for (offset, page) in pages.enumerated() where !keep.contains(offset) {
            page.unload()
        }
    }

    /// Retries a page that failed.
    func retry(_ page: TVReaderPage) {
        page.retry()
        let source = source
        Task { await page.load(from: source) }
    }

    /// The next chapter's page list, and its first pages, so reading on is seamless.
    private func prepareNext() {
        guard let next = nextChapter, let id = next.id, upcoming?.chapterID != id else { return }
        upcoming = (id, [])
        Task {
            guard let list = try? await pageList(next) else {
                if upcoming?.chapterID == id {
                    upcoming = nil
                }
                return
            }
            guard upcoming?.chapterID == id else { return }
            for page in list {
                page.target = target
            }
            upcoming = (id, list)
            let source = source
            for page in list.prefix(2) {
                Task { await page.load(from: source) }
            }
        }
    }

    // MARK: Progress

    private func saveProgress(page: TVReaderPage, last: Int, chapter: ChapterRecord?, force: Bool) async {
        guard let app else { return }
        if page.index >= last, let chapter, let id = chapter.id, !synced.contains(id) {
            synced.insert(id)
            let results = await app.tracking.chapterRead(
                mangaID: mangaID,
                chapterNumber: chapter.chapterNumber,
                app: app
            )
            if results.contains(where: { $0.error != nil }) {
                synced.remove(id)
            }
            if let message = TrackSyncResult.message(for: results) {
                show(toast: message)
            }
        }
        switch throttle.decide(at: .now, force: force || page.index >= last) {
        case .now:
            pending = nil
            await write(page: page, last: last)
        case let .later(delay):
            pending = (page, last)
            guard flushTask == nil else { return }
            flushTask = Task { [weak self] in
                try? await Task.sleep(for: .seconds(delay))
                guard !Task.isCancelled else { return }
                self?.flushTask = nil
                await self?.flushProgress()
            }
        }
    }

    func flushProgress() async {
        flushTask?.cancel()
        flushTask = nil
        guard let (page, last) = pending else { return }
        pending = nil
        throttle.wrote(at: .now)
        await write(page: page, last: last)
    }

    private func write(page: TVReaderPage, last: Int) async {
        guard let app else { return }
        _ = try? await app.database.setProgress(
            chapterID: page.chapterID,
            lastPageRead: page.index,
            pagesLeft: max(0, last - page.index),
            read: page.index >= last,
            finishedAt: .now
        )
    }

    /// History for the chapter being left, as the iOS reader writes it.
    func finishReading() async {
        await flushProgress()
        guard let app, let id = current?.id else { return }
        let spent = Millis(min(Date().timeIntervalSince(readingSince), 3600) * 1000)
        readingSince = Date()
        try? await app.database.recordRead(chapterID: id, timeRead: spent)
    }

    /// The reader is closing.
    func close() async {
        await finishReading()
        for page in pages {
            page.unload()
        }
    }

    // MARK: Direction

    /// The next direction in the overlay's cycle; saved on the series, as the iOS reader saves its own.
    func cycleMode() async {
        guard var record = manga, let app else { return }
        let order = TVReaderSettings.modes
        let index = order.firstIndex { $0 == mode || ($0 == .webtoon && mode.isWebtoon) } ?? 0
        let next = order[(index + 1) % order.count]
        let flags = record.viewerFlags == -1 ? 0 : record.viewerFlags
        record.viewerFlags = (flags & ~ReadingMode.mask) | next.rawValue
        manga = record
        mode = next
        if let saved = try? await app.database.save(record) {
            manga = saved
        }
        // The decode size depends on the mode: refit, and decode again.
        target = nil
        configure(size: viewSize, scale: viewScale)
        chapterRevision += 1
        startPage = pageIndex
    }

    /// The end card's "Back to the last page".
    func dismissEnd() {
        endReached = false
    }

    #if DEBUG
        /// Starts on `page` (`-tvMangaPageStart`); a mode named by `-tvMangaMode` is applied by `start`.
        func debugJump(to page: Int) {
            let index = min(max(0, page), max(0, pages.count - 1))
            pageIndex = index
            startPage = index
            chapterRevision += 1
            didShow(index)
        }
    #endif

    // MARK: Toast

    private func show(toast text: String) {
        toast = text
        toastTask?.cancel()
        toastTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(3))
            guard !Task.isCancelled else { return }
            self?.toast = nil
        }
    }
}
