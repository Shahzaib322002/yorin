import Foundation
import GRDB
import Testing
@testable import MangaData
@testable import YorinAccount

/// The kind a novel gets when account sync creates it from another device's library row.
struct NovelCloudKindTests {
    private func device() throws -> AppDatabase {
        try AppDatabase.inMemory()
    }

    private func row(source: Int64, url: String, kind: String? = nil) -> CloudRow {
        var data: [String: CloudJSON] = ["title": .string("A book"), "favorite": .bool(true)]
        if let kind {
            data["novel_kind"] = .string(kind)
        }
        return CloudRow(
            table: .library,
            itemKey: "novel:\(source):\(url)",
            kind: "novel",
            data: data,
            updatedAt: 1_800_000_000_000
        )
    }

    private func created(_ database: AppDatabase, source: Int64, url: String) async throws -> NovelRecord {
        try #require(try await database.novel(sourceID: source, url: url))
    }

    @Test func theRowsOwnKindWins() async throws {
        let database = try device()
        _ = try await database.cloudApply([
            row(source: 11, url: "/n/1", kind: "light"),
            row(source: 11, url: "/n/2", kind: "book"),
            row(source: 12, url: "/n/3", kind: "web"),
        ], offset: 0)
        #expect(try await created(database, source: 11, url: "/n/1").kind == .light)
        #expect(try await created(database, source: 11, url: "/n/2").kind == .book)
        #expect(try await created(database, source: 12, url: "/n/3").kind == .web)
    }

    @Test func aLocalBookAndGutenbergAreBooks() async throws {
        let database = try device()
        let hash = "sha256:" + String(repeating: "ab", count: 32)
        _ = try await database.cloudApply([
            row(source: NovelBookSources.localSourceID, url: hash),
            row(source: NovelBookSources.gutenbergSourceID, url: "1342"),
        ], offset: 0)
        let local = try await created(database, source: NovelBookSources.localSourceID, url: hash)
        #expect(local.kind == .book)
        #expect(local.fileSHA256 == String(repeating: "ab", count: 32))
        #expect(try await created(database, source: NovelBookSources.gutenbergSourceID, url: "1342").kind == .book)
    }

    @Test func anOPDSServerTheDeviceKnowsGivesBooks() async throws {
        let database = try device()
        let opds: Int64 = 4_242_000_111
        NovelBookSources.register([opds])
        _ = try await database.cloudApply([row(source: opds, url: "urn:uuid:5b0f2c1e-0001")], offset: 0)
        #expect(try await created(database, source: opds, url: "urn:uuid:5b0f2c1e-0001").kind == .book)
    }

    @Test func aSourceKeepsTheKindItsOtherNovelsHave() async throws {
        let database = try device()
        _ = try await database.cloudApply([row(source: 21, url: "/a", kind: "light")], offset: 0)
        _ = try await database.cloudApply([row(source: 21, url: "/b")], offset: 0)
        #expect(try await created(database, source: 21, url: "/b").kind == .light)
        _ = try await database.cloudApply([row(source: 22, url: "/c")], offset: 0)
        #expect(try await created(database, source: 22, url: "/c").kind == .web)
    }

    @Test func theKindGoesOutWithTheRow() async throws {
        let database = try device()
        _ = try await database.cloudApply([row(source: 31, url: "/n", kind: "light")], offset: 0)
        let rows = try await database.writer.read { try CloudLocalReader(db: $0).novelLibrary() }
        let sent = try #require(rows.first { $0.itemKey == "novel:31:/n" })
        #expect(sent.data["novel_kind"]?.string == "light")
    }

    @Test func inferenceRules() {
        #expect(NovelBookSources.inferredKind(declared: "book", sourceID: 1, url: "x") == .book)
        #expect(NovelBookSources.inferredKind(declared: "nonsense", sourceID: 1, url: "x") == .web)
        #expect(NovelBookSources.inferredKind(declared: nil, sourceID: 1, url: "sha256:ab") == .book)
        #expect(NovelBookSources.inferredKind(declared: nil, sourceID: 1, url: "x", siblingKind: .light) == .light)
    }
}
