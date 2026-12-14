import Foundation
import GRDB

/// The book takes the page's place (`docs/NOVELS_PLAN.md`, "Book files" > "Import"; fixture
/// `contracts/fixtures/novels/download/replace-cases.json`): after a book file is downloaded from a plugin entry
/// that has no chapters of its own, the book entry replaces it in the library (categories, date added, tracks, the
/// `details` link) and the entry leaves. A web novel with chapters keeps everything. The same rules run once at
/// startup over books downloaded before this existed.
public enum NovelBookPlace {
    /// What the rules look at in one `novel` row.
    public struct Entry: Hashable, Sendable {
        public var id: Int64
        public var sourceID: Int64
        public var url: String
        /// The row holds a stored book file.
        public var downloaded: Bool
        public var chapterCount: Int
        public var favorite: Bool
        public var dateAdded: Millis
        /// Sorted ascending.
        public var categories: [Int64]
        /// Sorted by tracker.
        public var tracks: [Track]
        /// The `details` link row's value, if any.
        public var details: String?

        public init(
            id: Int64, sourceID: Int64, url: String, downloaded: Bool, chapterCount: Int, favorite: Bool,
            dateAdded: Millis, categories: [Int64], tracks: [Track], details: String?
        ) {
            self.id = id
            self.sourceID = sourceID
            self.url = url
            self.downloaded = downloaded
            self.chapterCount = chapterCount
            self.favorite = favorite
            self.dateAdded = dateAdded
            self.categories = categories
            self.tracks = tracks
            self.details = details
        }
    }

    public struct Track: Hashable, Sendable {
        public var tracker: Int
        public var remoteID: Int64

        public init(tracker: Int, remoteID: Int64) {
            self.tracker = tracker
            self.remoteID = remoteID
        }
    }

    /// Where the title page goes after a download.
    public enum Navigate: String, Sendable {
        /// The book opens in the entry's place in the navigation history.
        case replace
        /// The entry's page stays.
        case stay
    }

    /// `novel_external_id` provider of the catalog details link (`contracts/fixtures/novels/details/link-cases.json`).
    static let detailsProvider = "details"

    /// No stored file and no chapters: a catalogue entry that only offers files (its page's reader is `none`).
    public static func filesOnly(_ entry: Entry) -> Bool {
        !entry.downloaded && entry.chapterCount == 0
    }

    /// Whether `book` was downloaded from `web`: same source, a stored file, url `<web url>#file:...`.
    public static func isFile(_ book: Entry, of web: Entry) -> Bool {
        book.id != web.id && book.sourceID == web.sourceID && book.downloaded
            && book.url.hasPrefix(web.url + "#file:")
    }

    /// The books take `web`'s place (the fixture's `takePlace`).
    public static func takePlace(_ web: inout Entry, books: inout [Entry]) {
        books.sort { $0.id < $1.id }
        for index in books.indices {
            books[index].favorite = true
            if web.favorite {
                books[index].categories = Array(Set(books[index].categories).union(web.categories)).sorted()
                books[index].dateAdded = web.dateAdded
            }
            if books[index].details == nil {
                books[index].details = web.details
            }
        }
        var kept: [Track] = []
        for track in web.tracks.sorted(by: { $0.tracker < $1.tracker }) {
            if let index = books.firstIndex(where: { !$0.tracks.contains { $0.tracker == track.tracker } }) {
                books[index].tracks.append(track)
                books[index].tracks.sort { $0.tracker < $1.tracker }
            } else {
                kept.append(track)
            }
        }
        web.tracks = kept
        if web.favorite {
            web.favorite = false
            web.categories = []
        }
    }

    /// After `book` was downloaded from `web`'s page at `now`: the book is in the library, and it takes a
    /// files-only entry's place.
    public static func afterDownload(web: inout Entry, book: inout Entry, now: Millis) -> Navigate {
        if !book.favorite {
            book.favorite = true
            book.dateAdded = now
        }
        guard filesOnly(web) else { return .stay }
        var books = [book]
        takePlace(&web, books: &books)
        book = books[0]
        return .replace
    }

    /// The startup pass: every files-only entry in the library with downloaded books gives them its place.
    public static func cleanup(_ entries: inout [Entry]) {
        entries.sort { $0.id < $1.id }
        for index in entries.indices {
            var web = entries[index]
            guard web.favorite, filesOnly(web) else { continue }
            let bookIndices = entries.indices.filter { isFile(entries[$0], of: web) }
            guard !bookIndices.isEmpty else { continue }
            var books = bookIndices.map { entries[$0] }
            takePlace(&web, books: &books)
            entries[index] = web
            for book in books {
                if let at = entries.firstIndex(where: { $0.id == book.id }) {
                    entries[at] = book
                }
            }
        }
    }
}

// MARK: - Over the database

public extension AppDatabase {
    /// `NovelBookPlace.afterDownload` over the database, in one transaction.
    @discardableResult
    func novelBookDownloaded(webID: Int64, bookID: Int64, now: Millis = .now) async throws -> NovelBookPlace.Navigate {
        try await writer.write { db in
            guard var web = try Self.bookPlaceEntry(webID, db: db),
                  var book = try Self.bookPlaceEntry(bookID, db: db)
            else { return .stay }
            let before = [web, book]
            let navigate = NovelBookPlace.afterDownload(web: &web, book: &book, now: now)
            try Self.storeBookPlace(web: before[0], before: before, after: [web, book], db: db)
            return navigate
        }
    }

