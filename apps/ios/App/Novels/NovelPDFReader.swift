import MangaData
import NovelCore
import Observation
import PDFKit
import SwiftUI

/// The state of the PDF reader: the open document, the current page, and the saved position.
/// A PDF is one chapter; the locator is `{"chapter": <chapter id>, "page": <0-based page>}` and the progress
/// `(page + 1) / pages` (contracts/fixtures/novels/README.md, "PDF books").
@MainActor
@Observable
final class NovelPDFReaderModel {
    let novelID: Int64
    let chapterID: Int64

    private(set) var novel: NovelRecord?
    private(set) var chapter: NovelChapterRecord?
    private(set) var document: PDFDocument?
    private(set) var failure: String?
    private(set) var loading = true
    private(set) var page = 0
    /// The pages on screen (two in a spread), for the status line.
    private(set) var shownPages: [Int] = [0]
    var chromeVisible = false
    var chromeTick = 0
    var sheet: PDFReaderSheet?
    var showingSettings = false
    private(set) var outline: [PdfReading.OutlineEntry] = []
    private(set) var bookPrefs = PdfReading.BookPrefs()
    var viewPrefs = PdfReading.ViewPrefs() {
        didSet {
            guard viewPrefs != oldValue else { return }
            UserDefaults.standard.set(viewPrefs.json, forKey: Self.viewKey)
        }
    }

    let finder = NovelPDFFinder()
    var searchOpen = false
    var query = ""

    /// Set by the view: moves the PDF view to a page.
    @ObservationIgnored var goToPage: ((Int) -> Void)?
    /// Set by the view: steps the PDF view by a page or a spread (+1 / -1).
    @ObservationIgnored var step: ((Int) -> Void)?
    /// Set by the view: shows a search match.
    @ObservationIgnored var reveal: ((PDFSelection) -> Void)?
    @ObservationIgnored let thumbnails = NSCache<NSNumber, UIImage>()
    private static let viewKey = "yorin.pdf.view"
    @ObservationIgnored private var app: AppModel?
    @ObservationIgnored private var incognito = false
    @ObservationIgnored private var lastSave: Date?
    @ObservationIgnored private var startPage = 0

    init(novelID: Int64, chapterID: Int64) {
        self.novelID = novelID
        self.chapterID = chapterID
    }

    var pages: Int {
        document?.pageCount ?? 0
    }

    var progress: Double {
        pages > 0 ? Double(page + 1) / Double(pages) : 0
    }

    var initialPage: Int {
        startPage
    }

    var status: String {
        PdfReading.statusLine(pages: shownPages, total: pages)
    }

    var bookKey: String {
        "yorin.pdf.book.\(novelID)"
    }

    /// Whole-book position for the scrubber, 0...1.
    var scrubValue: Double {
        pages > 1 ? Double(page) / Double(pages - 1) : 0
    }

    var scrubTicks: [Double] {
        let tops = outline.filter { $0.depth == 0 && $0.page > 0 }
        guard pages > 1, tops.count <= 60 else { return [] }
        return tops.map { Double($0.page) / Double(pages - 1) }
    }

    /// The fit and zoom the view applies; changing them remembers them for this book.
    func setFit(_ fit: PdfReading.Fit, zoom: Double? = nil) {
        var next = bookPrefs
        next.fit = fit
        if let zoom {
            next.zoom = PdfReading.clampZoom(zoom)
        }
        guard next != bookPrefs else { return }
        bookPrefs = next
        UserDefaults.standard.set(next.json, forKey: bookKey)
    }

    func start(app: AppModel, incognito: Bool) async {
        guard self.app == nil else { return }
        self.app = app
        self.incognito = incognito
        novel = try? await app.database.novel(id: novelID)
        chapter = try? await app.database.novelChapter(id: chapterID)
        guard let novel, let chapter else {
            loading = false
            failure = "This chapter is missing."
            return
        }
        guard let file = NovelFiles.bookFile(for: novel) else {
            loading = false
            failure = "The book's file is not on this device. Add it again from its server or import it again."
            return
        }
        // PDFKit documents are not Sendable: open it here (the file is only mapped, so this is quick).
        guard let document = PDFDocument(url: file), document.pageCount > 0, !document.isLocked else {
            loading = false
            failure = "This PDF could not be opened."
            return
        }
        self.document = document
        bookPrefs = PdfReading.BookPrefs.decode(UserDefaults.standard.string(forKey: bookKey))
        viewPrefs = PdfReading.ViewPrefs.decode(UserDefaults.standard.string(forKey: Self.viewKey))
        outline = NovelPDFOutline.entries(of: document)
        if let jump = NovelPDFJump.take(novelID: novelID) {
            startPage = PdfReading.clampPage(jump, total: document.pageCount)
        } else if !chapter.read, let json = chapter.locator, let data = json.data(using: .utf8),
                  let locator = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let saved = (locator["page"] as? NSNumber)?.intValue {
            startPage = min(max(0, saved), document.pageCount - 1)
        }
        page = startPage
        shownPages = [startPage]
        lastSave = Date()
        loading = false
    }

    /// The PDF view moved to `index`.
    func pageChanged(to index: Int) {
        guard document != nil, index != page || lastSave == nil else { return }
        page = min(max(0, index), max(0, pages - 1))
        save()
    }

    /// The pages the PDF view shows now (one or two).
    func shown(_ indexes: [Int]) {
        if !indexes.isEmpty, indexes != shownPages {
            shownPages = indexes
        }
    }

