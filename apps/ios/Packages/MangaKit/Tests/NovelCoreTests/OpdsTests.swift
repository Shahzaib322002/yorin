import Foundation
import NovelCore
import Testing

/// The OPDS fixtures every platform reads (`contracts/fixtures/novels/opds/`, README "which test reads what").
struct OpdsTests {
    private func fixture(_ name: String) throws -> Data {
        try NovelFixtures.data("opds/\(name)")
    }

    private func expected(_ name: String) throws -> (from: String, json: [String: Any]) {
        let json = try #require(JSONSerialization.jsonObject(with: fixture(name)) as? [String: Any])
        return try (#require(json["fetchedFrom"] as? String), json)
    }

    private func check(_ feedFile: String, _ expectedFile: String) throws {
        let (from, want) = try expected(expectedFile)
        let feed = try Opds.parseFeed(fixture(feedFile), base: from)
        let wanted = try #require(want["feed"] as? [String: Any])
        #expect(NSDictionary(dictionary: feed.jsonObject).isEqual(to: wanted), "\(feedFile)")
    }

    @Test func atomNavigationFeed() throws {
        try check("opds1-root.xml", "opds1-root.expected.json")
    }

    @Test func atomAcquisitionFeedWithPaging() throws {
        try check("opds1-new.xml", "opds1-new.expected.json")
    }

    @Test func atomSearchResults() throws {
        try check("opds1-search-results.xml", "opds1-search-results.expected.json")
    }

    @Test func jsonCatalogWithGroups() throws {
        try check("opds2-catalog.json", "opds2-catalog.expected.json")
    }

    @Test func jsonPublicationsWithPaging() throws {
        try check("opds2-publications.json", "opds2-publications.expected.json")
    }

    @Test func openSearchDescriptionAndExpansion() throws {
        let (from, want) = try expected("opds1-search.expected.json")
        let template = try Opds.parseOpenSearch(fixture("opds1-search.xml"), base: from)
        #expect(template == want["template"] as? String)
        let cases = try #require(want["expansions"] as? [[String: Any]])
        #expect(!cases.isEmpty)
        for item in cases {
            let url = Opds.expandTemplate(
                item["template"] as? String ?? "",
                terms: item["terms"] as? String ?? "",
                page: item["page"] as? Int ?? 1
            )
            #expect(url == item["url"] as? String, "\(item)")
        }
    }

    @Test func urlsResolveLikeTheFixtureSays() throws {
        let json = try #require(JSONSerialization.jsonObject(with: fixture("resolve.json")) as? [String: Any])
        let cases = try #require(json["cases"] as? [[String: Any]])
        for item in cases {
            let resolved = Opds.resolve(base: item["base"] as? String ?? "", href: item["href"] as? String ?? "")
            #expect(resolved == item["resolved"] as? String, "\(item)")
        }
    }

    @Test func basicAuthHeaders() throws {
        let json = try #require(JSONSerialization.jsonObject(with: fixture("basic-auth.json")) as? [String: Any])
        let cases = try #require(json["cases"] as? [[String: Any]])
        for item in cases {
            let header = Opds.basicAuthHeader(
                user: item["user"] as? String ?? "",
                password: item["password"] as? String ?? ""
            )
            #expect(header == item["header"] as? String, "\(item)")
        }
    }

    @Test func whatIsNotACatalog() {
        #expect(throws: Opds.Failure.notAFeed) {
            try Opds.parseFeed(Data("<html><body>Sign in</body></html>".utf8), base: "https://a.example/")
        }
        #expect(throws: Opds.Failure.notAFeed) {
            try Opds.parseFeed(Data("plain text".utf8), base: "https://a.example/")
        }
        #expect(throws: (any Error).self) { try Opds.parseFeed(Data("{ not json".utf8), base: "https://a.example/") }
        #expect(throws: (any Error).self) { try Opds.parseFeed(Data("{}".utf8), base: "nonsense") }
    }

    @Test func aByteOrderMarkIsFine() throws {
        var body = Data([0xEF, 0xBB, 0xBF])
        try body.append(fixture("opds1-root.xml"))
        #expect(try Opds.parseFeed(body, base: "https://books.example/opds/").title == "Example Library")
    }

    @Test func theDownloadChoice() throws {
        func item(_ href: String, _ type: String) -> Opds.Acquisition {
            Opds.Acquisition(href: href, type: type)
        }
        let list = [
            item("https://x.example/1.pdf", "application/pdf"),
            item("https://x.example/1.epub.noimages", "application/epub+zip"),
            item("https://x.example/1.kepub", "application/kepub+zip"),
            item("https://x.example/1.epub3.images", "application/epub+zip"),
            item("https://x.example/1.epub.images", "application/epub+zip"),
        ]
        let top = try #require(Opds.pickAcquisition(list))
        #expect(top.acquisition.href == "https://x.example/1.epub3.images")
        #expect(top.format == .epub)
        let plain = try #require(Opds.pickAcquisition(Array(list[..<3])))
        #expect(plain.acquisition.href == "https://x.example/1.epub.noimages")
        let pdf = try #require(Opds.pickAcquisition([list[0], list[2]]))
        #expect(pdf.acquisition.href == "https://x.example/1.pdf")
        #expect(pdf.format == .pdf)
        #expect(Opds.pickAcquisition([list[2]]) == nil)
        let typed = item("https://x.example/b", "Application/EPUB+zip; charset=binary")
        #expect(Opds.pickAcquisition([typed])?.format == .epub)
    }

    @Test func credentialsGoOnlyToTheServersOrigin() {
        #expect(Opds.sameOrigin("https://books.example/opds", "https://books.example/files/1.epub"))
        #expect(Opds.sameOrigin("https://Books.example:443/a", "https://books.example/b"))
        #expect(!Opds.sameOrigin("https://books.example/opds", "https://cdn.books.example/1.jpg"))
        #expect(!Opds.sameOrigin("https://books.example/opds", "http://books.example/opds"))
        #expect(!Opds.sameOrigin("https://books.example:8443/opds", "https://books.example/opds"))
    }
}

