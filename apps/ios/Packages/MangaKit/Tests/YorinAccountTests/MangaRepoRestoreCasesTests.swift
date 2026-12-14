import Foundation
import MangaData
import Testing
import YorinAccount

/// `contracts/fixtures/backup/manga_repos_cases.json`: restoring `ShioriExtras.mangaRepos` merges by the setup
/// URL normalisation, as the app does (`MangaRepoBackup` in the app target).
struct MangaRepoRestoreCasesTests {
    private static func entries(_ value: Any?) -> [[String: String]] {
        (value as? [[String: Any]] ?? []).map { $0.compactMapValues { $0 as? String } }
    }

    @Test func casesMatch() throws {
        let url = SyncFixtures.root.deletingLastPathComponent().appendingPathComponent("backup/manga_repos_cases.json")
        let root = try #require(JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
        let cases = try #require(root["cases"] as? [[String: Any]])
        #expect(cases.count >= 5)
        for entry in cases {
            let name = entry["name"] as? String ?? ""
            let local = Self.entries(entry["local"]).map { (url: $0["url"] ?? "", kind: $0["kind"] ?? "") }
            let backup = Self.entries(entry["backup"]).map {
                BackupMangaSourceRepo(url: $0["url"] ?? "", name: $0["name"] ?? "", kind: $0["kind"] ?? "")
            }
            let added = BackupMangaSourceRepo.toRestore(
                backup,
                local: local,
                runs: Set(entry["runs"] as? [String] ?? []),
                key: { SetupURL.normalize($0) ?? $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            )
            let want = Self.entries(entry["added"])
            #expect(added.map { [$0.url, $0.kind] } == want.map { [$0["url"] ?? "", $0["kind"] ?? ""] }, "\(name)")
            let result = local.map { [$0.url, $0.kind] } + added.map { [$0.url, $0.kind] }
            let wantResult = Self.entries(entry["result"]).map { [$0["url"] ?? "", $0["kind"] ?? ""] }
            #expect(result == wantResult, "\(name)")
        }
    }
}
