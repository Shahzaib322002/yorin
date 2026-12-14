import Foundation
import MangaCore
import Testing
@testable import MangaData

/// A made-up `.pas4`: example titles and source names only.
struct PaperbackBackupTests {
    /// A ZIP of stored (uncompressed) entries; the reader does not check CRCs.
    static func zip(_ files: [(String, Data)]) -> Data {
        func le(_ value: Int, _ bytes: Int) -> [UInt8] {
            (0 ..< bytes).map { UInt8((value >> (8 * $0)) & 0xFF) }
        }
        var out = Data()
        var directory = Data()
        for (name, body) in files {
            let nameBytes = Array(name.utf8)
            let offset = out.count
            out += Data([0x50, 0x4B, 0x03, 0x04] + le(20, 2) + le(0, 2) + le(0, 2) + le(0, 4)
                + le(0, 4) + le(body.count, 4) + le(body.count, 4) + le(nameBytes.count, 2) + le(0, 2))
            out += Data(nameBytes) + body
            directory += Data([0x50, 0x4B, 0x01, 0x02] + le(20, 2) + le(20, 2) + le(0, 2) + le(0, 2) + le(0, 4)
                + le(0, 4) + le(body.count, 4) + le(body.count, 4) + le(nameBytes.count, 2) + le(0, 2)
                + le(0, 2) + le(0, 2) + le(0, 2) + le(0, 4) + le(offset, 4))
            directory += Data(nameBytes)
        }
        let start = out.count
        out += directory
        out += Data([0x50, 0x4B, 0x05, 0x06] + le(0, 2) + le(0, 2) + le(files.count, 2) + le(files.count, 2)
            + le(directory.count, 4) + le(start, 4) + le(0, 2))
        return out
    }

    static func json(_ object: Any) -> Data {
        // swiftlint:disable:next force_try
        try! JSONSerialization.data(withJSONObject: object)
    }

    static var genreGroup: [String: Any] {
        [
            "id": "genres",
            "label": "genres",
            "tags": [["id": "a", "label": "Action"], ["id": "b", "label": "Drama"]],
        ]
    }

    static func sample(tabs: Bool = true) -> Data {
        let files: [(String, Data)] = [
            ("__LIBRARY_MANGA_V4", json([
                "L1": [
                    "id": "L1",
                    "primarySource": ["type": "__SOURCE_MANGA_V4", "id": "S1"],
                    "libraryTabs": ["T2"],
                    "dateBookmarked": 800_000_000.5,
                    "secondarySources": [],
                ],
                "L2": ["id": "L2", "primarySource": ["id": "S2"], "libraryTabs": []],
                "L3": ["id": "L3", "primarySource": ["id": "S3"], "libraryTabs": ["T1", "T2"]],
                "L4": ["id": "L4", "primarySource": ["id": "missing"]],
            ])),
            ("__SOURCE_MANGA_V4", json([
                "S1": ["id": "S1", "sourceId": "Example Reader", "mangaId": "series-one", "mangaInfo": ["id": "I1"]],
                "S2": ["id": "S2", "sourceId": "example reader", "mangaId": "series-two", "mangaInfo": ["id": "I2"]],
                "S3": ["id": "S3", "sourceId": "Moon Gate", "mangaId": 77, "mangaInfo": ["id": "I3"]],
            ])),
            ("__MANGA_INFO_V4", json([
                "I1": [
                    "id": "I1",
                    "titles": ["", "Series One"],
                    "image": "https://example.org/1.jpg",
                    "desc": "About one",
                    "author": "A. Writer",
                    "artist": "A. Drawer",
                    "status": "Ongoing",
                    "tags": [Self.genreGroup],
                    "hentai": false,
                ],
                "I2": ["id": "I2", "titles": ["Series Two"], "status": "Completed", "tags": []],
                "I3": ["id": "I3", "titles": ["Series Three"], "status": 1],
            ])),
        ] + chapterParts(tabs: tabs)
        return zip(files)
    }

    // swiftlint:disable:next function_body_length
    static func chapterParts(tabs: Bool) -> [(String, Data)] {
        var files: [(String, Data)] = [
            ("__CHAPTER_V4", json([
                "C1": [
                    "id": "C1",
                    "chapterId": "ch-1",
                    "sourceManga": ["id": "S1"],
                    "chapNum": 1,
                    "name": "The start",
                    "time": 800_000_000,
                    "sortingIndex": 1,
                    "group": "Team A",
                ],
                "C2": [
                    "id": "C2",
                    "chapterId": "ch-2",
                    "sourceManga": ["id": "S1"],
                    "chapNum": "2.5",
                    "name": "",
                    "time": 800_000_100.0,
                    "sortingIndex": 2,
                    "volume": 3,
                ],
                "C3": [
                    "id": "C3",
                    "chapterId": "ch-3",
                    "sourceManga": ["id": "S1"],
                    "chapNum": 3,
                    "sortingIndex": 3,
                ],
                "C4": [
                    "id": "C4",
                    "chapterId": "t-1",
                    "sourceManga": ["id": "S2"],
                    "chapNum": 1,
                    "sortingIndex": 1,
                ],
                "C5": ["id": "C5", "sourceManga": ["id": "S2"]],
            ])),
            ("__CHAPTER_PROGRESS_MARKER_V4-1", json([
                "P1": [
                    "chapter": ["id": "C1"],
                    "completed": true,
                    "lastPage": 0,
                    "totalPages": 0,
                    "time": 805_000_000.25,
                    "hidden": false,
                ],
            ])),
            ("__CHAPTER_PROGRESS_MARKER_V4-2", json([
                "P2": [
                    "chapter": ["id": "C2"],
                    "completed": false,
                    "lastPage": 4,
                    "totalPages": 10,
                    "time": 805_000_100,
                ],
                "P3": ["chapter": ["id": "C4"], "completed": false, "lastPage": 0, "totalPages": 8],
            ])),
            ("__UNKNOWN_V4", Data("not json".utf8)),
        ]
        if tabs {
            files.append(("__LIBRARY_TAB_V4", json([
                "T1": ["id": "T1", "name": "Reading", "sortOrder": 5],
                "T2": ["id": "T2", "name": "Favourites", "sortOrder": 1],
            ])))
        }
        return files
    }

