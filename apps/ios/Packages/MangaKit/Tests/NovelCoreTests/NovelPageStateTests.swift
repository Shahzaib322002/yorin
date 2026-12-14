import Foundation
import Testing
@testable import NovelCore

// swiftlint:disable nesting
/// Runs every case of `contracts/fixtures/novels/page/page-states.json`.
struct NovelPageStateTests {
    private struct Fixture: Decodable {
        struct Input: Decodable {
            var url: String
            var fileFormat: String?
            var hasBookFiles: Bool
            var chapterCount: Int
            var fileMissing: Bool
        }

        struct Expected: Decodable {
            var entry: String
            var primary: String
            var reader: String
            var chapterList: Bool
            var contents: String
            var updates: Bool
            var bookFilesAction: Bool
            var badge: String?
        }

        struct Case: Decodable {
            var name: String
            var input: Input
            var expected: Expected
        }

        var cases: [Case]
    }

    private func fixture() throws -> Fixture {
        var url = URL(fileURLWithPath: #filePath)
        while url.pathComponents.count > 1,
              !FileManager.default.fileExists(atPath: url.appendingPathComponent("contracts").path) {
            url.deleteLastPathComponent()
        }
        let file = url.appendingPathComponent("contracts/fixtures/novels/page/page-states.json")
        return try JSONDecoder().decode(Fixture.self, from: Data(contentsOf: file))
    }

    @Test func everyFixtureCase() throws {
        let cases = try fixture().cases
        #expect(cases.count >= 10)
        for item in cases {
            let input = NovelPageInput(
                url: item.input.url,
                fileFormat: item.input.fileFormat,
                hasBookFiles: item.input.hasBookFiles,
                chapterCount: item.input.chapterCount,
                fileMissing: item.input.fileMissing
            )
            let state = NovelPageState.of(input)
            let expected = item.expected
            #expect(state.entry.rawValue == expected.entry, "\(item.name): entry")
            #expect(state.primary.rawValue == expected.primary, "\(item.name): primary")
            #expect(state.reader.rawValue == expected.reader, "\(item.name): reader")
            #expect(state.chapterList == expected.chapterList, "\(item.name): chapterList")
            #expect(state.contents.rawValue == expected.contents, "\(item.name): contents")
            #expect(state.updates == expected.updates, "\(item.name): updates")
            #expect(state.bookFilesAction == expected.bookFilesAction, "\(item.name): bookFilesAction")
            #expect(state.badge == expected.badge, "\(item.name): badge")
        }
    }

    @Test func storedFormat() {
        func format(_ path: String?, _ url: String = "x", sha: String? = nil, chapter: String? = nil) -> String? {
            NovelPageState.storedFormat(filePath: path, url: url, fileSHA256: sha, firstChapterURL: chapter)
        }
        #expect(format("books/ab.epub") == "epub")
        #expect(format("books/ab.pdf") == "pdf")
        #expect(format("books/ab.fb2.zip") == "fb2.zip")
        #expect(format("books/ab") == "epub")
        #expect(format(nil) == nil)
        #expect(format(nil, "novel/short-tale") == nil)
        #expect(format(nil, "sha256:ab", chapter: "book.pdf") == "pdf")
        #expect(format(nil, "sha256:ab", chapter: "ch1.xhtml") == "epub")
        #expect(format(nil, "novel/a#file:https://files.example/a.pdf", chapter: "book.pdf") == "pdf")
    }

    @Test func hintNeverDecidesAndFilesNeverMakeABook() {
        let web = NovelPageState.of(.init(
            url: "novel/a",
            fileFormat: nil,
            hasBookFiles: true,
            chapterCount: 5,
            fileMissing: false
        ))
        #expect(!web.isBook)
        // A format on a non-hash url (a plugin path) is still a web novel.
        let odd = NovelPageState.of(.init(
            url: "novel/a",
            fileFormat: "epub",
            hasBookFiles: false,
            chapterCount: 5,
            fileMissing: false
        ))
        #expect(!odd.isBook)
    }
}

// swiftlint:enable nesting
