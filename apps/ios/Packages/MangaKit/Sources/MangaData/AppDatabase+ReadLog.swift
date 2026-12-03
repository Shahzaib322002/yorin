import Foundation
import GRDB

/// One read chapter with everything needed to describe it elsewhere: the source, the series'
/// and chapter's URLs, the displayed title and genres (custom edits applied), and the history
/// times.
public struct ReadChapterEntry: Equatable, Sendable {
    public var sourceID: Int64
    public var sourceName: String?
    public var mangaURL: String
    public var mangaTitle: String
    public var thumbnailURL: String?
    public var genre: String?
    public var chapterURL: String
    public var chapterName: String
    public var chapterNumber: Double
    public var lastRead: Millis
    public var timeRead: Millis
    /// The chapter is marked read (finished).
    public var read: Bool

    public init(
        sourceID: Int64,
        sourceName: String?,
        mangaURL: String,
        mangaTitle: String,
        thumbnailURL: String?,
        genre: String?,
        chapterURL: String,
        chapterName: String,
        chapterNumber: Double,
        lastRead: Millis,
        timeRead: Millis,
        read: Bool = true
    ) {
        self.sourceID = sourceID
        self.sourceName = sourceName
        self.mangaURL = mangaURL
        self.mangaTitle = mangaTitle
        self.thumbnailURL = thumbnailURL
        self.genre = genre
        self.chapterURL = chapterURL
        self.chapterName = chapterName
        self.chapterNumber = chapterNumber
        self.lastRead = lastRead
        self.timeRead = timeRead
        self.read = read
    }
}

public extension AppDatabase {
    /// Chapters with a history entry read at or after `since` (and after 0), oldest first.
    /// Library or not; chapters marked read without history are left out.
    func readChapterLog(since: Millis) async throws -> [ReadChapterEntry] {
        try await writer.read { db in
            try Row.fetchAll(db, sql: """
            SELECT m.source, s.name, m.url, COALESCE(ci.title, m.title), m.thumbnail_url,
                   COALESCE(ci.genre, m.genre), c.url, c.name, c.chapter_number,
                   COALESCE(h.history_last_read, 0), COALESCE(h.history_time_read, 0), c.read
            FROM chapters c
            JOIN mangas m ON m._id = c.manga_id
            JOIN history h ON h.history_chapter_id = c._id
            LEFT JOIN sources s ON s._id = m.source
            LEFT JOIN manga_custom_info ci ON ci.manga_id = m._id
            WHERE h.history_last_read > 0 AND h.history_last_read >= ?
            ORDER BY h.history_last_read ASC
            """, arguments: [since]).map { row in
                ReadChapterEntry(
                    sourceID: row[0],
                    sourceName: row[1],
                    mangaURL: row[2],
                    mangaTitle: row[3],
                    thumbnailURL: row[4],
                    genre: row[5],
                    chapterURL: row[6],
                    chapterName: row[7],
                    chapterNumber: row[8],
                    lastRead: row[9],
                    timeRead: row[10],
                    read: row[11]
                )
            }
        }
    }
}
