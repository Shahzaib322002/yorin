import Foundation
import GRDB
import MangaCore
import MangaData
import Testing
@testable import Tachiyomi

struct DownloadedLibraryTests {
    private func makeRoot() throws -> URL {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("dl-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        return root
    }

    private func write(_ root: URL, _ path: String, pages: Int, bytes: Int = 100) throws {
        let directory = root.appendingPathComponent(path, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        for page in 0 ..< pages {
            try Data(count: bytes).write(to: directory.appendingPathComponent(String(format: "%03d.jpg", page)))
        }
    }

    private func manga(_ id: Int64, _ title: String, source: Int64 = 1) -> MangaRecord {
        var record = MangaRecord(source: source, manga: SManga(url: "/\(id)", title: title))
        record.id = id
        return record
    }

    @Test func scanListsFinishedChaptersAndSkipsTemporaryOnes() throws {
        let root = try makeRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        try write(root, "Source/Big/Chapter 1", pages: 5)
        try write(root, "Source/Big/Chapter 2", pages: 5)
        try write(root, "Source/Big/Chapter 3_tmp", pages: 2)
        try write(root, "Source/Small/Chapter 1", pages: 1)
        try write(root, "Source/Empty/Chapter 1_tmp", pages: 1)

        let scanned = DownloadedLibrary.scan(root: root)
        #expect(scanned.map(\.mangaFolder) == ["Big", "Small"])
        #expect(scanned[0].chapters.map(\.folderName) == ["Chapter 1", "Chapter 2"])
        #expect(scanned[0].chapters.allSatisfy { $0.pageCount == 5 })
        #expect(scanned[0].size > scanned[1].size)
    }

    @Test func matchUsesTheDownloadersFolderNames() throws {
        let root = try makeRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let record = manga(7, "What: A Title?")
        var chapter = ChapterRecord(mangaID: 7, chapter: SChapter(url: "/c1", name: "Ch. 1"), sourceOrder: 0)
        chapter.id = 70
        let folder = DownloadPaths.chapterDirectory(
            sourceName: "My Source (EN)",
            manga: record,
            chapter: chapter,
            root: root
        )
        try write(root, folder.path.replacingOccurrences(of: root.path + "/", with: ""), pages: 2)
        try write(root, "Unknown/Orphan/Chapter 9", pages: 1)

        let matched = DownloadedLibrary.match(
            DownloadedLibrary.scan(root: root),
            candidates: [(record, "My Source (EN)")],
            chapters: [7: [chapter]]
        )
        let found = try #require(matched.first { $0.manga != nil })
        #expect(found.manga?.id == 7)
        #expect(found.title == "What: A Title?")
        #expect(found.sourceName == "My Source (EN)")
        #expect(found.chapters.first?.record?.id == 70)
        #expect(found.chapters.first?.title == "Ch. 1")
        let orphan = try #require(matched.first { $0.manga == nil })
        #expect(orphan.title == "Orphan")
    }
}

struct LibraryStatsSummaryTests {
    private func item(_ id: Int64, status: Int, source: Int64, read: Int, total: Int, categories: String = "")
        throws -> LibraryManga {
        let row: Row = [
            "_id": id, "source": source, "url": "/m/\(id)", "title": "Manga \(id)", "status": status,
            "favorite": true, "initialized": true, "viewer": 0, "hideTitle": false, "chapter_flags": 0,
            "date_added": 0, "last_update": 0, "update_strategy": 0, "memo": "{}",
            "unread": total - read, "read_count": read, "bookmarks": 0, "total": total,
            "last_read": 0, "latest_fetch": 0, "category_ids": categories,
        ]
        return try LibraryManga(row: row)
    }

    @Test func totalsProgressAndGroups() throws {
        var reading = CategoryRecord(name: "Reading", order: 0)
        reading.id = 1
        let library = try [
            item(1, status: 1, source: 10, read: 10, total: 10, categories: "1"),
            item(2, status: 1, source: 10, read: 3, total: 10),
            item(3, status: 2, source: 20, read: 0, total: 5, categories: "1"),
        ]
        let summary = LibraryStatsSummary(library: library, sourceNames: [10: "Alpha"], categories: [reading])
        #expect(summary.series == 3)
        #expect(summary.chapters == 25)
        #expect(summary.read == 13)
        #expect(summary.unread == 12)
        #expect(summary.completedSeries == 1)
        #expect(summary.inProgressSeries == 1)
        #expect(summary.notStartedSeries == 1)
        #expect(summary.byStatus.map(\.name) == ["Ongoing", "Completed"])
        #expect(summary.bySource.map(\.name) == ["Alpha", "Source 20"])
        #expect(summary.byCategory.map(\.name) == ["Reading", "Default"])
        #expect(abs(summary.readFraction - 13.0 / 25.0) < 0.0001)
    }
}

/// Downloaded pages are named by their place in the chapter, so sorting the folder keeps the reading order.
struct DownloadPageNameTests {
    private let jpeg = Data([0xFF, 0xD8, 0xFF, 0xE0])

    @Test func namesFollowThePlaceInTheChapter() {
        let names = (0 ..< 12).map { DownloadManager.pageFileName(position: $0, of: 12, data: jpeg) }
        #expect(names.first == "001.jpg")
        #expect(names.last == "012.jpg")
        #expect(names.sorted() == names)
    }

    @Test func longChaptersGetMoreDigitsAndStillSort() {
        let names = (0 ..< 1200).map { DownloadManager.pageFileName(position: $0, of: 1200, data: jpeg) }
        #expect(names[999] == "1000.jpg")
        #expect(names[8] == "0009.jpg")
        #expect(names.sorted() == names)
    }
}
