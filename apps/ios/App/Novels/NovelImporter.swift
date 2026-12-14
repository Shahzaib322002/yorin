// swiftlint:disable function_body_length
import CryptoKit
import Foundation
import MangaData
import NovelCore
import PDFKit
import SwiftUI
import UIKit

/// Imports an EPUB into the library: the file is copied to `novels/books/<sha256>.epub`, a `book` entry of the local
/// source is made from its metadata, and its chapters are the spine items (named from the table of contents). The
/// entry's url is `sha256:<hex>`, so importing the same file again finds the same entry (also a restored one) and only
/// restores its file.
enum NovelImporter {
    enum Failure: LocalizedError {
        case unreadable

        var errorDescription: String? {
            "The file could not be read."
        }
    }

    struct Imported {
        let novelID: Int64
        let isNew: Bool
        let title: String
    }

    /// Where a book from a catalog belongs: its source (an OPDS server or Project Gutenberg), the url that source
    /// knows it by, and the details the catalog gave.
    struct Origin: Sendable {
        var sourceID: Int64
        var url: String
        var title: String?
        var author: String?
        var summary: String?
        /// A public cover address (Project Gutenberg); never one of a server that needs a sign-in.
        var coverURL: String?
        /// A plugin's book file: the file's own title and author win and these are only the fallback.
        var fileMetadataFirst = false
    }

    /// The name of the one chapter of a PDF.
    static let pdfChapterURL = "book.pdf"

    /// A picked or opened file: an EPUB or a PDF.
    static func importBook(at url: URL, database: AppDatabase, books: NovelBookCache) async throws -> Imported {
        let data = try LocalImport.withAccess(url) { try Data(contentsOf: url, options: .mappedIfSafe) }
        let fallbackTitle = url.deletingPathExtension().lastPathComponent
        if url.pathExtension.lowercased() == "pdf" {
            return try await importPDF(data: data, fallbackTitle: fallbackTitle, database: database, books: books)
        }
        return try await importEPUB(data: data, fallbackTitle: fallbackTitle, database: database, books: books)
    }

    /// A file a plugin offered, already downloaded and checked: imported as a book of the plugin's source, with
    /// `<novel path>#file:<file url>` as its url. The file is moved into book storage.
    static func importDownloaded(
        _ file: URL,
        format: BookFileDetector.Format,
        database: AppDatabase,
        books: NovelBookCache,
        origin: Origin
    ) async throws -> Imported {
        defer { try? FileManager.default.removeItem(at: file) }
        let fallbackTitle = origin.title ?? file.deletingPathExtension().lastPathComponent
        // Mapped, so a large book is never read whole into memory.
        let data = try Data(contentsOf: file, options: .alwaysMapped)
        switch format {
        case .pdf:
            return try await importPDF(
                data: data,
                fallbackTitle: fallbackTitle,
                database: database,
                books: books,
                origin: origin,
                moving: file
            )
        case .epub:
            return try await importEPUB(
                data: data,
                fallbackTitle: fallbackTitle,
                database: database,
                books: books,
                origin: origin,
                moving: file
            )
        default:
            return try await importOtherFormat(
                data: data,
                format: format,
                fallbackTitle: fallbackTitle,
                database: database,
                books: books,
                origin: origin,
                moving: file
            )
        }
    }

    /// A format Yorin does not read itself (MOBI, FB2, TXT, ...): a `book` entry with the file stored under its
    /// detected extension, no chapters. Its page shows the format and opens it in another app.
    static func importOtherFormat( // swiftlint:disable:this function_parameter_count
        data: Data,
        format: BookFileDetector.Format,
        fallbackTitle: String,
        database: AppDatabase,
        books: NovelBookCache,
        origin: Origin,
        moving file: URL
    ) async throws -> Imported {
        let localURL = await Task.detached(priority: .userInitiated) { NovelIDs.localBookURL(fileData: data) }.value
        guard let sha = NovelFiles.hash(inURL: localURL) else { throw Failure.unreadable }
        try store(data, sha256: sha, ext: format.fileExtension, cover: nil, moving: file)
        let (stored, isNew) = try await findOrCreate(
            origin: origin,
            localURL: localURL,
            title: origin.title?.nilIfEmpty ?? fallbackTitle,
            author: origin.author,
            database: database
        )
        var record = stored
        record.filePath = NovelFiles.relativeBookPath(sha256: sha, ext: format.fileExtension)
        record.fileSHA256 = sha
        record.initialized = true
        if record.lastUpdate == 0 {
            record.lastUpdate = .now
        }
        record = try await database.save(record)
        guard let id = record.id else { throw Failure.unreadable }
        books.forget(id)
        if isNew {
            try await database.setNovelFavorite(novelID: id, true)
        }
        return Imported(novelID: id, isNew: isNew, title: record.title)
    }