    /// `NovelBookPlace.cleanup` over the database, in one transaction: the files-only entries in the library and
    /// their downloaded books. Returns how many entries left the library.
    @discardableResult
    func placeDownloadedBooks() async throws -> Int {
        try await writer.write { db in
            let webIDs = try Int64.fetchAll(db, sql: """
            SELECT _id FROM novel n WHERE favorite = 1 AND file_path IS NULL
                AND NOT EXISTS (SELECT 1 FROM novel_chapter c WHERE c.novel_id = n._id) ORDER BY _id
            """)
            var moved = 0
            for webID in webIDs {
                guard let web = try Self.bookPlaceEntry(webID, db: db), web.favorite,
                      NovelBookPlace.filesOnly(web) else { continue }
                let prefix = web.url + "#file:"
                let ids = try Int64.fetchAll(db, sql: """
                SELECT _id FROM novel WHERE source_id = ? AND file_path IS NOT NULL AND substr(url, 1, ?) = ?
                ORDER BY _id
                """, arguments: [web.sourceID, prefix.unicodeScalars.count, prefix])
                var books = try ids.compactMap { try Self.bookPlaceEntry($0, db: db) }
                    .filter { NovelBookPlace.isFile($0, of: web) }
                guard !books.isEmpty else { continue }
                let before = [web] + books
                var after = web
                NovelBookPlace.takePlace(&after, books: &books)
                try Self.storeBookPlace(web: web, before: before, after: [after] + books, db: db)
                moved += 1
            }
            return moved
        }
    }

    /// The row as the rules see it.
    internal static func bookPlaceEntry(_ id: Int64, db: Database) throws -> NovelBookPlace.Entry? {
        guard let novel = try NovelRecord.fetchOne(db, key: id) else { return nil }
        let chapters = try Int.fetchOne(
            db, sql: "SELECT COUNT(*) FROM novel_chapter WHERE novel_id = ?", arguments: [id]
        ) ?? 0
        let categories = try Int64.fetchAll(
            db, sql: "SELECT category_id FROM novel_categories WHERE novel_id = ? ORDER BY category_id", arguments: [id]
        )
        let tracks = try NovelTrackRecord
            .filter(NovelTrackRecord.CodingKeys.novelID == id)
            .order(NovelTrackRecord.CodingKeys.trackerID)
            .fetchAll(db)
            .map { NovelBookPlace.Track(tracker: $0.trackerID, remoteID: $0.remoteID) }
        let details = try String.fetchOne(
            db,
            sql: "SELECT value FROM novel_external_id WHERE novel_id = ? AND provider = ?",
            arguments: [id, NovelBookPlace.detailsProvider]
        )
        return NovelBookPlace.Entry(
            id: id, sourceID: novel.sourceID, url: novel.url, downloaded: novel.filePath != nil,
            chapterCount: chapters, favorite: novel.favorite, dateAdded: novel.dateAdded,
            categories: categories, tracks: tracks, details: details
        )
    }

    /// Writes what the rules changed: library state, categories, the `details` link, and the tracks that moved
    /// (deleted from `web`, inserted on the book, so sync sees both).
    internal static func storeBookPlace(
        web: NovelBookPlace.Entry,
        before: [NovelBookPlace.Entry],
        after: [NovelBookPlace.Entry],
        db: Database
    ) throws {
        typealias Columns = NovelTrackRecord.CodingKeys
        let webTracks = try NovelTrackRecord.filter(Columns.novelID == web.id).fetchAll(db)
        for new in after {
            guard let old = before.first(where: { $0.id == new.id }) else { continue }
            if old.favorite != new.favorite || old.dateAdded != new.dateAdded {
                try db.execute(
                    sql: "UPDATE novel SET favorite = ?, date_added = ? WHERE _id = ?",
                    arguments: [new.favorite, new.dateAdded, new.id]
                )
            }
            if old.categories != new.categories {
                try NovelCategoryLinkRecord.filter(NovelCategoryLinkRecord.CodingKeys.novelID == new.id).deleteAll(db)
                for categoryID in new.categories {
                    var link = NovelCategoryLinkRecord(novelID: new.id, categoryID: categoryID)
                    try link.insert(db)
                }
            }
            if old.details != new.details, let value = new.details {
                try NovelExternalIDRecord(novelID: new.id, provider: NovelBookPlace.detailsProvider, value: value)
                    .insert(db, onConflict: .replace)
            }
            guard new.id != web.id else { continue }
            for track in new.tracks where !old.tracks.contains(where: { $0.tracker == track.tracker }) {
                guard var row = webTracks.first(where: { $0.trackerID == track.tracker }) else { continue }
                _ = try NovelTrackRecord
                    .filter(Columns.novelID == web.id && Columns.trackerID == track.tracker)
                    .deleteAll(db)
                row.id = nil
                row.novelID = new.id
                try row.insert(db)
            }
        }
    }
}
