import Foundation

/// What a novel's title page offers, from the entry's own fields only: never the source's name and never the user's
/// kind tag (web, light, book). Rules and cases: `contracts/fixtures/novels/page/page-states.json`.
///
/// A book entry is a downloaded or imported whole book: its url is `sha256:<hex>` and it has a stored `fileFormat`
/// (the one detected from the file's bytes, never the plugin's hint). Everything else is a plugin/web novel.
/// `hasBookFiles` (the plugin lists whole-book files) only adds the "Book files" action to a web novel; it never
/// makes it a book. Downloading a file creates a separate book entry; the web novel stays as it was.
public struct NovelPageInput: Sendable, Hashable {
    public var url: String
    /// The stored format of a downloaded book (`epub`, `pdf`, `mobi`, `fb2.zip`, ...); nil for a web novel.
    public var fileFormat: String?
    public var hasBookFiles: Bool
    public var chapterCount: Int
    public var fileMissing: Bool

    public init(url: String, fileFormat: String?, hasBookFiles: Bool, chapterCount: Int, fileMissing: Bool) {
        self.url = url
        self.fileFormat = fileFormat
        self.hasBookFiles = hasBookFiles
        self.chapterCount = chapterCount
        self.fileMissing = fileMissing
    }
}

public struct NovelPageState: Sendable, Hashable {
    public enum Entry: String, Sendable { case web, book }
    public enum Primary: String, Sendable {
        case readChapters, openEpub, openPdf, openExternal, bookFiles, importAgain, none
    }

    public enum Reader: String, Sendable { case chapters, epub, pdf, external, none }

    /// `toc`: an EPUB's table of contents (the spine as "Section n" when it has none); `chapters`: a web novel's
    /// chapter list; `outline`: a PDF's outline when it has one, else nothing; `none`: no Contents section.
    public enum Contents: String, Sendable { case toc, chapters, outline, none }

    public var entry: Entry
    public var primary: Primary
    public var reader: Reader
    /// The Contents section with its search is shown: a web novel's chapters or an EPUB's table of contents.
    /// Per-chapter downloads and updates stay web-only.
    public var chapterList: Bool
    /// What the Contents section lists.
    public var contents: Contents
    /// Refresh, check for new chapters and update notices are shown.
    public var updates: Bool
    /// The "Book files" action is shown.
    public var bookFilesAction: Bool
    /// The format badge text (upper case), nil for none.
    public var badge: String?

    public var isBook: Bool {
        entry == .book
    }

    public init(
        entry: Entry,
        primary: Primary,
        reader: Reader,
        chapterList: Bool,
        contents: Contents,
        updates: Bool,
        bookFilesAction: Bool,
        badge: String?
    ) {
        self.entry = entry
        self.primary = primary
        self.reader = reader
        self.chapterList = chapterList
        self.contents = contents
        self.updates = updates
        self.bookFilesAction = bookFilesAction
        self.badge = badge
    }

    public static let hashPrefix = "sha256:"
    /// A file downloaded from a plugin novel is stored as `<novel path>#file:<file url>`.
    public static let downloadedMarker = "#file:"

    /// The one function every title page, library cell and reader label asks.
    public static func of(_ input: NovelPageInput) -> NovelPageState {
        if input.url.hasPrefix(hashPrefix), let format = input.fileFormat?.lowercased(), !format.isEmpty {
            return book(format: format, missing: input.fileMissing, chapterCount: input.chapterCount)
        }
        let hasChapters = input.chapterCount > 0
        let filesOnly = !hasChapters && input.hasBookFiles
        return NovelPageState(
            entry: .web,
            primary: hasChapters ? .readChapters : (filesOnly ? .bookFiles : .none),
            reader: filesOnly ? .none : .chapters,
            chapterList: !filesOnly,
            contents: filesOnly ? .none : .chapters,
            updates: true,
            bookFilesAction: input.hasBookFiles,
            badge: nil
        )
    }

    private static func book(format: String, missing: Bool, chapterCount: Int) -> NovelPageState {
        let primary: Primary
        let reader: Reader
        if missing {
            (primary, reader) = (.importAgain, .none)
        } else if format == "epub" {
            (primary, reader) = (.openEpub, .epub)
        } else if format == "pdf" {
            (primary, reader) = (.openPdf, .pdf)
        } else {
            (primary, reader) = (.openExternal, .external)
        }
        let contents: Contents = if missing {
            .none
        } else if format == "epub" {
            chapterCount > 0 ? .toc : .none
        } else if format == "pdf" {
            .outline
        } else {
            .none
        }
        return NovelPageState(
            entry: .book,
            primary: primary,
            reader: reader,
            chapterList: contents == .toc,
            contents: contents,
            updates: false,
            bookFilesAction: false,
            badge: format.uppercased()
        )
    }

    /// The stored format of an entry's file, from the fields the database keeps (it has no format column): the
    /// extension of `filePath` (everything after the first dot of the file name, so `fb2.zip` stays whole); a
    /// restored `sha256:` entry has no path, so its single `.pdf` chapter says PDF, else EPUB. Nil for a web novel.
    public static func storedFormat(
        filePath: String?,
        url: String,
        fileSHA256: String?,
        firstChapterURL: String?
    ) -> String? {
        if let filePath {
            let name = filePath.split(separator: "/").last.map(String.init) ?? filePath
            if let dot = name.firstIndex(of: ".") {
                let ext = String(name[name.index(after: dot)...]).lowercased()
                if !ext.isEmpty {
                    return ext
                }
            }
            return "epub"
        }
        guard url.hasPrefix(hashPrefix) || fileSHA256 != nil || url.contains(downloadedMarker) else { return nil }
        return (firstChapterURL ?? "").lowercased().hasSuffix(".pdf") ? "pdf" : "epub"
    }
}
