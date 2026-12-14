import Foundation
import Testing
@testable import MangaData

/// Manga source repos in a `.tachibk` (`ShioriExtras` 7): the golden fixture `manga_repos_small.tachibk`, the
/// bytes, and the options that carry them in. Rewrite the fixture with `WRITE_MEDIA_FIXTURES=1`. The restore cases
/// (`manga_repos_cases.json`) run in `YorinAccountTests`, with the setup URL normalisation.
struct MangaRepoBackupTests {
    static let repos = [
        BackupMangaSourceRepo(url: "https://example.org/yorin/index.json", name: "Example JS", kind: "yorin-js"),
        BackupMangaSourceRepo(url: "https://example.org/aidoku/index.min.json", name: "Example Aidoku", kind: "aidoku"),
        BackupMangaSourceRepo(url: "https://example.org/later/index.json", name: "", kind: "example-future"),
    ]

    static func fixture() -> Backup {
        var backup = MangaGolden.backup()
        backup.extras = ShioriExtras(mangaRepos: repos)
        return backup
    }

    @Test func goldenFixtureMatchesTheModel() throws {
        let directory = MediaFixtureExportTests.directory
        let url = directory.appendingPathComponent("manga_repos_small.tachibk")
        let backup = Self.fixture()
        if MediaFixtureExportTests.write {
            try backup.encoded().write(to: url)
        }
        let raw = try Gzip.decompress(Data(contentsOf: url))
        #expect(raw == backup.protobuf(), "manga_repos_small is stale; rerun with WRITE_MEDIA_FIXTURES=1")
        let decoded = try Backup(protobuf: raw)
        #expect(decoded == backup)
        #expect(decoded.extras?.mangaRepos == Self.repos)

        let mihon = try StockMihonShape(raw)
        let summary: [String: Any] = try [
            "manga_repos_small": [
                "protobufSha256": MediaFixtureExportTests.sha256(raw),
                "mangaOnlySha256": MediaFixtureExportTests.sha256(mihon.reencoded()),
                "mangaTitles": decoded.manga.map(\.title),
                "topLevelFields": MediaFixtureExportTests.topLevelFields(raw),
                "extras": [
                    "formatVersion": decoded.extras?.formatVersion ?? 0,
                    "appId": decoded.extras?.appID ?? "",
                    "mangaRepos": (decoded.extras?.mangaRepos ?? []).map {
                        ["url": $0.url, "name": $0.name, "kind": $0.kind]
                    },
                ],
            ],
        ]
        let json = try JSONSerialization.data(withJSONObject: summary, options: [.prettyPrinted, .sortedKeys])
        let summaryURL = directory.appendingPathComponent("manga_repos_expected.json")
        if MediaFixtureExportTests.write {
            try json.write(to: summaryURL)
        }
        let committed = try JSONSerialization.jsonObject(with: Data(contentsOf: summaryURL)) as? NSDictionary
        #expect(try committed == (JSONSerialization.jsonObject(with: json) as? NSDictionary))
    }

    /// Field 7 adds nothing to what stock Mihon reads: 1/2/101 keep their bytes.
    @Test func mangaBytesDontChange() throws {
        let plain = try StockMihonShape(MangaGolden.backup().protobuf()).reencoded()
        let withRepos = try StockMihonShape(Self.fixture().protobuf()).reencoded()
        #expect(plain == withRepos)
    }

    /// The exact bytes of one entry: url, name and kind always written, even when empty.
    @Test func entryBytes() throws {
        let entry = BackupMangaSourceRepo(url: "u", name: "", kind: "aidoku").protobuf()
        #expect(Array(entry) == [0x0A, 0x01, 0x75, 0x12, 0x00, 0x1A, 0x06] + Array("aidoku".utf8))
        let extras = ShioriExtras(mangaRepos: [BackupMangaSourceRepo(url: "u", kind: "aidoku")]).protobuf()
        // formatVersion 1, appId, then field 7 (tag 0x3A).
        #expect(extras.contains(0x3A))
        #expect(try ShioriExtras(protobuf: extras).mangaRepos == [BackupMangaSourceRepo(url: "u", kind: "aidoku")])
    }

    @Test func optionsCarryTheReposIntoTheBackup() async throws {
        let database = try AppDatabase.inMemory()
        let backup = try await database.createBackup(media: MediaBackupOptions(mangaRepos: Self.repos))
        #expect(backup.extras?.mangaRepos == Self.repos)
        let restored = try await AppDatabase.inMemory().restore(Backup.decode(backup.encoded()))
        #expect(restored.mangaRepos == Self.repos)
        let none = try await database.createBackup()
        #expect(none.extras?.mangaRepos ?? [] == [])
    }
}
