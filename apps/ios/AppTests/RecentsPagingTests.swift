import Foundation
import MangaCore
import MangaData
import Testing
@testable import Tachiyomi

/// Recents pages history and updates in as the list scrolls (J2K's endless Recents).
struct RecentsPagingTests {
    let day: Millis = 86_400_000

    func manga(_ id: Int64) -> MangaRecord {
        var record = MangaRecord(source: 2, manga: SManga(url: "/m/\(id)", title: "M\(id)"))
        record.id = id
        record.favorite = true
        return record
    }

    func chapter(_ id: Int64, manga: Int64, order: Int = 0, fetched: Millis = 0) -> ChapterRecord {
        var record = ChapterRecord(
            mangaID: manga,
            chapter: SChapter(url: "/c/\(id)", name: "Ch.\(id)"),
            sourceOrder: order
        )
        record.id = id
        record.dateFetch = fetched
        return record
    }

    func read(_ id: Int64, manga mangaID: Int64, at time: Millis) -> HistoryEntry {
        // One history row per chapter, as in the database.
        var history = HistoryRecord(chapterID: id, lastRead: time)
        history.id = id
        return HistoryEntry(
            history: history,
            chapter: chapter(id, manga: mangaID, order: Int(100 - id)),
            manga: manga(mangaID)
        )
    }

