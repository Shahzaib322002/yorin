import CryptoKit
import Foundation
import MangaData
import NovelCore

/// Where Novels keeps its files: `Application Support/novels/{books,downloads,covers}`. Paths saved in the database are
/// relative to the `novels` folder, because iOS moves the app's container on reinstall and restore.
enum NovelFiles {
    static let root: URL = {
        let base = (try? FileManager.default.url(
            for: .applicationSupportDirectory,
            in: .userDomainMask,
            appropriateFor: nil,
            create: true
        )) ?? FileManager.default.temporaryDirectory
        return base.appendingPathComponent("novels", isDirectory: true)
    }()

    static var books: URL {
        root.appendingPathComponent("books", isDirectory: true)
    }

    static var downloads: URL {
        root.appendingPathComponent("downloads", isDirectory: true)
    }

    static var covers: URL {
        root.appendingPathComponent("covers", isDirectory: true)
    }

    /// The `file_path` stored for a book with this hash (`epub` or `pdf`).
    static func relativeBookPath(sha256: String, ext: String = "epub") -> String {
        "books/\(sha256).\(ext)"
    }

    /// The imported file of a book (EPUB or PDF), when it is on this device.
    static func bookFile(for novel: NovelRecord) -> URL? {
        var candidates: [String] = []
        if let path = novel.filePath {
            candidates.append(path)
        }
        if let sha = novel.fileSHA256 ?? hash(inURL: novel.url) {
            candidates += [relativeBookPath(sha256: sha), relativeBookPath(sha256: sha, ext: "pdf")]
        }
        for relative in candidates {
            let file = root.appendingPathComponent(relative)
            if FileManager.default.fileExists(atPath: file.path) {
                return file
            }
        }
        return nil
    }

    /// Whether a book is a PDF: by its file, else by its single chapter's url.
    static func isPDF(_ novel: NovelRecord, firstChapterURL: String? = nil) -> Bool {
        if let path = novel.filePath {
            return path.lowercased().hasSuffix(".pdf")
        }
        return (firstChapterURL ?? "").lowercased().hasSuffix(".pdf")
    }

    /// The format of an imported file Yorin does not read itself (`mobi`, `fb2.zip`, ...), from its stored extension;
    /// nil for an EPUB, a PDF and a novel without a file.
    static func otherFormat(of novel: NovelRecord) -> String? {
        guard let path = novel.filePath else { return nil }
        let name = (path as NSString).lastPathComponent
        guard let dot = name.firstIndex(of: ".") else { return nil }
        let ext = String(name[name.index(after: dot)...]).lowercased()
        return ["epub", "pdf", ""].contains(ext) ? nil : ext
    }

    /// The stored format of a book entry's file (`epub`, `pdf`, `mobi`, `fb2.zip`, ...); nil for a web novel.
    static func fileFormat(of novel: NovelRecord, firstChapterURL: String? = nil) -> String? {
        NovelPageState.storedFormat(
            filePath: novel.filePath,
            url: novel.url,
            fileSHA256: novel.fileSHA256,
            firstChapterURL: firstChapterURL
        )
    }

    /// The title page state of a novel (`NovelPageState`): a downloaded book entry is the content-addressed
    /// `sha256:` url plus its stored format; the entry's own url (a plugin path, or `<path>#file:<url>` for a
    /// downloaded plugin file) is never what decides. `checkFile` looks for the file on disk (the page; a library
    /// cell skips the disk).
    static func pageState(
        of novel: NovelRecord,
        chapters: [NovelChapterRecord],
        hasBookFiles: Bool = false,
        checkFile: Bool = true
    ) -> NovelPageState {
        let format = fileFormat(of: novel, firstChapterURL: chapters.first?.url)
        let url = format == nil
            ? novel.url
            : NovelPageState.hashPrefix + (novel.fileSHA256 ?? hash(inURL: novel.url) ?? "")
        return NovelPageState.of(NovelPageInput(
            url: url,
            fileFormat: format,
            hasBookFiles: hasBookFiles,
            chapterCount: chapters.count,
            fileMissing: format != nil && checkFile && bookFile(for: novel) == nil
        ))
    }

    /// The hex part of a `sha256:<hex>` url.
    static func hash(inURL url: String) -> String? {
        url.hasPrefix("sha256:") ? String(url.dropFirst("sha256:".count)) : nil
    }

    static func coverFile(sha256: String) -> URL {
        covers.appendingPathComponent("\(sha256).img")
    }

    static func downloadFile(novelID: Int64, chapterID: Int64) -> URL {
        downloads.appendingPathComponent("\(novelID)", isDirectory: true).appendingPathComponent("\(chapterID).html")
    }

    static func downloadFolder(novelID: Int64) -> URL {
        downloads.appendingPathComponent("\(novelID)", isDirectory: true)
    }

    /// The bytes on disk for a novel's downloads and imported book.
    static func removeFiles(of novel: NovelRecord) {
        guard let id = novel.id else { return }
        try? FileManager.default.removeItem(at: downloadFolder(novelID: id))
    }

    static func size(of folder: URL) -> Int64 {
        guard let walker = FileManager.default.enumerator(
            at: folder,
            includingPropertiesForKeys: [.fileSizeKey]
        ) else { return 0 }
        var total: Int64 = 0
        for case let file as URL in walker {
            total += Int64((try? file.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0)
        }
        return total
    }
}

/// Parsed EPUBs by novel id, so the reader's page turns and the web view's resource requests parse each book once.
final class NovelBookCache: @unchecked Sendable {
    private let lock = NSLock()
    private var books: [Int64: EpubBook] = [:]

    func book(for novel: NovelRecord) -> EpubBook? {
        guard let id = novel.id else { return nil }
        if let cached = lock.withLock({ books[id] }) {
            return cached
        }
        guard let file = NovelFiles.bookFile(for: novel), let book = try? EpubBook(fileURL: file) else { return nil }
        lock.withLock { books[id] = book }
        return book
    }

    func forget(_ id: Int64) {
        lock.withLock { books[id] = nil }
    }
}
