import Foundation
import MangaCore
import MangaData
import Testing
@testable import Tachiyomi

struct DuplicateFinderTests {
    func record(_ id: Int64, _ title: String, source: Int64 = 1, favorite: Bool = true) -> MangaRecord {
        var manga = MangaRecord(source: source, manga: SManga(url: "/\(id)", title: title))
        manga.id = id
        manga.favorite = favorite
        return manga
    }

    @Test func normalisesCaseAccentsPunctuationAndSpacing() {
        #expect(TitleNormalizer.normalize("Kaguya-sama: Love Is War") == TitleNormalizer
            .normalize("kaguya sama love is war"))
        #expect(TitleNormalizer.normalize("Pokémon Adventures") == "pokemonadventures")
        #expect(TitleNormalizer.normalize("Re:Zero") == TitleNormalizer.normalize("Re Zero"))
        #expect(TitleNormalizer.normalize("ＯＮＥ ＰＩＥＣＥ") == "onepiece")
        #expect(TitleNormalizer.normalize("進撃の巨人!") == "進撃の巨人")
        #expect(TitleNormalizer.normalize("Berserk") != TitleNormalizer.normalize("Berserk 2"))
    }

    @Test func findsLibraryEntriesWithTheSameTitleOtherSourcesFirst() {
        let adding = record(10, "One-Piece", source: 1, favorite: false)
        let library = [
            record(1, "one piece", source: 1),
            record(2, "ONE PIECE", source: 2),
            record(3, "One Piece Party", source: 2),
            record(4, "One Piece", source: 3, favorite: false),
            record(10, "One-Piece", source: 1),
        ]
        let found = DuplicateFinder.duplicates(of: adding, in: library)
        // Not itself, not a non-favourite, not a different title; other sources first.
        #expect(found.map(\.id) == [2, 1])
    }

    @Test func blankTitlesNeverMatch() {
        let adding = record(10, "!!!", favorite: false)
        #expect(DuplicateFinder.duplicates(of: adding, in: [record(1, "???")]).isEmpty)
    }
}

struct LocalImportTests {
    func tempDir() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("import-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    @Test func cleansTitlesFromFileNames() {
        #expect(LocalImport.cleanTitle("[Group] Berserk v01 c003 (2019)") == "Berserk")
        #expect(LocalImport.cleanTitle("Berserk - Chapter 12") == "Berserk")
        #expect(LocalImport.cleanTitle("One_Piece_ch.5") == "One Piece")
        #expect(LocalImport.cleanTitle("Berserk 012") == "Berserk")
        #expect(LocalImport.cleanTitle("Mob Psycho 100 v01") == "Mob Psycho 100")
        #expect(LocalImport.cleanTitle("42") == "42")
    }

    @Test func suggestsOneSeriesNameForSeveralFiles() {
        let files = ["Berserk v01.cbz", "Berserk v02.cbz"].map { URL(fileURLWithPath: "/x/\($0)") }
        #expect(LocalImport.suggestedName(for: files) == "Berserk")
        let shared = ["Dungeon Meshi 001.zip", "Dungeon Meshi 002 extra.zip"].map { URL(fileURLWithPath: "/x/\($0)") }
        #expect(LocalImport.suggestedName(for: shared) == "Dungeon Meshi")
        let images = ["1.jpg", "2.png"].map { URL(fileURLWithPath: "/My Scans/\($0)") }
        #expect(LocalImport.suggestedName(for: images) == "My Scans")
    }

    @Test func sanitisesAndAvoidsNameClashes() throws {
        #expect(LocalImport.sanitize("a/b:c") == "a b c")
        #expect(LocalImport.sanitize("..hidden") == "hidden")
        #expect(LocalImport.sanitize("  ") == "Imported")
        let dir = try tempDir()
        try Data().write(to: dir.appendingPathComponent("ch.cbz"))
        try Data().write(to: dir.appendingPathComponent("ch (2).cbz"))
        #expect(LocalImport.uniqueURL(for: "ch.cbz", in: dir).lastPathComponent == "ch (3).cbz")
        #expect(LocalImport.uniqueURL(for: "new.cbz", in: dir).lastPathComponent == "new.cbz")
    }