struct GutenbergTests {
    private let list = """
    <?xml version="1.0" encoding="utf-8"?>
    <feed xmlns="http://www.w3.org/2005/Atom" xmlns:opensearch="http://a9.com/-/spec/opensearch/1.1/">
    <id>http://www.gutenberg.org/ebooks/search.opds/</id>
    <title>All Books</title>
    <link rel="search" type="application/opensearchdescription+xml" href="https://www.gutenberg.org/catalog/osd-books.xml"/>
    <link rel="next" type="application/atom+xml;profile=opds-catalog" href="/ebooks/search.opds/?start_index=26"/>
    <entry>
    <id>https://www.gutenberg.org/ebooks/subjects/search.opds/?query=lamp</id>
    <title>Subjects</title>
    <content type="text">One subject heading matches your search.</content>
    <link type="application/atom+xml;profile=opds-catalog" rel="subsection" href="/ebooks/subjects/search.opds/?query=lamp"/>
    </entry>
    <entry>
    <id>https://www.gutenberg.org/ebooks/1001.opds</id>
    <title>The Lamp at Dusk</title>
    <content type="text">Tanaka, Mira</content>
    <link type="application/atom+xml;profile=opds-catalog" rel="subsection" href="/ebooks/1001.opds"/>
    <link type="image/png" rel="http://opds-spec.org/image/thumbnail" href="data:image/png;base64,AAAA"/>
    </entry>
    </feed>
    """

    @Test func numbersComeFromURLsAndIDs() {
        #expect(Gutenberg.ebookNumber("https://www.gutenberg.org/ebooks/345.opds") == 345)
        #expect(Gutenberg.ebookNumber("/ebooks/1342.opds") == 1342)
        #expect(Gutenberg.ebookNumber("https://www.gutenberg.org/ebooks/345") == 345)
        #expect(Gutenberg.ebookNumber("https://www.gutenberg.org/ebooks/345.epub3.images") == 345)
        #expect(Gutenberg.ebookNumber("urn:gutenberg:345:2") == 345)
        #expect(Gutenberg.ebookNumber("https://www.gutenberg.org/ebooks/subject/1222.opds") == nil)
        #expect(Gutenberg.ebookNumber("https://www.gutenberg.org/ebooks/author/190.opds") == nil)
        #expect(Gutenberg.ebookNumber("https://www.gutenberg.org/ebooks/search.opds/?query=x") == nil)
        #expect(Gutenberg.ebookNumber("https://www.gutenberg.org/ebooks/12abc") == nil)
    }