    static func importEPUB(
        data: Data,
        fallbackTitle: String,
        database: AppDatabase,
        books: NovelBookCache,
        origin: Origin? = nil,
        moving file: URL? = nil
    ) async throws -> Imported {
        // Parsing and hashing a book is real work; keep it off the main thread.
        let prepared = try await Task.detached(priority: .userInitiated) { () -> (EpubBook, String) in
            let book = try EpubBook(data: data)
            return (book, NovelIDs.localBookURL(fileData: data))
        }.value
        let (book, localURL) = prepared
        guard let sha = NovelFiles.hash(inURL: localURL) else { throw Failure.unreadable }
        try store(data, sha256: sha, ext: "epub", cover: book.coverData(), moving: file)

        let fileTitle = book.metadata.title?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty
        let title = origin?.fileMetadataFirst == true
            ? fileTitle ?? origin?.title?.nilIfEmpty ?? fallbackTitle
            : origin?.title?.nilIfEmpty ?? fileTitle ?? fallbackTitle
        let (stored, isNew) = try await findOrCreate(
            origin: origin,
            localURL: localURL,
            title: title,
            author: origin?.fileMetadataFirst == true
                ? book.metadata.author?.nilIfEmpty ?? origin?.author : origin?.author ?? book.metadata.author,
            database: database
        )
        var record = stored
        record.filePath = NovelFiles.relativeBookPath(sha256: sha)
        record.fileSHA256 = sha
        record.initialized = true
        if record.lastUpdate == 0 {
            record.lastUpdate = .now
        }
        record = try await database.save(record)
        guard let id = record.id else { throw Failure.unreadable }
        books.forget(id)

        // A table of contents with parts or volumes (level-1 entries over chapters): they become volumes 1, 2, …, in
        // order (the schema keeps a number, not the part's title).
        var parts: [String] = []
        for volume in book.chapters.compactMap(\.volume) where !parts.contains(volume) {
            parts.append(volume)
        }
        let chapters = book.chapters.map { chapter in
            var row = NovelChapterRecord(
                novelID: id,
                url: chapter.href,
                name: chapter.name,
                number: Double(chapter.number)
            )
            if parts.count >= 2, let volume = chapter.volume, let index = parts.firstIndex(of: volume) {
                row.volume = Double(index + 1)
            }
            return row
        }
        try await database.syncNovelChapters(chapters, novelID: id)
        if isNew {
            try await database.setNovelFavorite(novelID: id, true)
        }
        return Imported(novelID: id, isNew: isNew, title: record.title)
    }

    /// A PDF: one chapter (`book.pdf`) that opens in the PDF reader, the first page as its cover.
    static func importPDF(
        data: Data,
        fallbackTitle: String,
        database: AppDatabase,
        books: NovelBookCache,
        origin: Origin? = nil,
        moving file: URL? = nil
    ) async throws -> Imported {
        struct Prepared: Sendable {
            var localURL: String
            var title: String?
            var author: String?
            var pages: Int
            var cover: Data?
        }
        let prepared = try await Task.detached(priority: .userInitiated) { () -> Prepared in
            guard let document = PDFDocument(data: data), document.pageCount > 0, !document.isLocked else {
                throw Failure.unreadable
            }
            let attributes = document.documentAttributes ?? [:]
            let page = document.page(at: 0)
            let cover = page?.thumbnail(of: CGSize(width: 600, height: 900), for: .mediaBox)
                .jpegData(compressionQuality: 0.85)
            return Prepared(
                localURL: NovelIDs.localBookURL(fileData: data),
                title: (attributes[PDFDocumentAttribute.titleAttribute] as? String)?
                    .trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty,
                author: (attributes[PDFDocumentAttribute.authorAttribute] as? String)?
                    .trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty,
                pages: document.pageCount,
                cover: cover
            )
        }.value
        guard let sha = NovelFiles.hash(inURL: prepared.localURL) else { throw Failure.unreadable }
        try store(data, sha256: sha, ext: "pdf", cover: prepared.cover, moving: file)

        let title = origin?.fileMetadataFirst == true
            ? prepared.title ?? origin?.title?.nilIfEmpty ?? fallbackTitle
            : origin?.title?.nilIfEmpty ?? prepared.title ?? fallbackTitle
        let (stored, isNew) = try await findOrCreate(
            origin: origin,
            localURL: prepared.localURL,
            title: title,
            author: origin?.fileMetadataFirst == true
                ? prepared.author ?? origin?.author : origin?.author ?? prepared.author,
            database: database
        )
        var record = stored
        record.filePath = NovelFiles.relativeBookPath(sha256: sha, ext: "pdf")
        record.fileSHA256 = sha
        record.initialized = true
        if record.lastUpdate == 0 {
            record.lastUpdate = .now
        }
        record = try await database.save(record)
        guard let id = record.id else { throw Failure.unreadable }
        books.forget(id)
        let chapter = NovelChapterRecord(novelID: id, url: pdfChapterURL, name: record.title, number: 1)
        try await database.syncNovelChapters([chapter], novelID: id)
        if isNew {
            try await database.setNovelFavorite(novelID: id, true)
        }
        return Imported(novelID: id, isNew: isNew, title: record.title)
    }