    @Test func recognisesAPas4ByItsContents() {
        #expect(PaperbackBackup.isPaperback(Self.sample()))
        #expect(!PaperbackBackup.isPaperback(Self.zip([("notes.txt", Data("hi".utf8))])))
        #expect(!PaperbackBackup.isPaperback(Data([
            0x1F,
            0x8B,
            0x08,
            0x00,
            0,
            0,
            0,
            0,
            0,
            0,
            0,
            0,
            0,
            0,
            0,
            0,
            0,
            0,
            0,
            0,
            0,
            0,
            0,
            0,
        ])))
        #expect(!PaperbackBackup.isPaperback(Data()))
    }

    @Test func mapsTitlesChaptersCategoriesAndProgress() throws {
        let result = try PaperbackBackup.read(Self.sample(), installed: [(id: 42, name: "Moon  Gate")])
        #expect(result.titles == 3)
        #expect(result.categories == 2)
        #expect(result.chapters == 4)
        #expect(result.read == 1)
        #expect(result.backup.categories.map(\.name) == ["Favourites", "Reading"])

        let placeholder = PaperbackBackup.placeholderID("Example Reader")
        let moon = PaperbackBackup.placeholderID("Moon Gate")
        #expect(result.sources.map(\.id) == [placeholder, moon])
        #expect(result.sources.map(\.installedID) == [nil, 42])
        #expect(result.sources.map(\.titles) == [2, 1])
        #expect(result.sources.map(\.isMatched) == [false, true])
        #expect(result.sources[1].name == "Moon Gate")
        #expect(result.backup.sources.map(\.name) == ["Example Reader", "Moon Gate"])

        let one = try #require(result.backup.manga.first { $0.url == "series-one" })
        #expect(one.source == placeholder)
        #expect(one.title == "Series One")
        #expect(one.status == 1)
        #expect(one.genre == ["Action", "Drama"])
        #expect(one.author == "A. Writer")
        #expect(one.thumbnailURL == "https://example.org/1.jpg")
        #expect(one.categories == [0])
        #expect(one.dateAdded == Int64((800_000_000.5 + 978_307_200) * 1000))
        #expect(one.chapters.map(\.url) == ["ch-1", "ch-2", "ch-3"])
        #expect(one.chapters.map(\.sourceOrder) == [2, 1, 0])
        #expect(one.chapters.map(\.name) == ["The start", "Vol. 3 Chapter 2.5", "Chapter 3"])
        #expect(one.chapters[0].read)
        #expect(one.chapters[0].scanlator == "Team A")
        #expect(one.chapters[1].lastPageRead == 4)
        #expect(one.chapters[1].pagesLeft == 6)
        #expect(!one.chapters[1].read)
        #expect(one.history.map(\.url) == ["ch-1", "ch-2"])

        let three = try #require(result.backup.manga.first { $0.title == "Series Three" })
        #expect(three.url == "77")
        #expect(three.source == moon)
        #expect(three.status == 1)
        #expect(three.categories.sorted() == [0, 1])
        #expect(result.backup.manga.first { $0.url == "series-two" }?.status == 2)
    }

    @Test func skipsMissingPartsAndRejectsOtherZips() throws {
        let library = Self.zip([("__LIBRARY_MANGA_V4", Self.json(["L": ["id": "L"]]))])
        let empty = try PaperbackBackup.read(library)
        #expect(empty.titles == 0)
        #expect(empty.sources.isEmpty)
        #expect(throws: PaperbackBackup.Failure.notPaperback) {
            try PaperbackBackup.read(Self.zip([("a.txt", Data())]))
        }
        #expect(throws: PaperbackBackup.Failure.notPaperback) { try PaperbackBackup.read(Data("nope".utf8)) }
        // Without tabs, a title's tab references are dropped.
        let noTabs = try PaperbackBackup.read(Self.sample(tabs: false))
        #expect(noTabs.categories == 0)
        #expect(noTabs.backup.manga.flatMap(\.categories).isEmpty)
    }

    @Test func restoresIntoTheLibraryAndTwiceIsIdempotent() async throws {
        let imported = try PaperbackBackup.read(Self.sample())
        let database = try AppDatabase.inMemory()
        let first = try await database.restore(imported.backup)
        #expect(first.mangaRestored == 3)
        #expect(first.chaptersAdded == 4)
        #expect(first.categoriesCreated == 2)
        #expect(first.sources[PaperbackBackup.placeholderID("Example Reader")] == "Example Reader")
        let library = try await database.library()
        #expect(library.count == 3)
        let one = try #require(library.first { $0.manga.title == "Series One" })
        #expect(one.totalChapters == 3)
        #expect(one.read == 1)
        let second = try await database.restore(imported.backup)
        #expect(second.chaptersAdded == 0)
        #expect(second.categoriesCreated == 0)
        #expect(try await database.library().count == 3)
    }
}
