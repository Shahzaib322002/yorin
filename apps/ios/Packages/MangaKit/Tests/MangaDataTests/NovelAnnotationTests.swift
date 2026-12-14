import Foundation
import GRDB
import Testing
@testable import MangaData

/// Novel annotations: the table, the repository and `BackupNovel.19`, against
/// `contracts/fixtures/novels/annotations` (`backup-cases.json`, `merge-cases.json`), which Android and desktop
/// read too.
struct NovelAnnotationTests {
    private static func fixture(_ name: String) throws -> [String: Any] {
        var url = URL(fileURLWithPath: #filePath)
        for _ in 0 ..< 7 {
            url.deleteLastPathComponent()
        }
        let file = url.appendingPathComponent("contracts/fixtures/novels/annotations/\(name)")
        return try #require(JSONSerialization.jsonObject(with: Data(contentsOf: file)) as? [String: Any])
    }

    private static func hex(_ text: String) -> Data {
        var data = Data()
        var index = text.startIndex
        while index < text.endIndex {
            let next = text.index(index, offsetBy: 2)
            data.append(UInt8(text[index ..< next], radix: 16) ?? 0)
            index = next
        }
        return data
    }

    private static func annotation(_ json: [String: Any]) throws -> BackupNovelAnnotation {
        var annotation = try BackupNovelAnnotation(
            chapterURL: #require(json["chapterUrl"] as? String),
            locator: #require(json["locator"] as? String)
        )
        annotation.kind = try #require(json["kind"] as? Int)
        annotation.color = try #require(json["color"] as? Int)
        annotation.text = try #require(json["text"] as? String)
        annotation.note = try #require(json["note"] as? String)
        annotation.createdAt = try #require((json["createdAt"] as? NSNumber)?.int64Value)
        annotation.updatedAt = try #require((json["updatedAt"] as? NSNumber)?.int64Value)
        return annotation
    }

    private static func annotations(_ value: Any?) throws -> [BackupNovelAnnotation] {
        try #require(value as? [[String: Any]]).map(annotation)
    }

    private static func stored(novelID: Int64, db: Database) throws -> [BackupNovelAnnotation] {
        try Row.fetchAll(db, sql: """
        SELECT chapter_url, locator, kind, color, text, note, created_at, updated_at FROM novel_annotation
        WHERE novel_id = ? ORDER BY chapter_url, locator, kind
        """, arguments: [novelID]).map { row in
            var annotation = BackupNovelAnnotation(chapterURL: row[0], locator: row[1])
            annotation.kind = row[2]
            annotation.color = row[3]
            annotation.text = row[4]
            annotation.note = row[5]
            annotation.createdAt = row[6]
            annotation.updatedAt = row[7]
            return annotation
        }
    }

    private static func novel(in database: AppDatabase) async throws -> Int64 {
        var novel = try await database.networkToLocalNovel(
            NovelRecord(sourceID: 4242, url: "/novel/quiet-tower", title: "The Quiet Tower")
        )
        novel.favorite = true
        novel = try await database.save(novel)
        return try #require(novel.id)
    }

    @Test func backupCasesEncodeAndDecodeByteForByte() throws {
        let fixture = try Self.fixture("backup-cases.json")
        let cases = try #require(fixture["annotations"] as? [[String: Any]])
        #expect(cases.count == 3)
        for testCase in cases {
            let want = try Self.annotation(#require(testCase["annotation"] as? [String: Any]))
            let bytes = try Self.hex(#require(testCase["hex"] as? String))
            #expect(want.protobuf() == bytes, "\(testCase["name"] ?? "")")
            #expect(try BackupNovelAnnotation(protobuf: bytes) == want)
        }
        let novelCase = try #require(fixture["novel"] as? [String: Any])
        let source = try #require(Int64(novelCase["source"] as? String ?? ""))
        var novel = try BackupNovel(source: source, url: #require(novelCase["url"] as? String))
        novel.title = try #require(novelCase["title"] as? String)
        novel.annotations = try Self.annotations(novelCase["annotations"])
        let bytes = try Self.hex(#require(novelCase["hex"] as? String))
        #expect(novel.protobuf() == bytes)
        #expect(try BackupNovel(protobuf: bytes) == novel)
    }

    @Test func mergeCasesRestoreByTheRules() async throws {
        let cases = try #require(Self.fixture("merge-cases.json")["cases"] as? [[String: Any]])
        #expect(cases.count >= 9)
        for testCase in cases {
            let name = testCase["name"] as? String ?? ""
            let database = try AppDatabase.inMemory()
            let novelID = try await Self.novel(in: database)
            let local = try Self.annotations(testCase["local"])
            let backup = try Self.annotations(testCase["backup"])
            let expected = try Self.annotations(testCase["expected"])
            let (added, rows) = try await database.writer.write { db in
                for row in local {
                    try db.execute(sql: """
                    INSERT INTO novel_annotation (novel_id, chapter_url, locator, kind, color, text, note, created_at,
                        updated_at) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?)
                    """, arguments: [
                        novelID, row.chapterURL, row.locator, row.kind, row.color, row.text, row.note,
                        row.createdAt, row.updatedAt,
                    ])
                }
                let added = try AppDatabase.restoreAnnotations(backup, novelID: novelID, db: db)
                return try (added, Self.stored(novelID: novelID, db: db))
            }
            #expect(added == testCase["added"] as? Int, "\(name)")
            #expect(rows == expected, "\(name)")
        }
    }

    @Test func annotationsRoundTripThroughABackup() async throws {
        let novelCase = try Self.fixture("backup-cases.json")["novel"] as? [String: Any]
        let wanted = try Self.annotations(novelCase?["annotations"])
        let database = try AppDatabase.inMemory()
        let novelID = try await Self.novel(in: database)
        try await database.writer.write { db in
            _ = try AppDatabase.restoreAnnotations(wanted, novelID: novelID, db: db)
        }
        let written = try await database.createBackup()
        #expect(written.novels.first?.annotations == wanted)
        let decoded = try Backup.decode(written.encoded())
        #expect(decoded.novels == written.novels)

        let target = try AppDatabase.inMemory()
        let result = try await target.restore(decoded)
        #expect(result.errors.isEmpty)
        let restored = try #require(try await target.novel(sourceID: 4242, url: "/novel/quiet-tower")?.id)
        #expect(try await target.writer.read { try Self.stored(novelID: restored, db: $0) } == wanted)
        // The same restore again changes nothing.
        _ = try await target.restore(decoded)
        #expect(try await target.novelAnnotations(novelID: restored).count == 2)
    }

    @Test func savingUpsertsByKeyClampsAndDeletes() async throws {
        let database = try AppDatabase.inMemory()
        let novelID = try await Self.novel(in: database)
        let locator = "{\"v\":1,\"b\":2,\"o\":0}"
        let first = try await database.saveNovelAnnotation(
            NovelAnnotationRecord(novelID: novelID, chapterURL: "/c/1", locator: locator, kind: .highlight, color: 1),
            now: 100
        )
        #expect(first.createdAt == 100 && first.updatedAt == 100)

        var again = NovelAnnotationRecord(
            novelID: novelID, chapterURL: "/c/1", locator: locator, kind: .highlight, color: 9,
            text: String(repeating: "夜", count: NovelAnnotationRecord.maxTextLength + 5), note: "a note"
        )
        again = try await database.saveNovelAnnotation(again, now: 200)
        #expect(again.id == first.id)
        #expect(again.createdAt == 100 && again.updatedAt == 200 && again.color == 3)
        #expect(again.text.unicodeScalars.count == NovelAnnotationRecord.maxTextLength)

        let bookmark = try await database.saveNovelAnnotation(
            NovelAnnotationRecord(novelID: novelID, chapterURL: "/c/1", locator: locator), now: 300
        )
        #expect(bookmark.id != first.id)
        #expect(try await database.novelAnnotations(novelID: novelID).count == 2)
        #expect(try await database.novelAnnotations(novelID: novelID, chapterURL: "/c/2").isEmpty)

        try await database.deleteNovelAnnotation(id: #require(again.id))
        #expect(try await database.novelAnnotations(novelID: novelID).map(\.id) == [bookmark.id])
    }
}
