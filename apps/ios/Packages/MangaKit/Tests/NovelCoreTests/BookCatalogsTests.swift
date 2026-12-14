import Foundation
import Testing
@testable import NovelCore

enum BookFixtures {
    static func json(_ path: String) throws -> Any {
        let url = try #require(Bundle.module.url(forResource: "Fixtures/\(path)", withExtension: nil))
        return try JSONSerialization.jsonObject(with: Data(contentsOf: url))
    }

    static func text(_ path: String) throws -> String {
        let url = try #require(Bundle.module.url(forResource: "Fixtures/\(path)", withExtension: nil))
        return try String(contentsOf: url, encoding: .utf8)
    }
}

/// The samples are desktop's hand-written ones (`crates/yorin-novel/src/books.rs`); the books are invented.
struct BookCatalogsTests {
    private var openLibrary: [CatalogBook] {
        get throws { try BookCatalogs.parseOpenLibrary(BookFixtures.json("books/open_library.json")) }
    }

    private var google: [CatalogBook] {
        get throws { try BookCatalogs.parseGoogleBooks(BookFixtures.json("books/google_books.json")) }
    }

    @Test func openLibrarySearchAndTrendingParse() throws {
        let books = try openLibrary
        #expect(books.count == 2)
        let book = books[0]
        #expect(book.title == "The Lantern Year: A Novel")
        #expect(book.authors == ["Ada Example"])
        #expect(book.year == 2011)
        #expect(book.openLibrary == "OL100W")
        #expect(book.isbn == "9780123456786")
        #expect(book.coverURL == "https://covers.openlibrary.org/b/id/555-M.jpg")
        #expect(books[1].coverURL == nil)
        #expect(try BookCatalogs.parseOpenLibrary(BookFixtures.json("books/open_library_trending.json")).count == 2)
    }

    @Test func googleBooksParseAndUseHTTPS() throws {
        let books = try google
        #expect(books.count == 2)
        #expect(books[0].year == 2011)
        #expect(books[0].isbn == "9780123456786")
        #expect(books[0].coverURL == "https://books.example/c?id=gb1&zoom=1")
        #expect(books[0].google == "gb1")
        #expect(books[1].authors.isEmpty)
        // A quota error (no items) is an empty list.
        #expect(try BookCatalogs.parseGoogleBooks(BookFixtures.json("books/google_books_quota.json")).isEmpty)
    }

    @Test func urlsAreEncodedAndTheUserAgentIsGeneric() {
        #expect(BookCatalogs.openLibrarySearchURL("the hobbit & more", limit: 20)
            .contains("q=the%20hobbit%20%26%20more&limit=20"))
        #expect(BookCatalogs.googleBooksURL("a b", limit: 10)
            .hasPrefix("https://www.googleapis.com/books/v1/volumes?q=a%20b&maxResults=10"))
        #expect(BookCatalogs
            .openLibraryTrendingURL(limit: 12) == "https://openlibrary.org/trending/daily.json?limit=12")
        #expect(BookCatalogs.userAgent == "Yorin (https://yorin.app)")
    }

    @Test func aniListLightNovelsParse() throws {
        let root = try #require(BookFixtures.json("books/anilist_light_novels.json") as? [String: Any])
        let books = AniListLightNovels.parse(data: root["data"])
        #expect(books.count == 1)
        #expect(books[0].anilist == "321")
        #expect(books[0].title == "Moon Letters")
        #expect(books[0].year == 2018)
        #expect(books[0].description == "Letters to the moon.")
        #expect(books[0].lightNovel)
        #expect(AniListLightNovels.search.contains("format: NOVEL"))
        #expect(AniListLightNovels.trending.contains("sort: $sort"))
    }

    @Test func cataloguesMergeIntoOneBook() throws {
        let anilist = [CatalogBook(title: "Moon Letters", anilist: "321", lightNovel: true)]
        let merged = try BookCatalogs.merge([openLibrary, google, anilist], limit: 10)
        #expect(merged.count == 3)
        let lantern = merged[0]
        #expect(lantern.openLibrary == "OL100W")
        #expect(lantern.google == "gb1")
        #expect(lantern.description == "A year told in lanterns.")
        // Interleaved: each catalogue's best first, then the second ones.
        #expect(merged[1].title == "Moon Letters")
        #expect(merged[1].anilist == "321")
        #expect(merged[1].lightNovel)
        #expect(try BookCatalogs.merge([openLibrary], limit: 1).count == 1)
    }

    @Test func externalIDsAreTheStoredProviders() {
        let book = CatalogBook(
            title: "T", isbn: "9780123456786", openLibrary: "OL1W", google: "g", anilist: "9"
        )
        #expect(book.externalIDs == ["openlibrary": "OL1W", "isbn": "9780123456786", "anilist": "9"])
    }

    @Test func copyQueries() {
        let book = CatalogBook(title: "The Lantern Year: A Novel", authors: ["Ada Example"])
        #expect(BookCatalogs.copyQuery(book, withAuthor: false) == "The Lantern Year")
        #expect(BookCatalogs.copyQuery(book, withAuthor: true) == "The Lantern Year Example")
    }

    @Test func copiesMatchOnTitleAndAuthor() {
        let book = CatalogBook(title: "The Lantern Year", authors: ["Ada Example"])
        #expect(BookCatalogs.isCopy(book, title: "The Lantern Year", authors: []))
        #expect(BookCatalogs.isCopy(book, title: "Lantern Year", authors: []))
        #expect(BookCatalogs.isCopy(book, title: "The Lantern Year: A Novel", authors: ["Example, Ada"]))
        // Gutenberg lists "Last, First".
        #expect(BookCatalogs.isCopy(book, title: "Lantern Year", authors: ["Example, Ada"]))
        // Another author's book of the same name is not it.
        #expect(!BookCatalogs.isCopy(book, title: "The Lantern Year", authors: ["Other, Person"]))
        #expect(!BookCatalogs.isCopy(book, title: "Lantern Songs", authors: []))
        // A one-word title must match whole.
        let moon = CatalogBook(title: "Moon")
        #expect(BookCatalogs.isCopy(moon, title: "Moon", authors: []))
        #expect(!BookCatalogs.isCopy(moon, title: "Moon over Lanterns", authors: []))
        // A fuller title that holds the wanted one.
        #expect(BookCatalogs.isCopy(book, title: "Tales of the Lantern Year Festival", authors: []))
    }
}
