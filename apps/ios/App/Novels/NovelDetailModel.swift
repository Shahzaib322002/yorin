import Foundation
import MangaData
import Network
import NovelCore
import NovelRuntime
import Observation

/// Whether the device is online, for the "Offline: downloaded chapters" list.
@MainActor
@Observable
final class NovelReachability {
    static let shared = NovelReachability()
    private(set) var isOnline = true
    @ObservationIgnored private let monitor = NWPathMonitor()

    private init() {
        monitor.pathUpdateHandler = { [weak self] path in
            let online = path.status == .satisfied
            Task { @MainActor in self?.isOnline = online }
        }
        monitor.start(queue: DispatchQueue(label: "app.yorin.novels.reachability"))
    }
}

/// Reading speed and chapter length, measured as the user reads (docs/NOVELS_PLAN.md, "Behaviour" 4).
enum NovelPace {
    private static var defaults: UserDefaults {
        .standard
    }

    static func wordsPerChapter(novelID: Int64) -> Int {
        let stored = defaults.integer(forKey: "novel_words_\(novelID)")
        return stored > 0 ? stored : NovelReadingMath.fallbackChapterWords
    }

    /// A running average over the chapters opened so far.
    static func recordChapter(novelID: Int64, words: Int) {
        guard words > 50 else { return }
        let key = "novel_words_\(novelID)"
        let stored = defaults.integer(forKey: key)
        defaults.set(stored > 0 ? (stored * 3 + words) / 4 : words, forKey: key)
    }

    static func recordReading(words: Double, ms: Int64) {
        guard words > 0, ms > 0 else { return }
        defaults.set(defaults.double(forKey: "novel_read_words") + words, forKey: "novel_read_words")
        defaults.set(((defaults.object(forKey: "novel_read_ms") as? Int64) ?? 0) + ms, forKey: "novel_read_ms")
    }

    static var wordsPerMinute: Double {
        NovelReadingMath.wordsPerMinute(
            wordsRead: defaults.double(forKey: "novel_read_words"),
            readMs: defaults.object(forKey: "novel_read_ms") as? Int64 ?? 0
        )
    }
}

@MainActor
@Observable
final class NovelDetailModel {
    let novelID: Int64
    private(set) var novel: NovelRecord?
    private(set) var chapters: [NovelChapterRecord] = []
    private(set) var categories: [NovelCategoryRecord] = []
    private(set) var categoryIDs: Set<Int64> = []
    private(set) var loading = true
    private(set) var refreshing = false
    private(set) var failure: NovelFailure?
    private(set) var downloading: Set<Int64> = []
    /// How many trackers the novel is linked to.
    private(set) var trackCount = 0
    /// The trackers this novel is on, in the order the tracking sheet lists them.
    private(set) var tracks: [NovelTrackRecord] = []
    var trackedBy: [TrackerID] {
        tracks.compactMap { TrackerID(rawValue: $0.trackerID) }
    }

    var actionError: String?
    /// The browser check behind `actionError`, for its "Pass the check" button.
    var actionCheck: URL?
    /// Bookmarks and highlights of the novel (the reader's annotations).
    private(set) var annotations: [NovelAnnotationRecord] = []
    /// An EPUB's table of contents as a tree over the spine chapters, with read states and word counts.
    private(set) var contentsTree: [NovelContents.Node] = []
    /// A PDF's outline, and the page it was saved at (nil before the first read).
    private(set) var outline: [PdfReading.OutlineEntry] = []
    private(set) var pdfSavedPage: Int?
    private(set) var book: EpubBook?
    private(set) var words: [Int64: Int] = [:]
    /// The plugin has `getBookFiles` (its `describe()` says `bookFiles`): "Download book" is offered.
    private(set) var offersBookFiles = false

    init(novelID: Int64) {
        self.novelID = novelID
    }

    /// A whole book on the device (a file, a book server or Project Gutenberg): no plugin to fetch from.
    var isLocal: Bool {
        guard let novel else { return false }
        return NovelFiles.fileFormat(of: novel) != nil || NovelBookSources.contains(novel.sourceID)
    }

    /// What the page offers (`NovelPageState`): decided by the entry's file and chapters, never by its kind tag or
    /// its source.
    private(set) var pageState: NovelPageState?

    private func updatePageState() {
        pageState = novel.map { NovelFiles.pageState(of: $0, chapters: chapters, hasBookFiles: offersBookFiles) }
    }

    /// Reads the database; a plugin novel that was never fetched is fetched now.
    func load(app: AppModel) async {
        await reload(app.database)
        await loadBook(app: app)
        loading = false
        if let novel, !isLocal, !novel.initialized || chapters.isEmpty {
            await refresh(app: app)
        }
        await checkBookFiles(app: app)
    }