    var utc: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC") ?? .current
        return calendar
    }

    func historySections(_ entries: [HistoryEntry], grouping: RecentsHistoryGrouping) -> [RecentSection] {
        RecentsLogic.sections(
            type: .history,
            input: .init(history: entries),
            query: "",
            options: .init(historyGrouping: grouping),
            calendar: utc,
            now: RecentsLogic.date(30 * day)
        )
    }

    @Test func aDayGroupSplitAcrossPagesMergesIntoOneRow() {
        // Manga 1 read five chapters on day 20; the page boundary falls in the middle of them.
        let all = [
            read(10, manga: 1, at: 20 * day + 900),
            read(20, manga: 2, at: 20 * day + 800),
            read(9, manga: 1, at: 20 * day + 700),
            read(8, manga: 1, at: 20 * day + 600),
            read(7, manga: 1, at: 20 * day + 500),
            read(6, manga: 1, at: 20 * day + 400),
            read(30, manga: 3, at: 19 * day),
        ]
        var stream = RecentsPaging.Stream<HistoryEntry>()
        stream.replace(with: Array(all.prefix(3)), limit: 3)
        #expect(stream.hasMore)
        let firstPage = historySections(stream.entries, grouping: .byDay)
        #expect(firstPage.flatMap(\.items).first { $0.manga.id == 1 }?.extra.count == 1)

        stream.append(Array(all[3 ..< 6]), limit: 3)
        stream.append(Array(all[6...]), limit: 3)
        #expect(!stream.hasMore)
        for grouping in RecentsHistoryGrouping.allCases {
            let paged = historySections(stream.entries, grouping: grouping)
            let whole = historySections(all, grouping: grouping)
            #expect(paged.map(\.items) == whole.map(\.items))
        }
        let rows = historySections(stream.entries, grouping: .byDay).flatMap(\.items)
        // One row for manga 1 on day 20 holding all five chapters, not two.
        #expect(rows.filter { $0.manga.id == 1 }.count == 1)
        #expect(rows.first { $0.manga.id == 1 }?.extra.count == 4)
    }

    @Test func updatesDaySplitAcrossPagesMerges() {
        let entries = (1 ... 6).reversed().map { id in
            UpdateEntry(
                chapter: chapter(Int64(id), manga: 1, order: 6 - id, fetched: 20 * day + Millis(id)),
                manga: manga(1)
            )
        }
        var stream = RecentsPaging.Stream<UpdateEntry>()
        stream.replace(with: Array(entries.prefix(4)), limit: 4)
        stream.append(Array(entries.dropFirst(4)), limit: 4)
        let sections = RecentsLogic.updateSections(stream.entries, calendar: utc, now: RecentsLogic.date(30 * day))
        #expect(sections.count == 1)
        #expect(sections[0].items.count == 1)
        #expect(sections[0].items[0].extra.count == 5)
    }

    @Test func appendingSkipsRowsAlreadyLoaded() {
        var stream = RecentsPaging.Stream<HistoryEntry>()
        stream.replace(with: [read(3, manga: 1, at: 30), read(2, manga: 1, at: 20)], limit: 2)
        // A row read at the top meanwhile shifts the offset: the next page repeats one row.
        stream.append([read(2, manga: 1, at: 20), read(1, manga: 1, at: 10)], limit: 2)
        #expect(stream.entries.map(\.id) == [3, 2, 1])
        #expect(stream.hasMore)
        stream.append([], limit: 2)
        #expect(!stream.hasMore)
    }

    @Test func reloadKeepsTheLoadedDepth() {
        var stream = RecentsPaging.Stream<HistoryEntry>()
        #expect(stream.reloadLimit == RecentsPaging.firstPage)
        let deep = (0 ..< Int64(RecentsPaging.firstPage + 2 * RecentsPaging.pageSize)).map {
            read($0 + 1, manga: 1, at: 100_000 - $0)
        }
        stream.replace(with: Array(deep.prefix(RecentsPaging.firstPage)), limit: RecentsPaging.firstPage)
        stream.append(Array(deep.dropFirst(RecentsPaging.firstPage).prefix(RecentsPaging.pageSize)), limit: 100)
        #expect(stream.entries.count == RecentsPaging.firstPage + RecentsPaging.pageSize)
        // Pull to refresh, marking read, removing history: reload as deep as loaded, not page 1.
        let limit = stream.reloadLimit
        #expect(limit == RecentsPaging.firstPage + RecentsPaging.pageSize)
        stream.replace(with: Array(deep.prefix(limit)), limit: limit)
        #expect(stream.entries.count == limit)
        #expect(stream.hasMore)
        // A row removed from history: the reload is still full, so paging goes on.
        stream.replace(with: Array(deep.dropFirst().prefix(limit)), limit: limit)
        #expect(stream.hasMore)
    }

    @Test func allViewHoldsBackRowsAPendingPageCouldOutrank() {
        var history = RecentsPaging.Stream<HistoryEntry>()
        history.replace(with: [read(1, manga: 1, at: 500), read(2, manga: 2, at: 400)], limit: 2)
        var updates = RecentsPaging.Stream<UpdateEntry>()
        updates.replace(with: [UpdateEntry(chapter: chapter(9, manga: 3, fetched: 300), manga: manga(3))], limit: 5)
        // Updates are all loaded; history might have more below 400.
        #expect(RecentsPaging.completeAfter(history: history, updates: updates) == 400)
        let next = RecentsPaging.nextStream(history: history, updates: updates, type: .all, query: "")
        #expect(next.history && !next.updates)

        var input = RecentsLogic.Input(history: history.entries, updates: updates.entries)
        input.completeAfter = RecentsPaging.completeAfter(history: history, updates: updates)
        let shown = RecentsLogic.sections(type: .all, input: input, query: "").flatMap(\.items)
        #expect(shown.map(\.manga.id) == [1, 2])

        history.append([read(3, manga: 4, at: 350)], limit: 2)
        input = RecentsLogic.Input(history: history.entries, updates: updates.entries)
        input.completeAfter = RecentsPaging.completeAfter(history: history, updates: updates)
        #expect(input.completeAfter == 0)
        let all = RecentsLogic.sections(type: .all, input: input, query: "").flatMap(\.items)
        #expect(all.map(\.manga.id) == [1, 2, 4, 3])
    }

    @Test func eachViewPagesWhatItShows() {
        func paged(_ type: RecentsViewType, _ query: String = "") -> [Bool] {
            let streams = RecentsPaging.pagedStreams(type: type, query: query)
            return [streams.history, streams.updates]
        }
        #expect(paged(.history) == [true, false])
        #expect(paged(.updates) == [false, true])
        #expect(paged(.all) == [true, true])
        #expect(paged(.grouped) == [false, false])
        // A search in the grouped view lists everything that matches, so it pages too.
        #expect(paged(.grouped, "a") == [true, true])
    }
}
