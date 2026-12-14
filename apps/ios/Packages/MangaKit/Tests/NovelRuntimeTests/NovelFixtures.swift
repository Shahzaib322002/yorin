import Foundation

/// `contracts/fixtures/novels` at the monorepo root, the files Android and desktop read too.
enum NovelFixtures {
    static let root: URL = {
        var url = URL(fileURLWithPath: #filePath)
        // NovelFixtures.swift, NovelRuntimeTests, Tests, MangaKit, Packages, ios, apps.
        for _ in 0 ..< 7 {
            url.deleteLastPathComponent()
        }
        return url.appendingPathComponent("contracts/fixtures/novels")
    }()

    static func data(_ path: String) throws -> Data {
        try Data(contentsOf: root.appendingPathComponent(path))
    }

    static func json(_ path: String) throws -> [String: Any] {
        try JSONSerialization.jsonObject(with: data(path)) as? [String: Any] ?? [:]
    }
}
