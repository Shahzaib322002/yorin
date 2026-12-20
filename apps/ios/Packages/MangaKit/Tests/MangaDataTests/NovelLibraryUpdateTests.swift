import Testing
@testable import MangaData

struct NovelLibraryUpdateTests {
    private func item(
        _ id: Int64,
        kind: NovelKind = .web,
        source: Int64 = 5,
        file: String? = nil,
        unread: Int = 0,
        read: Int = 0,
        categories: [Int64] = []
    ) -> LibraryNovel {
        var novel = NovelRecord(kind: kind, sourceID: source, url: "/n\(id)", title: "Novel \(id)")
        novel.id = id
        novel.filePath = file
        return LibraryNovel(novel: novel, unread: unread, readCount: read, totalChapters: 10, categoryIDs: categories)
    }

    @Test func updatesOnlyNovelsWithAPluginSource() {
        let items = [
            item(1), item(2, kind: .light), item(3, kind: .book, file: "a.epub"), item(4, source: 99),
            item(5, file: "x.txt"),
        ]
        let ids = NovelLibraryUpdate.candidates(in: items, trackerSourceID: 99).map(\.id)
        #expect(ids == [1, 2])
    }

    @Test func updateCategoryKeepsItsMembersOnly() {
        let items = [item(1, categories: [7]), item(2, categories: [8]), item(3)]
        #expect(NovelLibraryUpdate.candidates(in: items, categoryID: 7, trackerSourceID: 99).map(\.id) == [1])
    }

    @Test func summaryLine() {
        #expect(NovelLibraryUpdate.summary(newChapters: [0, 0], failed: 0) == "Nothing new")
        #expect(NovelLibraryUpdate.summary(newChapters: [3, 2, 0], failed: 0) == "5 new chapters in 2 novels")
        #expect(
            NovelLibraryUpdate.summary(newChapters: [1], failed: 1)
                == "1 new chapter in 1 novel \u{B7} 1 couldn't update"
        )
        #expect(NovelLibraryUpdate.summary(newChapters: [], failed: 2) == "Nothing new \u{B7} 2 couldn't update")
    }

    @Test func surprisePrefersStartedThenUnreadThenAny() {
        let started = item(1, unread: 4, read: 2)
        let fresh = item(2, unread: 9)
        let done = item(3, read: 10)
        #expect(NovelLibraryUpdate.surprise(in: [done, fresh, started], random: { _ in 0 })?.id == 1)
        #expect(NovelLibraryUpdate.surprise(in: [done, fresh], random: { _ in 0 })?.id == 2)
        #expect(NovelLibraryUpdate.surprise(in: [done], random: { _ in 0 })?.id == 3)
        #expect(NovelLibraryUpdate.surprise(in: [], random: { _ in 0 }) == nil)
    }
}
