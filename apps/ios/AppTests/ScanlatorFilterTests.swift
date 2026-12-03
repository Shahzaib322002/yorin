import Foundation
import MangaCore
import MangaData
import Testing
@testable import Tachiyomi

/// The chapter list, start/continue button and Recents' next chapter with J2K's scanlator filter.
struct ScanlatorChapterListTests {
    func chapter(_ order: Int, scanlator: String?, read: Bool = false) -> ChapterRecord {
        var record = ChapterRecord(
            mangaID: 1,
            chapter: SChapter(
                url: "/c/\(order)",
                name: "Ch.\(order)",
                chapterNumber: Float(10 - order),
                scanlator: scanlator
            ),
            sourceOrder: order
        )
        record.id = Int64(order + 1)
        record.read = read
        return record
    }

    /// Source order 0 is the newest: 3 (Beta), 2 (Alpha) and 1 (Beta) unread, 0 (Alpha) read.
    var chapters: [ChapterRecord] {
        [
            chapter(3, scanlator: "Beta"),
            chapter(2, scanlator: "Alpha"),
            chapter(1, scanlator: "Beta"),
            chapter(0, scanlator: "Alpha", read: true),
        ]
    }

    func manga(excluding excluded: Set<String>) -> MangaRecord {
        var manga = MangaRecord(source: 1, manga: SManga(url: "/m", title: "M"))
        manga.id = 1
        manga.excludedScanlators = excluded
        return manga
    }

    @Test func nextToReadSkipsExcludedScanlators() {
        #expect(ChapterList.nextToRead(chapters)?.sourceOrder == 3)
        let visible = ScanlatorFilter.visible(chapters, manga: manga(excluding: ["Beta"]))
        #expect(ChapterList.nextToRead(visible)?.sourceOrder == 2)
        #expect(ChapterList.displayed(visible, flags: ChapterFlags(rawValue: 0)).map(\.sourceOrder) == [0, 2])
    }

    @Test func nothingToReadWhenOnlyExcludedChaptersAreLeft() {
        let visible = ScanlatorFilter.visible(chapters, manga: manga(excluding: ["Alpha", "Beta"]))
        #expect(visible.isEmpty)
        #expect(ChapterList.nextToRead(visible) == nil)
    }

    @Test func recentsNextChapterSkipsExcludedScanlators() {
        let finished = chapters[1]
        let visible = ScanlatorFilter.visible(chapters, manga: manga(excluding: ["Beta"]), keeping: finished.id)
        // After 2 (Alpha) comes 1 (Beta), hidden, so nothing is left to continue.
        #expect(RecentsLogic.nextChapter(after: finished, in: chapters)?.sourceOrder == 1)
        #expect(RecentsLogic.nextChapter(after: finished, in: visible) == nil)
    }

    @Test func headerHintCountsHiddenScanlators() {
        #expect(ScanlatorFilterSection.hiddenHint(1) == "1 scanlator hidden")
        #expect(ScanlatorFilterSection.hiddenHint(2) == "2 scanlators hidden")
    }
}
