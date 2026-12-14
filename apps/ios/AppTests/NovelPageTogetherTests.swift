import Foundation
import MangaData
import NovelCore
import Testing
import UIKit
@testable import Tachiyomi

// swiftlint:disable function_body_length
/// "Together" in `contracts/fixtures/novels/page/page-states.json`: downloading a listed file of a web novel makes a
/// separate book entry with the detected format; the web novel is unchanged.
@MainActor
struct NovelPageTogetherTests {
    private static let pluginSource: Int64 = 424_242

    private func fixtureEPUB() throws -> URL {
        var url = URL(fileURLWithPath: #filePath)
        while url.pathComponents.count > 1,
              !FileManager.default.fileExists(atPath: url.appendingPathComponent("contracts").path) {
            url.deleteLastPathComponent()
        }
        let source = url.appendingPathComponent("contracts/fixtures/novels/epub/epub2-ncx.epub")
        let copy = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).epub")
        try FileManager.default.copyItem(at: source, to: copy)
        return copy
    }

    @Test func downloadingAFileAddsABookEntryAndLeavesTheWebNovel() async throws {
        let database = try AppDatabase.inMemory()
        let books = NovelBookCache()
        var web = NovelRecord(kind: .web, sourceID: Self.pluginSource, url: "novel/short-tale", title: "Short Tale")
        web = try await database.networkToLocalNovel(web)
        let webID = try #require(web.id)
        try await database.syncNovelChapters(
            (1 ... 3)
                .map { NovelChapterRecord(novelID: webID, url: "c/\($0)", name: "Chapter \($0)", number: Double($0)) },
            novelID: webID
        )
        let before = try #require(try await database.novel(id: webID))
        let beforeChapters = try await database.novelChapters(novelID: webID)
        #expect(NovelFiles.pageState(of: before, chapters: beforeChapters, hasBookFiles: true).primary == .readChapters)

        // The plugin's hint said PDF; the bytes are an EPUB, and the detected format is what the importer gets.
        let origin = NovelImporter.Origin(
            sourceID: Self.pluginSource,
            url: "novel/short-tale#file:https://files.example.org/short-tale.pdf",
            title: "Short Tale",
            fileMetadataFirst: true
        )
        let imported = try await NovelImporter.importDownloaded(
            fixtureEPUB(),
            format: .epub,
            database: database,
            books: books,
            origin: origin
        )
        #expect(imported.isNew)
        #expect(imported.novelID != webID)
        let book = try #require(try await database.novel(id: imported.novelID))
        let bookChapters = try await database.novelChapters(novelID: imported.novelID)
        #expect(book.kind == .book)
        #expect(NovelFiles.fileFormat(of: book) == "epub")
        let bookState = NovelFiles.pageState(of: book, chapters: bookChapters)
        #expect(bookState.primary == .openEpub)
        // An EPUB with chapters lists its contents (page-states.json); a book has no updates or Book files.
        #expect(bookState.contents == .toc && bookState.chapterList)
        #expect(!bookState.updates && !bookState.bookFilesAction)
        #expect(bookState.badge == "EPUB")

        // The web novel: same id, url, no file, same chapters, still a web novel.
        let after = try #require(try await database.novel(id: webID))
        #expect(after.url == "novel/short-tale")
        #expect(after.kind == .web)
        #expect(after.filePath == nil && after.fileSHA256 == nil)
        #expect(NovelFiles.fileFormat(of: after) == nil)
        let afterChapters = try await database.novelChapters(novelID: webID)
        #expect(afterChapters.map(\.url) == beforeChapters.map(\.url))
        let webState = NovelFiles.pageState(of: after, chapters: afterChapters, hasBookFiles: true)
        #expect(webState.entry == .web && webState.bookFilesAction && webState.chapterList)

        // The same file again finds the same book entry.
        let again = try await NovelImporter.importDownloaded(
            fixtureEPUB(),
            format: .epub,
            database: database,
            books: books,
            origin: origin
        )
        #expect(again.novelID == imported.novelID && !again.isNew)
    }
}

// swiftlint:enable function_body_length
