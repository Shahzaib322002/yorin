import Foundation
import Testing
@testable import NovelCore

struct EpubTests {
    @Test(arguments: ["epub2-ncx", "epub3-nav"])
    func parsesLikeTheFixture(_ name: String) throws {
        let expected = try NovelFixtures.json("epub/\(name).expected.json")
        let data = try NovelFixtures.data("epub/\(name).epub")
        let book = try EpubBook(data: data)

        let package = try #require(expected["package"] as? [String: String])
        #expect(book.packagePath == package["path"])
        #expect(book.packageVersion == package["version"])
        #expect(book.tocSource.rawValue == package["tocSource"])

        let metadata = try #require(expected["metadata"] as? [String: String])
        #expect(book.metadata.title == metadata["title"])
        #expect(book.metadata.author == metadata["author"])
        #expect(book.metadata.language == metadata["language"])
        #expect(book.metadata.identifier == metadata["identifier"])

        #expect(book.coverHref == expected["cover"] as? String)
        #expect(try #require(book.coverData()).starts(with: [0x89, 0x50, 0x4E, 0x47]))

        let spine = try #require(expected["spine"] as? [[String: Any]])
        #expect(book.spine.map(\.idref) == spine.map { $0["idref"] as? String ?? "" })
        #expect(book.spine.map(\.href) == spine.map { $0["href"] as? String ?? "" })
        #expect(book.spine.map(\.linear) == spine.map { $0["linear"] as? Bool ?? true })

        let toc = try #require(expected["toc"] as? [[String: Any]])
        #expect(Self.describe(book.toc) == Self.describe(toc))

        let chapters = try #require(expected["chapters"] as? [[String: Any]])
        #expect(book.chapters.count == chapters.count)
        for (chapter, want) in zip(book.chapters, chapters) {
            #expect(chapter.number == want["number"] as? Int)
            #expect(chapter.name == want["name"] as? String)
            #expect(chapter.href == want["href"] as? String)
            #expect(chapter.volume == want["volume"] as? String)
        }
        #expect(book.fileURL == NovelIDs.localBookURL(fileData: data))
    }

    @Test func resourcesAreFoundByHref() throws {
        let book = try EpubBook(data: NovelFixtures.data("epub/epub3-nav.epub"))
        let chapter = try #require(book.resource(at: "EPUB/text/v1c2.xhtml#tide"))
        #expect(String(bytes: chapter, encoding: .utf8)?.contains("<html") == true)
        #expect(book.resource(at: "EPUB/images/map.png") != nil)
        #expect(book.resource(at: "EPUB/missing.xhtml") == nil)
    }

    @Test func rejectsNonEpubs() {
        #expect(throws: EpubBook.Failure.self) { try EpubBook(data: Data("not a zip".utf8)) }
    }

    @Test func pathFolding() {
        #expect(EpubBook.resolve("../images/map%20one.png", against: "EPUB/text/v1c1.xhtml", keepFragment: false)
            == "EPUB/images/map one.png")
        #expect(EpubBook.resolve("a.xhtml#x", against: "content.opf", keepFragment: true) == "a.xhtml#x")
    }

    private static func describe(_ entries: [EpubBook.TOCEntry]) -> [String] {
        entries.flatMap { ["\($0.level)|\($0.title)|\($0.href)"] + describe($0.children) }
    }

    private static func describe(_ entries: [[String: Any]]) -> [String] {
        entries.flatMap { entry in
            let level = entry["level"] as? Int ?? 0
            let line = "\(level)|\(entry["title"] as? String ?? "")|\(entry["href"] as? String ?? "")"
            return [line] + describe(entry["children"] as? [[String: Any]] ?? [])
        }
    }
}

struct EpubStylesTests {
    @Test func findsLinkedAndInlineStylesInOrder() {
        let html = """
        <html><head>
        <link rel="stylesheet" type="text/css" href="../styles/main.css"/>
        <link href='alt.css' rel='alternate stylesheet'>
        <link rel="icon" href="x.png">
        <STYLE type="text/css">p { text-indent: 1em; }</STYLE>
        </head><body></body></html>
        """
        #expect(EpubBook.styleSources(in: html) == [
            .file("../styles/main.css"),
            .file("alt.css"),
            .inline("p { text-indent: 1em; }"),
        ])
        #expect(EpubBook.styleSources(in: "<p>no head</p>").isEmpty)
    }
}