    private func checkBookFiles(app: AppModel) async {
        #if DEBUG
            let arguments = ProcessInfo.processInfo.arguments
            if arguments.contains("-uitest-novels-bookfiles-open") || arguments
                .contains("-uitest-novels-downloadread") {
                offersBookFiles = true
                updatePageState()
                return
            }
        #endif
        guard let novel, !isLocal, novel.sourceID != NovelIDs.trackerSourceID else { return }
        if !app.novels.started {
            await app.novels.refresh()
        }
        guard app.novels.source(id: novel.sourceID) != nil,
              let plugin = try? await app.novels.plugin(sourceID: novel.sourceID) else { return }
        offersBookFiles = plugin.description.bookFiles
        updatePageState()
    }

    func reload(_ database: AppDatabase) async {
        novel = try? await database.novel(id: novelID)
        chapters = await (try? database.novelChapters(novelID: novelID)) ?? chapters
        annotations = await (try? database.novelAnnotations(novelID: novelID)) ?? annotations
        categories = await (try? database.novelCategories()) ?? categories
        categoryIDs = await Set((try? database.novelCategoryIDs(novelID: novelID)) ?? [])
        tracks = await (try? database.novelTracks(novelID: novelID)) ?? []
        trackCount = tracks.count
        updatePageState()
        rebuildContents()
    }

    /// Opens the EPUB (once) and counts the words of its chapters for the minutes on the contents rows.
    func loadBook(app: AppModel) async {
        if pageState?.contents == .outline, let novel, let file = NovelFiles.bookFile(for: novel) {
            let entries = NovelPDFOutline.entries(at: file)
            outline = entries
            pdfSavedPage = chapters.first.flatMap { chapter in
                chapter.read || chapter.locator == nil ? nil : PdfReading.page(
                    fromLocator: chapter.locator,
                    total: .max
                )
            }
            return
        }
        guard let novel, pageState?.contents == .toc, app.novels.isFileBook(novel) else { return }
        if book == nil {
            book = app.novels.books.book(for: novel)
        }
        guard let book else { return }
        words = NovelBookWords.known(novelID: novelID)
        rebuildContents()
        words = await NovelBookWords.load(novelID: novelID, book: book, chapters: chapters)
        rebuildContents()
    }

    private func rebuildContents() {
        guard let book, pageState?.contents == .toc else {
            contentsTree = []
            return
        }
        let refs = chapters.compactMap { chapter -> NovelContents.ChapterRef? in
            chapter.id.map {
                NovelContents.ChapterRef(
                    id: $0,
                    url: chapter.url,
                    read: chapter.read,
                    progress: chapter.progress,
                    number: Int(chapter.number),
                    words: words[$0] ?? 0
                )
            }
        }
        contentsTree = NovelContents.build(toc: book.toc, chapters: refs)
    }

    var highlightCount: Int {
        annotations.filter { $0.kind == .highlight }.count
    }

    /// Bookmarks with a place in a chapter, plus chapters bookmarked as a whole.
    var bookmarkCount: Int {
        annotations.filter { $0.kind == .bookmark }.count + chapters.filter(\.bookmark).count
    }

    var lastReadDate: Date? {
        let latest = chapters.map(\.lastRead).max() ?? 0
        return latest > 0 ? Date(timeIntervalSince1970: Double(latest) / 1000) : nil
    }

    var finished: Bool {
        !chapters.isEmpty && chapters.allSatisfy(\.read)
    }

    /// Words of a chapter for the time estimates: counted for a book, the running average for a web novel.
    var totalWords: Int? {
        guard book != nil, words.count >= chapters.count, !chapters.isEmpty else { return nil }
        return words.values.reduce(0, +)
    }

    /// Estimated minutes of the whole book or of what is left in it.
    func minutes(total: Bool) -> Double? {
        guard let totalWords else { return nil }
        let left = chapters.reduce(0.0) { sum, chapter in
            let count = Double(chapter.id.flatMap { words[$0] } ?? 0)
            return sum + (total ? count : count * (chapter.read ? 0 : 1 - chapter.progress))
        }
        return NovelReadingMath.minutes(words: left, wordsPerMinute: NovelPace.wordsPerMinute)
    }

    /// parseNovel (and parsePage for paged plugins), merged into the stored novel and its chapters.
    func refresh(app: AppModel) async {
        guard let novel, !isLocal, !refreshing else { return }
        refreshing = true
        failure = nil
        defer { refreshing = false }
        let site = app.novels.effectiveSite(sourceID: novel.sourceID, known: [novel.url])
        do {
            try await NovelRefresher.refresh(novel, app: app)
            await reload(app.database)
        } catch {
            failure = NovelFailure(error, site: site)
        }
    }

    // MARK: Library and categories

    func setFavorite(_ favorite: Bool, app: AppModel) async {
        try? await app.database.setNovelFavorite(novelID: novelID, favorite)
        await reload(app.database)
        MediaModeStore.shared.libraryChanged()
    }

