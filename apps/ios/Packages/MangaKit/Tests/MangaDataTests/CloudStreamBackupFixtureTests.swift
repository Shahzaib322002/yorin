import Foundation
import Testing
@testable import MangaData

/// `cloudstream_small.tachibk`, made by Android: the manga of `manga_repos_small` plus top-level 7705 (CloudStream
/// repositories, Android only). iOS has no CloudStream: it reads the backup without error, skips 7705 and never
/// writes it, like Mihon's extension repos (106).
struct CloudStreamBackupFixtureTests {
    static func raw() throws -> Data {
        let url = MediaFixtureExportTests.directory.appendingPathComponent("cloudstream_small.tachibk")
        return try Gzip.decompress(Data(contentsOf: url))
    }

    static func expected() throws -> [String: Any] {
        let url = MediaFixtureExportTests.directory.appendingPathComponent("cloudstream_expected.json")
        let root = try JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any]
        return try #require(root?["cloudstream_small"] as? [String: Any])
    }

    @Test func readsTheBackupAndSkips7705() throws {
        let raw = try Self.raw()
        let expected = try Self.expected()
        #expect(MediaFixtureExportTests.sha256(raw) == expected["protobufSha256"] as? String)
        #expect(try MediaFixtureExportTests.topLevelFields(raw).contains(BackupFieldPlan.Top.cloudStreamRepos))

        let decoded = try Backup(protobuf: raw)
        #expect(decoded.manga.map(\.title) == expected["mangaTitles"] as? [String])
        #expect(decoded.extras == nil)
        #expect(decoded == MangaGolden.backup())
    }

    @Test func writesTheMangaBackUnchangedWithout7705() throws {
        let raw = try Self.raw()
        let rewritten = try Backup(protobuf: raw).protobuf()
        #expect(rewritten == (try StockMihonShape(raw).reencoded()))
        #expect(try !MediaFixtureExportTests.topLevelFields(rewritten).contains(BackupFieldPlan.Top.cloudStreamRepos))
        let mangaOnly = try MediaFixtureExportTests.sha256(StockMihonShape(raw).reencoded())
        #expect(mangaOnly == (try Self.expected()["mangaOnlySha256"] as? String))
    }

    @Test func neverWrittenHere() async throws {
        let backup = try await AppDatabase.inMemory().createBackup()
        #expect(try !MediaFixtureExportTests.topLevelFields(backup.protobuf())
            .contains(BackupFieldPlan.Top.cloudStreamRepos))
    }
}
