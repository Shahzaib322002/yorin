import Foundation
import MangaCore
@testable import SourceRuntime
import Testing

/// `contracts/fixtures/suwayomi` against its answer key, `expected.json` (desktop and Android check the same).
struct SuwayomiTests {
    private static let root: URL = {
        var url = URL(fileURLWithPath: #filePath)
        // SuwayomiTests.swift, SourceRuntimeTests, Tests, MangaKit, Packages, ios, apps.
        for _ in 0 ..< 7 {
            url.deleteLastPathComponent()
        }
        return url.appendingPathComponent("contracts/fixtures/suwayomi")
    }()

    private static func data(_ name: String) throws -> Data {
        try Data(contentsOf: root.appendingPathComponent(name))
    }

    private let e: [String: Any]
    private let base: String

    init() throws {
        e = try JSONSerialization.jsonObject(with: Self.data("expected.json")) as? [String: Any] ?? [:]
        base = e["base"] as? String ?? ""
    }

    private func list(_ key: String) -> [[String: Any]] {
        e[key] as? [[String: Any]] ?? []
    }

    private func answer(_ name: String) throws -> [String: Any] {
        try SuwayomiParse.response(status: 200, body: Self.data(name))
    }

    @Test func answerKeyIsReadable() {
        #expect(!base.isEmpty)
        #expect(list("normalizeUrl").count > 5)
    }

    @Test func addressesIDsAndAuth() {
        for c in list("normalizeUrl") {
            #expect(SuwayomiRules.normalizeURL(c["input"] as? String ?? "") == c["output"] as? String, "\(c)")
        }
        for c in list("serverId") {
            let id = SuwayomiRules.serverID(url: c["url"] as? String ?? "", user: c["user"] as? String ?? "")
            #expect(id == (c["value"] as? NSNumber)?.int64Value)
        }
        for c in list("sourceId") {
            let id = SuwayomiRules.sourceID(
                serverID: (c["serverId"] as? NSNumber)?.int64Value ?? 0,
                remoteSourceID: c["remoteSourceId"] as? String ?? ""
            )
            #expect(id == (c["value"] as? NSNumber)?.int64Value)
        }
        for c in list("authHeader") {
            let header = SuwayomiRules.authHeader(user: c["user"] as? String ?? "", password: c["password"] as? String ?? "")
            #expect(header == c["value"] as? String)
        }
        #expect(SuwayomiImageAuth.isUnder(base + "/api/v1/manga/1/thumbnail", base: base))
        #expect(!SuwayomiImageAuth.isUnder(base + "0/api", base: base))
    }

    @Test func aboutAndSources() throws {
        let about = try SuwayomiParse.about(answer("about.json"))
        let want = e["about"] as? [String: Any] ?? [:]
        #expect(about.name == want["name"] as? String)
        #expect(about.version == want["version"] as? String)
        let sources = try SuwayomiParse.sources(answer("sources.json"))
        let expected = list("sources")
        #expect(sources.count == expected.count)
        for (got, want) in zip(sources, expected) {
            #expect(got.id == want["id"] as? String)
            #expect(got.name == want["name"] as? String)
            #expect(got.lang == want["lang"] as? String)
            #expect(got.displayName == want["displayName"] as? String)
            #expect(got.iconURL == want["iconUrl"] as? String)
            #expect(got.isNSFW == want["isNsfw"] as? Bool)
            #expect(got.supportsLatest == want["supportsLatest"] as? Bool)
        }
    }

    private func check(_ manga: SManga, _ want: [String: Any]) {
        #expect(manga.url == want["url"] as? String)
        #expect(manga.title == want["title"] as? String)
        #expect(manga.thumbnailURL == want["thumbnailUrl"] as? String)
        #expect(manga.status.rawValue == want["status"] as? Int)
        #expect(manga.genre == want["genre"] as? String)
        #expect(manga.initialized == want["initialized"] as? Bool)
        if let author = want["author"] {
            #expect(manga.author == author as? String)
            #expect(manga.artist == want["artist"] as? String)
            #expect(manga.description == want["description"] as? String)
        }
    }

    @Test func browseAndDetails() throws {
        let page = try SuwayomiParse.browse(answer("browse.json"), base: base)
        let want = e["browse"] as? [String: Any] ?? [:]
        #expect(page.hasNextPage == want["hasNextPage"] as? Bool)
        let mangas = want["mangas"] as? [[String: Any]] ?? []
        #expect(page.mangas.count == mangas.count)
        for (got, expected) in zip(page.mangas, mangas) {
            check(got, expected)
        }
        try check(SuwayomiParse.manga(answer("manga.json"), base: base), e["manga"] as? [String: Any] ?? [:])
    }

    @Test func chaptersAndPages() throws {
        let chapters = try SuwayomiParse.chapters(answer("chapters.json"))
        let want = list("chapters")
        #expect(chapters.count == want.count)
        for (got, expected) in zip(chapters, want) {
            #expect(got.url == expected["url"] as? String)
            #expect(got.name == expected["name"] as? String)
            #expect(got.chapterNumber == (expected["chapterNumber"] as? NSNumber)?.floatValue)
            #expect(got.scanlator == expected["scanlator"] as? String)
            #expect(got.dateUpload == (expected["dateUpload"] as? NSNumber)?.int64Value)
        }
        #expect(try SuwayomiParse.pages(answer("pages.json"), base: base) == e["pages"] as? [String])
    }

    @Test func extensions() throws {
        let extensions = try SuwayomiParse.extensions(answer("extensions.json"), base: base)
        let want = list("extensions")
        #expect(extensions.count == want.count)
        for (got, expected) in zip(extensions, want) {
            #expect(got.pkgName == expected["pkgName"] as? String)
            #expect(got.name == expected["name"] as? String)
            #expect(got.isInstalled == expected["isInstalled"] as? Bool)
            #expect(got.hasUpdate == expected["hasUpdate"] as? Bool)
            #expect(got.iconURL == expected["iconUrl"] as? String)
        }
    }

    @Test func errors() throws {
        #expect(throws: SuwayomiError.server(e["errorMessage"] as? String ?? "")) {
            try SuwayomiParse.response(status: 200, body: Self.data("error.json"))
        }
        #expect(throws: SuwayomiError.unauthorized) {
            try SuwayomiParse.response(status: 401, body: Data())
        }
        #expect(throws: SuwayomiError.notSuwayomi(status: 200)) {
            try SuwayomiParse.response(status: 200, body: Data("<html></html>".utf8))
        }
    }

    /// The source sends the auth header and the GraphQL document, and pages come back as absolute URLs.
    @Test func sourceTalksToTheServer() async throws {
        let transport = RecordingTransport(answers: [
            "fetchChapterPages": try Self.data("pages.json"),
            "fetchChapters": try Self.data("chapters.json"),
        ])
        let client = SuwayomiClient(base: base, user: "sample-user", password: "not-a-real-pass", transport: transport)
        let info = SuwayomiSourceInfo(
            id: "7000000000000000001", name: "Sample Comics", lang: "en", displayName: "Sample Comics (EN)",
            iconURL: nil, isNSFW: false, supportsLatest: true
        )
        let source = SuwayomiSource(serverID: 1, serverName: "Home", info: info, client: client)
        let pages = try await source.pages(SChapter(url: "9002", name: "Chapter 2"))
        #expect(pages.compactMap(\.imageURL) == e["pages"] as? [String])
        let update = try await source.mangaUpdate(
            SManga(url: "412", title: "Moon Garden"), chapters: [], fetchDetails: false, fetchChapters: true
        )
        #expect(update.chapters.first?.url == "9003")
        let request = try await source.imageRequest(pages[0])
        #expect(request.value(forHTTPHeaderField: "Authorization")?.hasPrefix("Basic ") == true)
        let sent = transport.requests
        #expect(sent.count == 2)
        #expect(sent.allSatisfy { $0.url?.absoluteString == base + "/api/graphql" && $0.httpMethod == "POST" })
        #expect(sent.allSatisfy { $0.value(forHTTPHeaderField: "Authorization") != nil })
        let body = try #require(sent.first?.httpBody)
        let json = try #require(JSONSerialization.jsonObject(with: body) as? [String: Any])
        #expect((json["variables"] as? [String: Any])?["chapterId"] as? Int == 9002)
    }
}

/// Answers by the mutation or query name found in the request body.
private final class RecordingTransport: SuwayomiTransport, @unchecked Sendable {
    private let lock = NSLock()
    private let answers: [String: Data]
    private var log: [URLRequest] = []

    init(answers: [String: Data]) {
        self.answers = answers
    }

    var requests: [URLRequest] {
        lock.withLock { log }
    }

    func send(_ request: URLRequest) async throws -> (status: Int, body: Data) {
        lock.withLock { log.append(request) }
        let text = String(data: request.httpBody ?? Data(), encoding: .utf8) ?? ""
        guard let match = answers.first(where: { text.contains($0.key) }) else { throw URLError(.cannotFindHost) }
        return (200, match.value)
    }
}