    func seek(to index: Int) {
        let target = PdfReading.clampPage(index, total: pages)
        goToPage?(target)
        chromeTick += 1
    }

    // MARK: Search

    func runSearch() {
        guard let document else { return }
        finder.start(document: document, query: query, from: page) { [weak self] in
            guard let self, let first = finder.current else { return }
            reveal?(first)
        }
    }

    func stepSearch(_ direction: Int) {
        guard let match = finder.step(direction) else { return }
        reveal?(match)
        chromeTick += 1
    }

    func closeSearch() {
        finder.clear()
        query = ""
        searchOpen = false
    }

    func stop() {
        MediaModeStore.shared.libraryChanged()
    }

    private func save() {
        guard let app, !incognito, pages > 0, let chapter else { return }
        let now = Date()
        let elapsed = lastSave.map { min(30000, max(0, Int64(now.timeIntervalSince($0) * 1000))) } ?? 0
        lastSave = now
        let finished = page + 1 >= pages
        let locator = try? JSONSerialization.data(
            withJSONObject: ["chapter": chapterID, "page": page],
            options: [.sortedKeys]
        )
        let write = NovelProgress(
            locator: finished ? nil : locator.flatMap { String(data: $0, encoding: .utf8) },
            progress: progress,
            markRead: finished,
            readMs: elapsed
        )
        let newlyRead = finished && !chapter.read
        if newlyRead {
            self.chapter?.read = true
        }
        let database = app.database
        let id = chapterID
        let number = chapter.number
        let novelID = novelID
        Task {
            try? await database.saveNovelProgress(chapterID: id, write)
            if newlyRead {
                await app.novelTracking.chapterRead(novelID: novelID, number: number)
            }
        }
    }
}

/// Which sheet of the PDF reader is open.
enum PDFReaderSheet: String, Identifiable {
    case contents, pages
    var id: String {
        rawValue
    }
}

/// A page to open a PDF at, set by a title page's Contents row and taken by the reader when it starts.
@MainActor
enum NovelPDFJump {
    private static var pending: [Int64: Int] = [:]

    static func set(novelID: Int64, page: Int) {
        pending[novelID] = page
    }

    static func take(novelID: Int64) -> Int? {
        pending.removeValue(forKey: novelID)
    }
}

/// The PDF's outline as flat entries, for the reader's sheet and the title page's Contents.
enum NovelPDFOutline {
    @MainActor
    static func entries(of document: PDFDocument) -> [PdfReading.OutlineEntry] {
        guard let root = document.outlineRoot else { return [] }
        func map(_ node: PDFOutline) -> PdfReading.RawOutline {
            let page = node.destination?.page.flatMap { document.index(for: $0) }
            let children = (0 ..< node.numberOfChildren).compactMap { node.child(at: $0) }.map(map)
            return PdfReading.RawOutline(title: node.label ?? "", page: page, children: children)
        }
        let top = (0 ..< root.numberOfChildren).compactMap { root.child(at: $0) }.map(map)
        return PdfReading.outlineEntries(top, total: document.pageCount)
    }

    /// Opens the file only for its outline (the title page).
    @MainActor
    static func entries(at file: URL) -> [PdfReading.OutlineEntry] {
        guard let document = PDFDocument(url: file), !document.isLocked else { return [] }
        return entries(of: document)
    }
}

/// Finds text in the document with PDFKit's own search, keeping the matches in reading order.
@MainActor
@Observable
final class NovelPDFFinder: NSObject, @preconcurrency PDFDocumentDelegate {
    static let limit = 500

    private(set) var matches: [PDFSelection] = []
    private(set) var at = -1
    private(set) var searching = false
    @ObservationIgnored private weak var document: PDFDocument?
    @ObservationIgnored private var from = 0
    @ObservationIgnored private var done: (() -> Void)?
    @ObservationIgnored private var found: [PDFSelection] = []

    var current: PDFSelection? {
        matches.indices.contains(at) ? matches[at] : nil
    }

    func start(document: PDFDocument, query: String, from page: Int, done: @escaping () -> Void) {
        clear()
        let text = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard text.count >= PdfReading.minSearch else { return }
        self.document = document
        from = page
        self.done = done
        searching = true
        found = []
        document.delegate = self
        document.beginFindString(text, withOptions: [.caseInsensitive, .diacriticInsensitive])
    }

    func clear() {
        document?.cancelFindString()
        document?.delegate = nil
        matches = []
        found = []
        at = -1
        searching = false
        done = nil
    }

    func step(_ direction: Int) -> PDFSelection? {
        at = PdfReading.stepHit(count: matches.count, current: at, direction: direction)
        return current
    }

    func didMatchString(_ instance: PDFSelection) {
        found.append(instance)
        if found.count >= Self.limit {
            document?.cancelFindString()
        }
    }

    func documentDidEndDocumentFind(_ notification: Notification) {
        finish()
    }

    private func finish() {
        guard searching, let document else { return }
        searching = false
        for match in found {
            match.color = UIColor(Color.novelsAccent).withAlphaComponent(0.55)
        }
        matches = found
        let pages = found.map { selection in
            selection.pages.first.map { document.index(for: $0) } ?? 0
        }
        at = PdfReading.firstHit(pages: pages, from: from)
        let callback = done
        done = nil
        callback?()
    }
}
