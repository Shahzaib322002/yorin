import Foundation
import MangaCore
import Testing
@testable import SourceRuntime

/// `LocalExtensionSource` against a fake host, and the filter JSON against `contracts/fixtures/extension-host`.
struct LocalExtensionTests {
    /// Answers as the extension host does, and keeps what it was asked.
    final class FakeHost: LocalExtensionHost, @unchecked Sendable {
        var calls: [(String, [String: Any])] = []
        let answers: [String: String]

        init(_ answers: [String: String]) {
            self.answers = answers
        }

        func call(_ method: String, json: Data) async throws -> Data {
            try calls.append((method, JSONSerialization.jsonObject(with: json) as? [String: Any] ?? [:]))
            return try LocalExtensionAnswer
                .result(Data((answers[method] ?? #"{"error":{"code":"x","message":"no"}}"#).utf8))
        }
    }

    private static let info = LocalSourceInfo(
        id: "712815673375441830", name: "Example Manga", lang: "en", supportsLatest: true,
        pkgName: "app.yorin.example.mihon", baseUrl: "http://127.0.0.1:4620/"
    )

    @Test func listsDetailsChaptersAndPages() async throws {
        let host = FakeHost([
            "popular": #"{"result":{"mangas":[{"url":"/manga/1","title":"Popular en 1","status":0,"thumbnailUrl":"http://127.0.0.1:4620/img/cover-1.png","initialized":false}],"hasNextPage":true}}"#,
            "details": #"{"result":{"url":"/manga/1","title":"Example Title 1","author":"A. Writer","status":1,"initialized":true}}"#,
            "chapters": #"{"result":[{"url":"/chapter/1-2","name":"Chapter 2","dateUpload":1769904000000,"chapterNumber":2.0,"scanlator":"Group B"}]}"#,
            "pages": #"{"result":[{"index":0,"url":"","imageUrl":"http://127.0.0.1:4620/img/1-2-0.png"},{"index":1,"url":"http://127.0.0.1:4620/page/1","imageUrl":null}]}"#,
            "image": #"{"result":{"imageUrl":"x","contentType":"image/png","data":"iVBORw=="}}"#,
        ])
        let source = LocalExtensionSource(info: Self.info, host: host)
        #expect(source.id == 712_815_673_375_441_830)
        #expect(source.baseURL == "http://127.0.0.1:4620")

        let page = try await source.popular(page: 1)
        #expect(page.hasNextPage)
        #expect(page.mangas.first?.title == "Popular en 1")
        #expect(host.calls.last?.1["page"] as? Int == 1)

        let update = try await source.mangaUpdate(page.mangas[0], chapters: [], fetchDetails: true, fetchChapters: true)
        #expect(update.manga.title == "Example Title 1")
        #expect(update.manga.status == .ongoing)
        #expect(update.manga.thumbnailURL == nil || update.manga
            .thumbnailURL == "http://127.0.0.1:4620/img/cover-1.png")
        #expect(update.chapters == [SChapter(
            url: "/chapter/1-2",
            name: "Chapter 2",
            dateUpload: 1_769_904_000_000,
            chapterNumber: 2,
            scanlator: "Group B"
        )])

        let pages = try await source.pages(update.chapters[0])
        #expect(pages.map(\.imageURL) == ["http://127.0.0.1:4620/img/1-2-0.png", nil])
        #expect(try await source.fetchImage(pages[1]) == Data(base64Encoded: "iVBORw=="))
        let asked = host.calls.last?.1["page"] as? [String: Any]
        #expect(asked?["url"] as? String == "http://127.0.0.1:4620/page/1")
    }

    @Test func aPageWithoutAnImageAddressIsResolvedByTheHost() async throws {
        let host = FakeHost(["image": #"{"result":{"imageUrl":"x","contentType":"image/png","data":"iVBORw=="}}"#])
        let source = LocalExtensionSource(info: Self.info, host: host)
        let page = Page(index: 1, url: "http://127.0.0.1:4620/page/1", imageURL: nil)
        // The reader asks for the image address first and passes it on: it must stay empty, not become the page
        // address.
        var resolved = page
        resolved.imageURL = try await source.imageURL(page)
        _ = try await source.fetchImage(resolved)
        let asked = host.calls.last?.1["page"] as? [String: Any]
        #expect(asked?["imageUrl"] == nil)
        #expect(asked?["url"] as? String == "http://127.0.0.1:4620/page/1")
    }

    @Test func coversGoThroughTheHostByTheirSourcesSite() async throws {
        let host = FakeHost(["cover": #"{"result":{"imageUrl":"x","contentType":"image/png","data":"iVBORw=="}}"#])
        let routing = LocalCoverRouting()
        routing.set([LocalExtensionSource(info: Self.info, host: host)])
        let cover = try #require(URL(string: "http://127.0.0.1:4620/img/cover-1.png"))
        #expect(await routing.fetch(cover, referer: "http://127.0.0.1:4620/") == Data(base64Encoded: "iVBORw=="))
        #expect(host.calls.last?.0 == "cover")
        #expect(host.calls.last?.1["url"] as? String == cover.absoluteString)
        #expect(await routing.fetch(cover, referer: "https://other.example/") == nil)
        #expect(await routing.fetch(cover, referer: nil) == nil)
    }

    @Test func errorsComeBackWithTheirCode() async {
        let source = LocalExtensionSource(info: Self.info, host: FakeHost([
            "latest": #"{"error":{"code":"http","message":"HTTP 503"}}"#,
        ]))
        await #expect(throws: LocalExtensionError(code: "http", message: "HTTP 503")) {
            try await source.latest(page: 1)
        }
    }

    /// Every fixture filter list decodes and encodes back to the same JSON.
    @Test func filtersRoundTripTheFixture() throws {
        var url = URL(fileURLWithPath: #filePath)
        for _ in 0 ..< 7 {
            url.deleteLastPathComponent()
        }
        let data = try Data(contentsOf: url.appendingPathComponent("contracts/fixtures/extension-host/filters.json"))
        let fixture = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        let cases = try #require(fixture["encode"] as? [[String: Any]])
        #expect(!cases.isEmpty)
        for entry in cases {
            let json = try JSONSerialization.data(withJSONObject: entry["filters"] ?? [])
            let filters = try LocalExtensionFilters.decode(json)
            let back = try JSONSerialization.data(
                withJSONObject: LocalExtensionFilters.encode(filters),
                options: .sortedKeys
            )
            let expected = try JSONSerialization.data(
                withJSONObject: JSONSerialization.jsonObject(with: json), options: .sortedKeys
            )
            #expect(
                String(decoding: back, as: UTF8.self) == String(decoding: expected, as: UTF8.self),
                "\(entry["name"] ?? "")"
            )
        }
    }
}
