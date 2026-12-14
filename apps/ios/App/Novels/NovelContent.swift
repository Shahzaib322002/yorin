import Foundation
import MangaData
import NovelCore
import NovelRuntime
import SourceRuntime

/// One chapter ready for the reader.
struct NovelChapterContent: Sendable {
    var html: String
    /// What relative links and images in `html` resolve against.
    var baseURL: URL
    var words: Int
    /// An EPUB's own stylesheets, for the reader's `publisherStyles` (`open.css`); nil for anything else.
    var css: String?
}

/// A failure the screens show with Retry, and "Open in web view" when a browser check is the cause.
struct NovelFailure: Equatable {
    var message: String
    /// The address to open in the in-app browser when the error is a browser check: the one the runtime reports
    /// (`url`), else the plugin's site.
    var challenge: URL?
    /// The address of a site that refused with its own block page: no check passes it, so the screens offer Retry
    /// and Open in browser (Safari) instead of the in-app check.
    var blocked: URL?

    init(_ error: Error, site: String? = nil) {
        message = error.localizedDescription
        if case let NovelRuntimeError.blocked(_, reported) = error {
            blocked = reported.flatMap(URL.init(string:)) ?? site.flatMap(URL.init(string:))
        } else if case let NovelRuntimeError.challenge(_, reported) = error,
                  let url = reported.flatMap(URL.init(string:)) ?? site.flatMap(URL.init(string:)) {
            challenge = url
        } else {
            challenge = WebPage.challenge(in: error)?.url
        }
    }

    init(message: String) {
        self.message = message
    }
}

/// Where a chapter's HTML comes from: an EPUB's spine item, the downloaded file, else the plugin.
@MainActor
struct NovelContentLoader {
    let hub: NovelHub

    func load(novel: NovelRecord, chapter: NovelChapterRecord) async throws -> NovelChapterContent {
        guard let novelID = novel.id, let chapterID = chapter.id else { throw NovelContentError.missing }
        if hub.isFileBook(novel) {
            guard let book = hub.books.book(for: novel) else { throw NovelContentError.bookFileMissing }
            guard let data = book.resource(at: chapter.url) else { throw NovelContentError.missing }
            let html = String(data: data, encoding: .utf8) ?? String(data: data, encoding: .isoLatin1) ?? ""
            return NovelChapterContent(
                html: html,
                baseURL: NovelReaderScheme.bookURL(novelID: novelID, href: chapter.url),
                words: NovelReadingMath.wordCount(html: html),
                css: book.css(forChapterAt: chapter.url, html: html)
            )
        }
        let site = hub.effectiveSite(sourceID: novel.sourceID, known: [novel.url]) ?? ""
        let base = URL(string: site) ?? URL(string: "about:blank")!
        let file = NovelFiles.downloadFile(novelID: novelID, chapterID: chapterID)
        if let data = try? Data(contentsOf: file), let html = String(data: data, encoding: .utf8) {
            return NovelChapterContent(html: html, baseURL: base, words: NovelReadingMath.wordCount(html: html))
        }
        let html = try await fetch(novel: novel, chapter: chapter)
        return NovelChapterContent(html: html, baseURL: base, words: NovelReadingMath.wordCount(html: html))
    }

    /// The chapter's HTML from the plugin.
    func fetch(novel: NovelRecord, chapter: NovelChapterRecord) async throws -> String {
        let plugin = try await hub.plugin(sourceID: novel.sourceID)
        return try await plugin.parseChapter(path: chapter.url)
    }

    /// Saves a chapter for offline reading and flags it.
    func download(novel: NovelRecord, chapter: NovelChapterRecord) async throws {
        guard let novelID = novel.id, let chapterID = chapter.id, !hub.isFileBook(novel) else { return }
        let html = try await fetch(novel: novel, chapter: chapter)
        let file = NovelFiles.downloadFile(novelID: novelID, chapterID: chapterID)
        try FileManager.default.createDirectory(
            at: file.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        try Data(html.utf8).write(to: file, options: .atomic)
        try await hub.database.setNovelChaptersDownloaded(chapterIDs: [chapterID], true)
    }

    func removeDownload(novelID: Int64, chapterID: Int64) async throws {
        try? FileManager.default.removeItem(at: NovelFiles.downloadFile(novelID: novelID, chapterID: chapterID))
        try await hub.database.setNovelChaptersDownloaded(chapterIDs: [chapterID], false)
    }
}

enum NovelContentError: LocalizedError {
    case missing
    case bookFileMissing

    var errorDescription: String? {
        switch self {
        case .missing: "This chapter is missing."
        case .bookFileMissing: "The book's file is not on this device. Add it again from its server or import it again."
        }
    }
}
