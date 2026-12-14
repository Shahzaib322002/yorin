import Foundation
import GRDB
import Testing
@testable import MangaData
@testable import YorinAccount

/// `contracts/fixtures/sync/novel-merge-cases.json`: the merge cases for Novels, a separate file in the shape of
/// `merge-cases.json`.
enum NovelSyncFixtures {
    static func cases() throws -> [SyncFixtures.Case] {
        let data = try Data(contentsOf: SyncFixtures.root.appendingPathComponent("novel-merge-cases.json"))
        let json = try JSONDecoder().decode(CloudJSON.self, from: data)
        return try (json["cases"]?.array ?? []).map { entry in
            let table = try #require(entry["table"]?.string.flatMap(CloudTable.init(rawValue:)))
            let local = entry["local"]?.object.flatMap { CloudRow(table: table, json: $0) }
            let incoming = try #require(entry["incoming"]?.object.flatMap { CloudRow(table: table, json: $0) })
            return SyncFixtures.Case(
                name: entry["name"]?.string ?? "",
                table: table,
                local: local,
                incoming: incoming,
                expectIncoming: entry["expect"]?.string == "incoming"
            )
        }
    }
}

struct NovelMergeFixtureTests {
    @Test func fixtureFileHasCases() throws {
        #expect(try NovelSyncFixtures.cases().count == 18)
    }

    @Test(arguments: try NovelSyncFixtures.cases())
    func mergeCase(_ fixture: SyncFixtures.Case) {
        #expect(CloudMerge.incomingWins(local: fixture.local, incoming: fixture.incoming) == fixture.expectIncoming)
    }

    @Test(arguments: try NovelSyncFixtures.cases().filter { $0.table == .library })
    func libraryCaseThroughTheDatabase(_ fixture: SyncFixtures.Case) async throws {
        let database = try AppDatabase.inMemory()
        if let local = fixture.local {
            _ = try await database.cloudApply([local], offset: 0)
        }
        _ = try await database.cloudApply([fixture.incoming], offset: 0)
        let after = try await database.cloudLocalRow(fixture.incoming)
        let winner = fixture.expectIncoming ? fixture.incoming : fixture.local
        if let winner, !winner.deleted {
            #expect(after?.data["title"] == winner.data["title"])
            #expect(after?.data["favorite"] == winner.data["favorite"])
            #expect(after?.kind == "novel")
        } else if fixture.expectIncoming {
            #expect(after?.data["favorite"] == .bool(false))
        } else if fixture.local == nil {
            #expect(after == nil)
        }
    }

    /// The case with a missing `position_ms` tests the rule on the rows as written; a database row always has one.
    @Test(arguments: try NovelSyncFixtures.cases()
        .filter { $0.table == .progress && $0.name != "novel locator tie with a missing position_ms counts as zero" })
    func progressCaseThroughTheDatabase(_ fixture: SyncFixtures.Case) async throws {
        let database = try AppDatabase.inMemory()
        let novel = try #require(CloudKeys.parseNovel(fixture.incoming.itemKey))
        let stored = try await database.networkToLocalNovel(NovelRecord(
            sourceID: novel.source,
            url: novel.url,
            title: "N"
        ))
        let chapterURL = String(fixture.incoming.unitKey.dropFirst(3))
        _ = try await database.syncNovelChapters(
            [NovelChapterRecord(novelID: #require(stored.id), url: chapterURL, name: "Chapter 48", number: 48)],
            novelID: #require(stored.id)
        )
        if let local = fixture.local {
            _ = try await database.cloudApply([local], offset: 0)
        }
        _ = try await database.cloudApply([fixture.incoming], offset: 0)
        let after = try #require(try await database.cloudLocalRow(fixture.incoming))
        let winner = fixture.expectIncoming ? fixture.incoming : try #require(fixture.local)
        if winner.deleted {
            #expect(after.data["read"] == .bool(false) && after.data["locator"] == .string(""))
            #expect(after.data["progress"] == .number(0))
        } else {
            for field in ["read", "locator", "progress", "position_ms"] {
                #expect(after.data[field] == winner.data[field], "\(field)")
            }
        }
    }

    @Test func positionIsTheProgressInMillionths() async throws {
        let database = try AppDatabase.inMemory()
        let stored = try await database.networkToLocalNovel(NovelRecord(sourceID: 7, url: "/n", title: "N"))
        let id = try #require(stored.id)
        _ = try await database.syncNovelChapters(
            [NovelChapterRecord(novelID: id, url: "/n/1", name: "One")],
            novelID: id
        )
        let chapter = try #require(try await database.novelChapters(novelID: id).first?.id)
        try await database.saveNovelProgress(
            chapterID: chapter,
            NovelProgress(locator: "{}", progress: 0.4213),
            at: 5000
        )
        let rows = try await database.cloudChangedRows(since: nil, offset: 0)
        let progress = try #require(rows.first { $0.table == .progress })
        #expect(progress.itemKey == "novel:7:/n" && progress.unitKey == "ch:/n/1")
        #expect(progress.data["position_ms"] == .number(421_300) && progress.data["progress"] == .number(0.4213))
        #expect(progress.data["locator"] == .string("{}") && progress.data["read_at"] == .number(5000))
    }

    @Test func novelCategoriesTravelAsKindNovel() async throws {
        let database = try AppDatabase.inMemory()
        let row = CloudRow(
            table: .categories,
            categoryKey: "novel:reading",
            data: ["name": .string("Reading"), "order": .number(3), "kind": .string("novel")],
            updatedAt: 1000
        )
        let other = CloudRow(
            table: .categories,
            categoryKey: "future:reading",
            data: ["name": .string("Reading"), "kind": .string("future")],
            updatedAt: 1000
        )
        _ = try await database.cloudApply([row, other], offset: 0)
        let categories = try await database.novelCategories()
        #expect(categories.map(\.name) == ["Reading"] && categories.first?.order == 3)
        #expect(try await database.mediaCategories().isEmpty)
        // A deleted category is a tombstone on the next push.
        try await database.deleteNovelCategory(id: #require(categories.first?.id))
        let pushed = try await database.cloudChangedRows(since: nil, offset: 0).filter { $0.table == .categories }
        #expect(pushed.map(\.categoryKey) == ["novel:reading"] && pushed.first?.deleted == true)
    }

    @Test func unknownPrefixesAreSkippedAndNeverPushed() async throws {
        let database = try AppDatabase.inMemory()
        let library = CloudRow(
            table: .library,
            itemKey: "book:5:/x",
            kind: "book",
            data: ["title": .string("X"), "favorite": .bool(true)],
            updatedAt: 1000
        )
        let progress = CloudRow(
            table: .progress,
            itemKey: "book:5:/x",
            unitKey: "ch:/x/1",
            data: ["read": .bool(true)],
            updatedAt: 1000
        )
        let report = try await database.cloudApply([library, progress], offset: 0)
        #expect(report.total == 0)
        #expect(try await database.cloudChangedRows(since: nil, offset: 0).isEmpty)
        #expect(try await database.library().isEmpty)
        #expect(try await database.mediaLibrary().isEmpty)
        #expect(try await database.novelLibrary().isEmpty)
    }
}