    @Test func plansAndCopiesIntoTheLocalLayout() async throws {
        let picked = try tempDir()
        let root = try tempDir()
        let archive = LocalSourceTests.zip([("02.png", Data("b".utf8), false), ("01.png", Data("a".utf8), true)])
        try archive.write(to: picked.appendingPathComponent("Blame v01.cbz"))
        try archive.write(to: picked.appendingPathComponent("Blame v02.zip"))
        // A series folder with one chapter folder; a loose image; something unsupported.
        let series = picked.appendingPathComponent("Biomega", isDirectory: true)
        let chapter = series.appendingPathComponent("Chapter 1", isDirectory: true)
        try FileManager.default.createDirectory(at: chapter, withIntermediateDirectories: true)
        try Data("p".utf8).write(to: chapter.appendingPathComponent("001.jpg"))
        try Data("i".utf8).write(to: picked.appendingPathComponent("extra.jpg"))
        try Data("x".utf8).write(to: picked.appendingPathComponent("notes.txt"))

        let urls = ["Blame v02.zip", "Blame v01.cbz", "Biomega", "extra.jpg", "notes.txt"]
            .map { picked.appendingPathComponent($0) }
        let plan = LocalImport.plan(for: urls)
        #expect(plan.seriesFolders.map(\.name) == ["Biomega"])
        #expect(plan.loose.map(\.name) == ["Blame v01.cbz", "Blame v02.zip", "extra.jpg"])
        #expect(plan.unsupported.map(\.lastPathComponent) == ["notes.txt"])
        #expect(plan.needsName)

        var steps: [Int] = []
        let outcome = LocalImport.perform(plan, seriesName: "Blame!", root: root) { done, _ in steps.append(done) }
        #expect(outcome.failures.isEmpty)
        #expect(outcome.imported == 4)
        #expect(Set(outcome.series) == ["Biomega", "Blame!"])
        #expect(steps == [0, 1, 2, 3, 4])

        let blame = root.appendingPathComponent("Blame!")
        let names = try FileManager.default.contentsOfDirectory(atPath: blame.path).sorted()
        #expect(names == ["Blame v01.cbz", "Blame v02.zip", "Chapter 3", "cover.png"])
        // The cover is the first page of the first chapter.
        #expect(try Data(contentsOf: blame.appendingPathComponent("cover.png")) == Data("a".utf8))
        #expect(FileManager.default.fileExists(atPath: root.appendingPathComponent("Biomega/cover.jpg").path))

        // The local source sees both series straight away.
        let listed = try await LocalSource(root: root).popular(page: 1).mangas.map(\.title)
        #expect(listed == ["Biomega", "Blame!"])

        // Importing the same files again adds them beside the old ones.
        let again = LocalImport.perform(LocalImport.plan(for: [urls[1]]), seriesName: "Blame!", root: root)
        #expect(again.imported == 1)
        #expect(FileManager.default.fileExists(atPath: blame.appendingPathComponent("Blame v01 (2).cbz").path))
    }
}

struct GlobalSearchOrderingTests {
    typealias Row = GlobalSearchModel.Row

    func row(_ id: Int64, _ state: GlobalSearchModel.State, order: Int) -> Row {
        Row(source: SourceItem(id: id, name: "S\(id)", lang: "en", supportsLatest: false), state: state, order: order)
    }

    func item(_ id: Int64) -> BrowseItem {
        var manga = MangaRecord(source: 1, manga: SManga(url: "/\(id)", title: "T\(id)"))
        manga.id = id
        return BrowseItem(manga: manga)
    }

    @Test func ranksResultsThenLoadingThenEmptyThenFailedKeepingOrder() {
        let rows = [
            row(1, .failed("boom", challenge: nil), order: 0),
            row(2, .results([]), order: 1),
            row(3, .loading, order: 2),
            row(4, .results([item(1)]), order: 3),
            row(5, .results([item(2)]), order: 4),
            row(6, .loading, order: 5),
        ]
        #expect(GlobalSearchModel.ranked(rows).map(\.id) == [4, 5, 3, 6, 2, 1])
    }

    @Test func hasResultsFilterKeepsLoadingRows() {
        let rows = [
            row(1, .failed("boom", challenge: nil), order: 0),
            row(2, .results([]), order: 1),
            row(3, .loading, order: 2),
            row(4, .results([item(1)]), order: 3),
        ]
        #expect(GlobalSearchModel.visible(rows, onlyWithResults: true).map(\.id) == [3, 4])
        #expect(GlobalSearchModel.visible(rows, onlyWithResults: false).count == 4)
    }
}
