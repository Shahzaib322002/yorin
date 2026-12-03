import Foundation
import Testing
@testable import MangaCore

struct ModelTests {
    @Test func statusRawValuesMatchJ2K() {
        // SManga.UNKNOWN … ON_HIATUS; these are persisted in backups.
        #expect(MangaStatus.allCases.map(\.rawValue) == Array(0 ... 6))
        #expect(MangaStatus.onHiatus.rawValue == 6)
    }

    @Test func genresAreSplitAndTrimmed() {
        let manga = SManga(url: "/m/1", title: "T", genre: "Action, Comedy,,  Drama ")
        #expect(manga.genres == ["Action", "Comedy", "Drama"])
        #expect(SManga(url: "/m/2", title: "T").genres.isEmpty)
    }

    @Test func chapterDefaultsMatchUpstream() {
        let chapter = SChapter(url: "/c/1", name: "Ch. 1")
        #expect(chapter.chapterNumber == -1)
        #expect(chapter.dateUpload == 0)
    }

    @Test func dateUploadIsStoredInMilliseconds() {
        var chapter = SChapter(url: "/c/1", name: "Ch. 1")
        chapter.setDateUpload(Date(timeIntervalSince1970: 1_700_000_000.1239))
        #expect(chapter.dateUpload == 1_700_000_000_123)
        chapter.setDateUpload(nil)
        #expect(chapter.dateUpload == 0)
    }

    @Test func pageNumberIsOneBased() {
        #expect(Page(index: 0).number == 1)
    }
}

struct FilterTests {
    let filters: [Filter] = [
        .header("Pick a few"),
        .select(name: "Type", options: ["Any", "Manga", "Manhwa"], state: 2),
        .text(name: "Author", state: "Oda"),
        .group(name: "Genres", filters: [
            .triState(name: "Action", state: .include),
            .triState(name: "Romance", state: .exclude),
        ]),
        .sort(name: "Sort", options: ["Latest", "Popular"], selection: .init(index: 1, ascending: false)),
    ]

    @Test func findsStateByName() {
        #expect(filters.selectState("Type") == 2)
        #expect(filters.textState("Author") == "Oda")
        #expect(filters.groupFilters("Genres").count == 2)
        #expect(filters.sortSelection("Sort") == .init(index: 1, ascending: false))
    }

    @Test func missingOrMismatchedFiltersGiveNil() {
        #expect(filters.selectState("Nope") == nil)
        #expect(filters.textState("Type") == nil)
        #expect(filters.groupFilters("Author").isEmpty)
    }

    @Test func triStateRawValuesMatchUpstream() {
        #expect(Filter.TriState.allCases.map(\.rawValue) == [0, 1, 2])
    }
}

struct SourceDefaultsTests {
    struct Minimal: Source {
        let id: Int64 = 1
        let name = "Minimal"
        let lang = "en"
        let supportsLatest = false
        func popular(page _: Int) async throws -> MangaPage {
            MangaPage(mangas: [], hasNextPage: false)
        }

        func search(page _: Int, query _: String, filters _: [Filter]) async throws -> MangaPage {
            MangaPage(mangas: [], hasNextPage: false)
        }

        func mangaUpdate(
            _ manga: SManga,
            chapters: [SChapter],
            fetchDetails _: Bool,
            fetchChapters _: Bool
        ) async throws -> MangaUpdate {
            MangaUpdate(manga: manga, chapters: chapters)
        }

        func pages(_: SChapter) async throws -> [Page] {
            []
        }
    }

    /// Resolves image URLs itself, counting how often it is asked.
    actor Resolver: Source {
        nonisolated let id: Int64 = 2
        nonisolated let name = "Resolver"
        nonisolated let lang = "all"
        nonisolated let supportsLatest = false
        private(set) var resolveCount = 0
        func popular(page _: Int) async throws -> MangaPage {
            MangaPage(mangas: [], hasNextPage: false)
        }

        func search(page _: Int, query _: String, filters _: [Filter]) async throws -> MangaPage {
            MangaPage(mangas: [], hasNextPage: false)
        }

        func mangaUpdate(
            _ manga: SManga,
            chapters: [SChapter],
            fetchDetails _: Bool,
            fetchChapters _: Bool
        ) async throws -> MangaUpdate {
            MangaUpdate(manga: manga, chapters: chapters)
        }

        func pages(_: SChapter) async throws -> [Page] {
            []
        }

        func imageURL(_ page: Page) async throws -> String {
            resolveCount += 1
            return "https://img.example/\(page.index).jpg"
        }
    }

    @Test func displayNameIncludesUppercasedLanguage() {
        #expect(Minimal().displayName == "Minimal (EN)")
    }

    @Test func latestIsUnsupportedByDefault() async {
        await #expect(throws: SourceError.unsupported("Latest updates")) {
            try await Minimal().latest(page: 1)
        }
    }

    @Test func imageRequestUsesTheKnownImageURL() async throws {
        let request = try await Minimal().imageRequest(Page(index: 0, imageURL: "https://img.example/a.jpg"))
        #expect(request.url?.absoluteString == "https://img.example/a.jpg")
    }

    @Test func imageRequestWithoutAnyURLFails() async {
        await #expect(throws: SourceError.missingImageURL(page: 3)) {
            try await Minimal().imageRequest(Page(index: 3, url: "/p/4"))
        }
    }

    @Test func imageRequestResolvesOnlyWhenTheURLIsMissing() async throws {
        let source = Resolver()
        _ = try await source.imageRequest(Page(index: 0, imageURL: "https://img.example/known.jpg"))
        #expect(await source.resolveCount == 0)
        let request = try await source.imageRequest(Page(index: 4, url: "/p/5"))
        #expect(request.url?.absoluteString == "https://img.example/4.jpg")
        #expect(await source.resolveCount == 1)
    }

    @Test func transformImageIsIdentityByDefault() async throws {
        let data = Data([1, 2, 3])
        #expect(try await Minimal().transformImage(data, page: Page(index: 0)) == data)
    }
}

struct MergingTests {
    @Test func keepsWhatTheDetailsResponseLeavesOut() {
        let listed = SManga(url: "/m/1", title: "Title", thumbnailURL: "https://img/old.jpg")
        let fetched = SManga(url: "", title: "", author: "Author", status: .ongoing)
        let merged = listed.merging(fetched)
        #expect(merged.url == "/m/1")
        #expect(merged.title == "Title")
        #expect(merged.thumbnailURL == "https://img/old.jpg")
        #expect(merged.author == "Author")
        #expect(merged.status == .ongoing)
    }

    @Test func replacesFieldsTheResponseHas() {
        let listed = SManga(url: "/m/1", title: "Old", genre: "A")
        let merged = listed.merging(SManga(url: "/m/2", title: "New", genre: "B", initialized: true))
        #expect(merged.url == "/m/2")
        #expect(merged.title == "New")
        #expect(merged.genre == "B")
        #expect(merged.initialized)
    }
}