    func toggleCategory(_ category: NovelCategoryRecord, app: AppModel) async {
        guard let id = category.id else { return }
        var ids = categoryIDs
        if ids.contains(id) {
            ids.remove(id)
        } else {
            ids.insert(id)
        }
        try? await app.database.setNovelCategories(novelID: novelID, Array(ids))
        if !(novel?.favorite ?? false) {
            try? await app.database.setNovelFavorite(novelID: novelID, true, categories: Array(ids))
        }
        await reload(app.database)
        MediaModeStore.shared.libraryChanged()
    }

    func createCategory(named name: String, app: AppModel) async {
        let trimmed = name.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty,
              let category = try? await app.database.createNovelCategory(named: trimmed) else { return }
        await reload(app.database)
        await toggleCategory(category, app: app)
    }

    func setKind(_ kind: NovelKind, app: AppModel) async {
        guard var novel else { return }
        novel.kind = kind
        self.novel = try? await app.database.save(novel)
        MediaModeStore.shared.libraryChanged()
    }

    // MARK: Chapters

    func setRead(_ ids: [Int64], _ read: Bool, app: AppModel) async {
        try? await app.database.setNovelChaptersRead(chapterIDs: ids, read)
        if read {
            let numbers = chapters.filter { $0.id.map(ids.contains) == true }.map(\.number)
            await app.novelTracking.chaptersRead(novelID: novelID, numbers: numbers)
        }
        await reload(app.database)
        MediaModeStore.shared.libraryChanged()
    }

    func setBookmark(_ ids: [Int64], _ bookmark: Bool, app: AppModel) async {
        try? await app.database.setNovelChaptersBookmark(chapterIDs: ids, bookmark)
        await reload(app.database)
    }

    func download(_ targets: [NovelChapterRecord], app: AppModel) async {
        guard let novel, !isLocal else { return }
        let loader = NovelContentLoader(hub: app.novels)
        for chapter in targets {
            guard let id = chapter.id, !chapter.downloaded, !downloading.contains(id) else { continue }
            downloading.insert(id)
            do {
                try await loader.download(novel: novel, chapter: chapter)
            } catch {
                actionError = "\(chapter.name): \(error.localizedDescription)"
                actionCheck = NovelFailure(
                    error,
                    site: app.novels.effectiveSite(sourceID: novel.sourceID, known: [novel.url])
                ).challenge
                downloading.remove(id)
                break
            }
            downloading.remove(id)
            await reload(app.database)
        }
    }

    func removeDownloads(_ targets: [NovelChapterRecord], app: AppModel) async {
        let loader = NovelContentLoader(hub: app.novels)
        for chapter in targets {
            guard let id = chapter.id, chapter.downloaded else { continue }
            try? await loader.removeDownload(novelID: novelID, chapterID: id)
        }
        await reload(app.database)
    }

    // MARK: Derived

    /// The chapter "Continue" opens: the one in progress, else the next after the last read, else the first unread.
    var continueChapter: NovelChapterRecord? {
        NovelContinue.chapter(in: chapters)
    }

    var hasStarted: Bool {
        NovelContinue.hasStarted(chapters)
    }

    /// 0...1 over the chapter list: read chapters plus the in-progress ones.
    var progress: Double {
        guard !chapters.isEmpty else { return 0 }
        if let total = totalWords, total > 0 {
            let done = chapters.reduce(0.0) { sum, chapter in
                sum + Double(chapter.id.flatMap { words[$0] } ?? 0) * (chapter.read ? 1 : chapter.progress)
            }
            return min(1, done / Double(total))
        }
        let value = chapters.reduce(0.0) { $0 + ($1.read ? 1 : $1.progress) }
        return min(1, value / Double(chapters.count))
    }

    var minutesPerChapter: Double {
        NovelReadingMath.minutes(
            words: Double(NovelPace.wordsPerChapter(novelID: novelID)),
            wordsPerMinute: NovelPace.wordsPerMinute
        )
    }

    var minutesLeft: Double {
        if let exact = minutes(total: false) {
            return exact
        }
        let remaining = Double(chapters.count) * (1 - progress)
        return remaining * minutesPerChapter
    }

    static func milliseconds(_ text: String?) -> Millis {
        guard let text, !text.isEmpty else { return 0 }
        let iso = ISO8601DateFormatter()
        iso.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        let plain = ISO8601DateFormatter()
        plain.formatOptions = [.withFullDate]
        let date = iso.date(from: text) ?? ISO8601DateFormatter().date(from: text) ?? plain.date(from: text)
            ?? plain.date(from: String(text.prefix(10)))
        return date.map { Millis($0.timeIntervalSince1970 * 1000) } ?? 0
    }
}