    /// Copies the file to `novels/books/<sha256>.<ext>` and keeps its cover next to it. A downloaded file (`moving`)
    /// is renamed into place instead (atomic, same volume) and is gone from its temporary place afterwards.
    private static func store(_ data: Data, sha256: String, ext: String, cover: Data?, moving file: URL? = nil) throws {
        let fileManager = FileManager.default
        try fileManager.createDirectory(at: NovelFiles.books, withIntermediateDirectories: true)
        let destination = NovelFiles.root.appendingPathComponent(NovelFiles.relativeBookPath(sha256: sha256, ext: ext))
        if !fileManager.fileExists(atPath: destination.path) {
            if let file {
                try fileManager.moveItem(at: file, to: destination)
            } else {
                try data.write(to: destination, options: .atomic)
            }
        } else if let file {
            try? fileManager.removeItem(at: file)
        }
        if let cover {
            try fileManager.createDirectory(at: NovelFiles.covers, withIntermediateDirectories: true)
            try? cover.write(to: NovelFiles.coverFile(sha256: sha256), options: .atomic)
        }
    }

    /// The stored entry of this book (a file imported before, a restored entry, or one added from the catalog
    /// before), else a new `book` entry, not yet in the library.
    private static func findOrCreate(
        origin: Origin?,
        localURL: String,
        title: String,
        author: String?,
        database: AppDatabase
    ) async throws -> (NovelRecord, Bool) {
        let sourceID = origin?.sourceID ?? NovelIDs.localSourceID
        let url = origin?.url ?? localURL
        if let stored = try await database.novel(sourceID: sourceID, url: url) {
            return (stored, false)
        }
        var record = NovelRecord(kind: .book, sourceID: sourceID, url: url, title: title)
        record.author = author
        record.description = origin?.summary
        record.coverURL = origin?.coverURL
        record.status = 2
        return try await (database.networkToLocalNovel(record), true)
    }
}

private extension String {
    var nilIfEmpty: String? {
        isEmpty ? nil : self
    }
}

// swiftlint:enable function_body_length

// MARK: - Open in

extension View {
    /// Imports .epub and .pdf files opened in the app from elsewhere ("Open in", the share sheet) and opens the book.
    func novelImportOnOpen() -> some View {
        modifier(NovelImportOnOpen())
    }
}

private struct NovelImportOnOpen: ViewModifier {
    @Environment(AppModel.self) private var app
    @State private var error: String?

    func body(content: Content) -> some View {
        content
            .onOpenURL { url in
                guard url.isFileURL, ["epub", "pdf"].contains(url.pathExtension.lowercased()) else { return }
                Task { await open(url) }
            }
            .alert("Couldn't open the book", isPresented: Binding(
                get: { error != nil },
                set: {
                    if !$0 {
                        error = nil
                    }
                }
            )) {} message: {
                Text(error ?? "")
            }
    }

    private func open(_ url: URL) async {
        do {
            let imported = try await NovelImporter.importBook(at: url, database: app.database, books: app.novels.books)
            // Files shared with "Copy to" land in Documents/Inbox; the library has its own copy now.
            if url.path.contains("/Inbox/") {
                try? FileManager.default.removeItem(at: url)
            }
            MediaModeStore.shared.libraryChanged()
            app.continuity.open(.novel(id: imported.novelID))
        } catch {
            self.error = "\(url.lastPathComponent): \(error.localizedDescription)"
        }
    }
}
