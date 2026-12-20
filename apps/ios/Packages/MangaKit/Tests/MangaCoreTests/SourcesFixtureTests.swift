import Foundation
import MangaCore
import Testing

/// `contracts/fixtures/sources` (`detect-cases.json`, `group-cases.json`): the Sources page's link detection and
/// language grouping. Desktop and Android run the same files.
struct SourcesFixtureTests {
    private static func load(_ name: String) throws -> [[String: Any]] {
        var url = URL(fileURLWithPath: #filePath)
        // SourcesFixtureTests.swift, MangaCoreTests, Tests, MangaKit, Packages, ios, apps.
        for _ in 0 ..< 7 {
            url.deleteLastPathComponent()
        }
        let data = try Data(contentsOf: url.appendingPathComponent("contracts/fixtures/sources/\(name)"))
        let root = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        return try #require(root["cases"] as? [[String: Any]])
    }

    @Test func detectLinkMatchesTheFixtures() throws {
        let cases = try Self.load("detect-cases.json")
        #expect(cases.count > 20)
        for item in cases {
            let name = item["name"] as? String ?? "?"
            let kind = SourceLinks.detectLink(item["url"] as? String ?? "", fetched: item["fetched"] as? String)
            #expect(kind.rawValue == item["expect"] as? String, "\(name)")
            if let apk = item["apk"] as? String {
                let body = (item["fetched"] as? String).map { Data($0.utf8) }
                let family = RepositoryLinkCheck.kind(url: item["url"] as? String ?? "", body: body)
                #expect(family == (apk == "aniyomi" ? .aniyomi : .mihonManga), "\(name): apk")
            }
        }
    }

    @Test func groupAvailableMatchesTheFixtures() throws {
        let cases = try Self.load("group-cases.json")
        #expect(cases.count > 8)
        for item in cases {
            let name = item["name"] as? String ?? "?"
            let sources = (item["sources"] as? [[String: Any]] ?? []).map { raw in
                AvailableSource(
                    id: raw["id"] as? String ?? "",
                    name: raw["name"] as? String ?? "",
                    lang: raw["lang"] as? String ?? "",
                    popular: raw["popular"] as? Bool ?? false,
                    runnable: raw["runnable"] as? Bool ?? true,
                    installed: raw["installed"] as? Bool ?? false,
                    updated: raw["updated"] as? Int ?? 0
                )
            }
            let order = (item["order"] as? String).flatMap(SourceOrder.init(rawValue:)) ?? .popular
            let result = SourceGrouping.groupAvailable(
                sources,
                languages: item["languages"] as? [String] ?? [],
                order: order
            )
            let expect = try #require(item["expect"] as? [String: Any], "\(name)")
            #expect(result.leftOut == expect["leftOut"] as? Int, "\(name): left out")
            #expect(result.total == expect["total"] as? Int, "\(name): total")
            let sections = expect["sections"] as? [[String: Any]] ?? []
            #expect(result.sections.count == sections.count, "\(name): section count")
            for (got, want) in zip(result.sections, sections) {
                #expect(got.lang == want["lang"] as? String, "\(name): language")
                #expect(got.open == want["open"] as? Bool, "\(name): open \(got.lang)")
                #expect(got.count == want["count"] as? Int, "\(name): count \(got.lang)")
                #expect(got.ids == want["ids"] as? [String], "\(name): ids \(got.lang)")
                #expect(got.visible == want["visible"] as? Int, "\(name): visible \(got.lang)")
                #expect(got.more == want["more"] as? Int, "\(name): more \(got.lang)")
                #expect(got.ticked == want["ticked"] as? [String], "\(name): ticked \(got.lang)")
            }
        }
    }
}
