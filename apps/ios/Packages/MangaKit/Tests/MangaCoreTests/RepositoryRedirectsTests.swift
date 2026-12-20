import Foundation
import MangaCore
import Testing

/// `contracts/fixtures/extension-host/redirects.json`: redirects on repository fetches, as the extension host and
/// Android follow them.
struct RepositoryRedirectsTests {
    @Test func nextMatchesTheFixtures() throws {
        var url = URL(fileURLWithPath: #filePath)
        // RepositoryRedirectsTests.swift, MangaCoreTests, Tests, MangaKit, Packages, ios, apps.
        for _ in 0 ..< 7 {
            url.deleteLastPathComponent()
        }
        let data = try Data(contentsOf: url.appendingPathComponent("contracts/fixtures/extension-host/redirects.json"))
        let root = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        #expect(root["maxRedirects"] as? Int == RepositoryRedirects.maxRedirects)
        let cases = try #require(root["cases"] as? [[String: Any]])
        #expect(cases.count > 10)
        for item in cases {
            let name = item["name"] as? String ?? "?"
            let from = try #require(URL(string: item["from"] as? String ?? ""))
            let expect = try #require(item["expect"] as? [String: Any])
            let want: RepositoryRedirects.Next = if let follow = expect["follow"] as? String {
                try .follow(#require(URL(string: follow)))
            } else if let error = expect["error"] as? String {
                .refuse(error)
            } else {
                .done
            }
            let next = RepositoryRedirects.next(
                from: from,
                status: item["status"] as? Int ?? 0,
                location: item["location"] as? String,
                hop: item["hop"] as? Int ?? 0
            )
            #expect(next == want, "\(name)")
        }
    }
}