    @Test func urls() {
        #expect(Gutenberg
            .searchURL(" war & peace ") == "https://www.gutenberg.org/ebooks/search.opds/?query=war%20%26%20peace")
        #expect(Gutenberg.detailURL(number: 11) == "https://www.gutenberg.org/ebooks/11.opds")
        #expect(Gutenberg.isSiteURL("https://www.gutenberg.org/ebooks/search.opds/?start_index=26"))
        #expect(!Gutenberg.isSiteURL("http://www.gutenberg.org/ebooks/1.opds"))
        #expect(!Gutenberg.isSiteURL("https://www.gutenberg.org.evil.example/ebooks/1.opds"))
    }

    @Test func names() {
        #expect(Gutenberg.displayName("Stoker, Bram") == "Bram Stoker")
        #expect(Gutenberg.displayName("Anonymous") == "Anonymous")
        #expect(Gutenberg.displayName("Doe, Jane, Jr.") == "Doe, Jane, Jr.")
    }

    @Test func listPagesGiveTheirBooks() throws {
        let feed = try Opds.parseFeed(Data(list.utf8), base: "https://www.gutenberg.org/ebooks/search.opds/")
        #expect(Gutenberg.entries(feed) == [Gutenberg.Entry(
            number: 1001,
            title: "The Lamp at Dusk",
            author: "Mira Tanaka"
        )])
        #expect(feed.next == "https://www.gutenberg.org/ebooks/search.opds/?start_index=26")
    }

    @Test func aBookPageHasItsDownloads() throws {
        let page = """
        <feed xmlns="http://www.w3.org/2005/Atom" xmlns:dcterms="http://purl.org/dc/terms/">
        <title>The Lamp at Dusk by Mira Tanaka</title>
        <entry><title>The Lamp at Dusk</title>
        <content type="xhtml"><div xmlns="http://www.w3.org/1999/xhtml"><p>Title: The Lamp at Dusk</p>
        <p>Summary: "The Lamp at Dusk" is a short tale. (This is an automatically generated summary.)</p>
        <p>Reading Level: Easy to read.</p><p>Author: Tanaka, Mira</p></div></content>
        <id>urn:gutenberg:1001:2</id>
        <author><name>Tanaka, Mira</name></author>
        <dcterms:language>en</dcterms:language>
        <link type="application/epub+zip" rel="http://opds-spec.org/acquisition" href="https://www.gutenberg.org/ebooks/1001.epub.noimages"/>
        <link type="application/epub+zip" rel="http://opds-spec.org/acquisition" href="https://www.gutenberg.org/ebooks/1001.epub3.images"/>
        <link type="application/x-mobipocket-ebook" rel="http://opds-spec.org/acquisition" href="https://www.gutenberg.org/ebooks/1001.kindle.images"/>
        </entry></feed>
        """
        let feed = try Opds.parseFeed(Data(page.utf8), base: Gutenberg.detailURL(number: 1001))
        let book = try #require(feed.publications.first)
        #expect(Gutenberg.ebookNumber(book.id ?? "") == 1001)
        #expect(book.authors == ["Tanaka, Mira"])
        #expect(book.language == "en")
        #expect(Opds.pickAcquisition(book.acquisitions)?.acquisition
            .href == "https://www.gutenberg.org/ebooks/1001.epub3.images")
        #expect(Gutenberg
            .summary(of: book.summary ?? "") ==
            "\"The Lamp at Dusk\" is a short tale. (This is an automatically generated summary.)")
        #expect(Gutenberg.summary(of: "no blurb here") == nil)
    }

    @Test func requestsAreOneAtATimeAndSpaced() async throws {
        let pacer = GentleRequestPacer(gap: .milliseconds(120))
        let log = Log()
        let started = ContinuousClock.now
        try await withThrowingTaskGroup(of: Void.self) { group in
            for _ in 0 ..< 3 {
                group.addTask {
                    try await pacer.run {
                        let begin = ContinuousClock.now
                        try await Task.sleep(for: .milliseconds(20))
                        await log.add(begin, .now)
                    }
                }
            }
            try await group.waitForAll()
        }
        let runs = await log.runs.sorted { $0.0 < $1.0 }
        #expect(runs.count == 3)
        for index in 1 ..< runs.count {
            #expect(runs[index].0 >= runs[index - 1].1.advanced(by: .milliseconds(110)), "too close")
        }
        #expect(ContinuousClock.now - started >= .milliseconds(270))
    }

    private actor Log {
        var runs: [(ContinuousClock.Instant, ContinuousClock.Instant)] = []

        func add(_ begin: ContinuousClock.Instant, _ end: ContinuousClock.Instant) {
            runs.append((begin, end))
        }
    }
}
