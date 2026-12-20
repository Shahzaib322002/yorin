import Foundation
import Testing
@testable import MangaCore

struct ContributorsTests {
    private func repoRoot() -> URL {
        var url = URL(fileURLWithPath: #filePath)
        for _ in 0 ..< 7 {
            url.deleteLastPathComponent()
        }
        return url
    }

    @Test func fixtureCases() throws {
        let data = try Data(contentsOf: repoRoot().appendingPathComponent("contracts/fixtures/contributors/cases.json"))
        let fixture = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        let cases = try #require(fixture["cases"] as? [[String: Any]])
        #expect(!cases.isEmpty)
        for entry in cases {
            let name = entry["name"] as? String ?? ""
            let input = try JSONSerialization.data(
                withJSONObject: entry["input"] ?? NSNull(),
                options: .fragmentsAllowed
            )
            let people = Contributors.parse(input)
            guard let expect = entry["expect"] as? [String: Any] else {
                #expect(people == nil, "\(name)")
                continue
            }
            let parsed = try #require(people, "\(name)")
            let groups = Contributors.group(parsed)
            #expect(groups.code.map(\.id) == expect["code"] as? [String], "\(name) code")
            #expect(groups.ideas.map(\.id) == expect["ideas"] as? [String], "\(name) ideas")
            for (id, platform) in expect["platforms"] as? [String: String] ?? [:] {
                #expect(parsed.first { $0.id == id }?.platform.rawValue == platform, "\(name)")
            }
            for id in (expect["urls"] as? [String: Any] ?? [:]).keys {
                #expect(parsed.first { $0.id == id }?.url == nil, "\(name) url")
            }
            for id in (expect["avatars"] as? [String: Any] ?? [:]).keys {
                #expect(parsed.first { $0.id == id }?.avatar == nil, "\(name) avatar")
            }
            for (feature, id) in entry["credit"] as? [String: Any] ?? [:] {
                #expect(Contributors.credit(for: feature, in: parsed)?.id == id as? String, "\(name) credit")
            }
        }
    }

    @Test func realFileParses() throws {
        let data = try Data(contentsOf: repoRoot().appendingPathComponent("contracts/contributors.json"))
        #expect(try #require(Contributors.parse(data)).isEmpty == false)
    }
}
