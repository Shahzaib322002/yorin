import Foundation
import MangaData

/// J2K's Recents view types (`RecentsViewType`).
enum RecentsViewType: Int, CaseIterable, Identifiable {
    case grouped = 0
    case all = 1
    case history = 2
    case updates = 3

    var id: Int {
        rawValue
    }

    var title: String {
        switch self {
        case .grouped: "Grouped"
        case .all: "All"
        case .history: "History"
        case .updates: "Updates"
        }
    }
}

/// J2K's `RecentsPresenter.GroupType`: how history folds a manga's chapters into one row.
enum RecentsHistoryGrouping: String, CaseIterable, Identifiable {
    case bySeries = "BySeries"
    case byWeek = "ByWeek"
    case byDay = "ByDay"
    case never = "Never"

    var id: String {
        rawValue
    }

    var title: String {
        switch self {
        case .bySeries: "By series"
        case .byWeek: "By week"
        case .byDay: "By day"
        case .never: "Never"
        }
    }
}

/// J2K's `RecentMangaAdapter.ShowRecentsDLs`: which rows show a download button.
enum RecentsDownloadButtons: String, CaseIterable, Identifiable {
    case none = "None"
    case onlyUnread = "OnlyUnread"
    case onlyDownloaded = "OnlyDownloaded"
    case unreadOrDownloaded = "UnreadOrDownloaded"
    case all = "All"

    var id: String {
        rawValue
    }

    var title: String {
        switch self {
        case .none: "Never"
        case .onlyUnread: "Only unread"
        case .onlyDownloaded: "Only downloaded"
        case .unreadOrDownloaded: "Unread or downloaded"
        case .all: "Always"
        }
    }

    /// Whether a chapter's row shows its download button.
    func shows(read: Bool, downloaded: Bool) -> Bool {
        switch self {
        case .none: false
        case .onlyUnread: !read
        case .onlyDownloaded: downloaded
        case .unreadOrDownloaded: !read || downloaded
        case .all: true
        }
    }
}

/// A chapter grouped under a Recents row (J2K's `extraChapters`), with when it was read.
struct RecentChapter: Hashable {
    let chapter: ChapterRecord
    let lastRead: Millis?
}

/// One Recents row (J2K's `RecentMangaItem`): a manga, the chapter a tap opens, and the other
/// chapters of the same manga grouped under it.
struct RecentItem: Identifiable, Hashable {
    enum Kind: Hashable {
        /// Reading history. `chapter` may be the next chapter after a finished one (`lastReadChapter`).
        case read
        /// New chapters of a library manga.
        case update
        /// Added to the library recently, nothing read or fetched since.
        case added
    }

    let manga: MangaRecord
    let chapter: ChapterRecord?
    let kind: Kind
    /// Last read time, fetch time or time added: what the row is sorted by.
    let date: Millis
    /// When the row's chapter, or `lastReadChapter`, was read.
    var lastRead: Millis?
    /// The finished chapter when `chapter` is the next one to read ("Last read chapter 11").
    var lastReadChapter: ChapterRecord?
    var extra: [RecentChapter] = []

    var id: String {
        "\(kind)-\(manga.id ?? 0)-\(chapter?.id ?? 0)-\(date)"
    }
}

/// A block of rows: J2K's headers in the grouped view, days in updates, none elsewhere.
struct RecentSection: Identifiable {
    enum Kind: Hashable {
        case newChapters, continueReading, newAdditions, plain
        case day(Date)
    }

    let kind: Kind
    let title: String?
    let items: [RecentItem]

    var id: Kind {
        kind
    }
}

/// J2K's Recents rules (`RecentsPresenter.getRecents`).
enum RecentsLogic {
    struct Input {
        var history: [HistoryEntry] = []
        var updates: [UpdateEntry] = []
        var added: [MangaRecord] = []
        /// Each manga's chapters in source order (newest first), to find the next chapter.
        var chapters: [Int64: [ChapterRecord]] = [:]
        /// With history and updates still paging in, the time down to which both are fully
        /// loaded (`RecentsPaging.completeAfter`): the all view holds back older rows until
        /// the pages that could outrank them are in. 0 when everything is loaded.
        var completeAfter: Millis = 0
        /// Cached English titles by library title, so the search finds either name.
        var englishTitles: [String: String] = [:]

        func matches(_ title: String, _ query: String) -> Bool {
            title.localizedCaseInsensitiveContains(query)
                || englishTitles[title]?.localizedCaseInsensitiveContains(query) == true
        }
    }

    /// The options of J2K's Recents sheet that change which rows show and how they group.
    struct Options: Equatable {
        /// J2K's "group chapters" for history.
        var historyGrouping: RecentsHistoryGrouping = .byDay
        /// The same setting for updates.
        var updatesGrouping: RecentsHistoryGrouping = .byDay
        /// J2K's "show read chapters in Grouped and All": finished manga stay with their last chapter.
        var showRead = false
        /// J2K's "sort by fetched time" for updates; otherwise each day sorts by upload date.
        var sortUpdatesByFetched = false
    }

    static func sections(
        type: RecentsViewType,
        input: Input,
        query: String,
        options: Options = Options(),
        calendar: Calendar = .current,
        now: Date = Date()
    ) -> [RecentSection] {
        let input = filtered(input, query: query)
        // A search also shows finished manga, as J2K's.
        let showRead = options.showRead || !query.isEmpty
        switch type {
        case .updates:
            return updateSections(
                input.updates,
                byFetched: options.sortUpdatesByFetched,
                grouping: options.updatesGrouping,
                calendar: calendar,
                now: now
            )
        case .history:
            let items = historyItems(input, grouping: options.historyGrouping, calendar: calendar)
            return daySections(items, calendar: calendar, now: now)
        case .all:
            return allSections(input, showRead: showRead)
        case .grouped:
            // A search shows everything that matches, as J2K's ungrouped list.
            if !query.isEmpty {
                return allSections(input, showRead: showRead)
            }
            return groupedSections(latestPerManga(input, showRead: showRead))
        }
    }

    private static func allSections(_ input: Input, showRead: Bool) -> [RecentSection] {
        let items = latestPerManga(input, showRead: showRead).filter { $0.date >= input.completeAfter }
        return items.isEmpty ? [] : [RecentSection(kind: .plain, title: nil, items: items)]
    }

    private static func filtered(_ input: Input, query: String) -> Input {
        guard !query.isEmpty else { return input }
        var result = input
        result.history = input.history.filter { input.matches($0.manga.title, query) }
        result.updates = input.updates.filter { input.matches($0.manga.title, query) }
        result.added = input.added.filter { input.matches($0.title, query) }
        return result
    }

    // MARK: Next chapter

    /// The first unread chapter after `chapter` in reading order (J2K's `getNextChapter`).
    static func nextChapter(after chapter: ChapterRecord, in chapters: [ChapterRecord]) -> ChapterRecord? {
        // Source order 0 is the newest, so reading order is the reverse.
        let reading = chapters.sorted { $0.sourceOrder > $1.sourceOrder }
        guard let index = reading.firstIndex(where: { $0.id == chapter.id }) else {
            return reading.first { !$0.read }
        }
        return reading[(index + 1)...].first { !$0.read }
    }

    /// For a read chapter, the row shows the next one to read and remembers the finished one.
    /// Without a next chapter a finished manga has nothing to continue (nil), unless read rows
    /// are shown, when it keeps its last chapter.
    private static func continuing(
        _ item: RecentItem,
        chapters: [ChapterRecord],
        showRead: Bool = false
    ) -> RecentItem? {
        guard let chapter = item.chapter, chapter.read else { return item }
        let visible = ScanlatorFilter.visible(chapters, manga: item.manga, keeping: chapter.id)
        guard let next = nextChapter(after: chapter, in: visible) else { return showRead ? item : nil }
        var result = RecentItem(manga: item.manga, chapter: next, kind: .read, date: item.date)
        result.lastRead = item.lastRead
        result.lastReadChapter = chapter
        result.extra = [RecentChapter(chapter: chapter, lastRead: item.lastRead)] + item.extra
        return result
    }

    // MARK: Updates

    /// New chapters folded per manga and day, week or series, or one row each (`grouping`),
    /// newest day first; a row sits under the day of its newest chapter. Each day's rows sort by
    /// upload date, or by fetch time with J2K's "sort by fetched time".
    static func updateSections(
        _ updates: [UpdateEntry],
        byFetched: Bool = true,
        grouping: RecentsHistoryGrouping = .byDay,
        calendar: Calendar,
        now: Date
    ) -> [RecentSection] {
        let byMangaAndPeriod = Dictionary(grouping: updates) { entry -> HistoryKey in
            let mangaID = entry.manga.id ?? 0
            let fetched = date(entry.chapter.dateFetch)
            switch grouping {
            case .bySeries:
                return HistoryKey(mangaID: mangaID, period: .distantPast, chapterID: nil)
            case .byWeek:
                let start = calendar.dateInterval(of: .weekOfYear, for: fetched)?.start ?? .distantPast
                return HistoryKey(mangaID: mangaID, period: start, chapterID: nil)
            case .byDay:
                return HistoryKey(mangaID: mangaID, period: calendar.startOfDay(for: fetched), chapterID: nil)
            case .never:
                return HistoryKey(mangaID: mangaID, period: .distantPast, chapterID: entry.chapter.id)
            }
        }
        let items = byMangaAndPeriod.values.map { entries in
            // Newest chapter on top, the rest folded under it ("and 2 more").
            let chapters = entries.map(\.chapter).sorted(by: newestFirst)
            var item = RecentItem(
                manga: entries[0].manga,
                chapter: chapters[0],
                kind: .update,
                date: chapters.map(\.dateFetch).max() ?? 0
            )
            item.extra = chapters.dropFirst().map { RecentChapter(chapter: $0, lastRead: nil) }
            let uploaded = chapters.map(\.dateUpload).max() ?? 0
            let day = calendar.startOfDay(for: date(item.date))
            return (day: day, item: item, uploaded: uploaded)
        }
        let days = Dictionary(grouping: items, by: \.day)
        return days.keys.sorted(by: >).map { day in
            let rows = (days[day] ?? []).sorted { lhs, rhs in
                if byFetched || lhs.uploaded == rhs.uploaded {
                    return newestRow(lhs.item, rhs.item)
                }
                return lhs.uploaded > rhs.uploaded
            }
            return RecentSection(
                kind: .day(day),
                title: title(for: day, calendar: calendar, now: now),
                items: rows.map(\.item)
            )
        }
    }

    // MARK: History

    /// Reading history with each manga's chapters folded per day, week or series (J2K's "group
    /// chapters"), newest first. The newest row of each manga shows the next chapter when the
    /// last read one is finished.
    static func historyItems(
        _ input: Input,
        grouping: RecentsHistoryGrouping = .byWeek,
        calendar: Calendar
    ) -> [RecentItem] {
        let groups = Dictionary(grouping: input.history) { entry -> HistoryKey in
            let mangaID = entry.manga.id ?? 0
            let read = date(entry.history.lastRead)
            switch grouping {
            case .bySeries:
                return HistoryKey(mangaID: mangaID, period: .distantPast, chapterID: nil)
            case .byWeek:
                let start = calendar.dateInterval(of: .weekOfYear, for: read)?.start ?? .distantPast
                return HistoryKey(mangaID: mangaID, period: start, chapterID: nil)
            case .byDay:
                return HistoryKey(mangaID: mangaID, period: calendar.startOfDay(for: read), chapterID: nil)
            case .never:
                return HistoryKey(mangaID: mangaID, period: .distantPast, chapterID: entry.chapter.id)
            }
        }
        var items = groups.values.map { entries in
            let sorted = entries.sorted { $0.history.lastRead > $1.history.lastRead }
            var item = RecentItem(
                manga: sorted[0].manga,
                chapter: sorted[0].chapter,
                kind: .read,
                date: sorted[0].history.lastRead
            )
            item.lastRead = sorted[0].history.lastRead
            item.extra = sorted.dropFirst().map { RecentChapter(chapter: $0.chapter, lastRead: $0.history.lastRead) }
            return item
        }
        .sorted(by: newestRow)
        var seen = Set<Int64>()
        for index in items.indices {
            let mangaID = items[index].manga.id ?? 0
            defer { seen.insert(mangaID) }
            guard !seen.contains(mangaID) else { continue }
            if let next = continuing(items[index], chapters: input.chapters[mangaID] ?? []) {
                items[index] = next
            }
        }
        return items
    }

    /// History rows under day headers (Today, Yesterday, the weekday, then the date), each row
    /// under the day it was last read.
    static func daySections(_ items: [RecentItem], calendar: Calendar, now: Date) -> [RecentSection] {
        let byDay = Dictionary(grouping: items) { calendar.startOfDay(for: date($0.date)) }
        return byDay.keys.sorted(by: >).map { day in
            RecentSection(
                kind: .day(day),
                title: title(for: day, calendar: calendar, now: now),
                items: (byDay[day] ?? []).sorted(by: newestRow)
            )
        }
    }

    // MARK: Grouped and all

    /// One row per manga, its most recent activity (J2K's `getAllRecentsTypes`): reading, new
    /// unread chapters, or being added. Finished manga with nothing new drop out.
    static func latestPerManga(_ input: Input, showRead: Bool = false) -> [RecentItem] {
        var candidates: [RecentItem] = []
        let readByManga = Dictionary(grouping: input.history) { $0.manga.id ?? 0 }
        for (mangaID, entries) in readByManga {
            let sorted = entries.sorted { $0.history.lastRead > $1.history.lastRead }
            var item = RecentItem(
                manga: sorted[0].manga,
                chapter: sorted[0].chapter,
                kind: .read,
                date: sorted[0].history.lastRead
            )
            item.lastRead = sorted[0].history.lastRead
            if let next = continuing(item, chapters: input.chapters[mangaID] ?? [], showRead: showRead) {
                candidates.append(next)
            }
        }
        let unread = input.updates.filter { !$0.chapter.read }
        for (_, entries) in Dictionary(grouping: unread, by: { $0.manga.id ?? 0 }) {
            // The first new chapter in reading order (J2K's `getFirstUpdatedChapter`).
            let chapters = entries.map(\.chapter).sorted { $0.sourceOrder > $1.sourceOrder }
            var item = RecentItem(
                manga: entries[0].manga,
                chapter: chapters[0],
                kind: .update,
                date: chapters.map(\.dateFetch).max() ?? 0
            )
            item.extra = chapters.dropFirst().map { RecentChapter(chapter: $0, lastRead: nil) }
            candidates.append(item)
        }
        for manga in input.added {
            candidates.append(RecentItem(manga: manga, chapter: nil, kind: .added, date: manga.dateAdded))
        }
        let latest = Dictionary(grouping: candidates) { $0.manga.id ?? 0 }.values.compactMap { items in
            items.max { $0.date < $1.date }
        }
        return latest.sorted(by: newestRow)
    }

    /// J2K's grouped view: up to 4 manga with new chapters, continue reading up to 9 rows in
    /// all, and 4 new additions, each block ordered by its newest row.
    static func groupedSections(_ items: [RecentItem]) -> [RecentSection] {
        let newChapters = Array(items.filter { $0.kind == .update }.prefix(4))
        let reading = Array(items.filter { $0.kind == .read }.prefix(9 - newChapters.count))
        let added = Array(items.filter { $0.kind == .added }.prefix(4))
        return [
            RecentSection(kind: .newChapters, title: "New chapters", items: newChapters),
            RecentSection(kind: .continueReading, title: "Continue reading", items: reading),
            RecentSection(kind: .newAdditions, title: "New additions", items: added),
        ]
        .filter { !$0.items.isEmpty }
        .sorted { ($0.items.first?.date ?? 0) > ($1.items.first?.date ?? 0) }
    }

    // MARK: Helpers

    private struct HistoryKey: Hashable {
        let mangaID: Int64
        let period: Date
        /// Set when every chapter is its own row.
        let chapterID: Int64?
    }

    static func date(_ millis: Millis) -> Date {
        Date(timeIntervalSince1970: Double(millis) / 1000)
    }

    private static func newestFirst(_ lhs: ChapterRecord, _ rhs: ChapterRecord) -> Bool {
        lhs.sourceOrder < rhs.sourceOrder
    }

    private static func newestRow(_ lhs: RecentItem, _ rhs: RecentItem) -> Bool {
        lhs.date > rhs.date
    }

    /// Day headers: Today, Yesterday, the weekday within the last week, then the date.
    static func title(for day: Date, calendar: Calendar = .current, now: Date = Date()) -> String {
        if calendar.isDate(day, inSameDayAs: now) {
            return "Today"
        }
        if let yesterday = calendar.date(byAdding: .day, value: -1, to: now),
           calendar.isDate(day, inSameDayAs: yesterday) {
            return "Yesterday"
        }
        var style = Date.FormatStyle(date: .omitted, time: .omitted)
        style.calendar = calendar
        style.timeZone = calendar.timeZone
        let days = calendar.dateComponents(
            [.day],
            from: calendar.startOfDay(for: day),
            to: calendar.startOfDay(for: now)
        ).day ?? .max
        if (0 ..< 7).contains(days) {
            return day.formatted(style.weekday(.wide))
        }
        let sameYear = calendar.component(.year, from: day) == calendar.component(.year, from: now)
        let date = style.weekday(.wide).month(.wide).day()
        return day.formatted(sameYear ? date : date.year())
    }

    /// J2K's `timeSpanFromNow`: "5 minutes ago", "Yesterday".
    static func timeSpan(_ millis: Millis, now: Date = Date()) -> String {
        guard millis > 0 else { return "" }
        let formatter = RelativeDateTimeFormatter()
        formatter.unitsStyle = .full
        formatter.dateTimeStyle = .named
        return formatter.localizedString(for: date(millis), relativeTo: now)
    }

    /// The chapter number for "Last read chapter 11", or the name when it has no number.
    static func lastReadText(_ chapter: ChapterRecord) -> String {
        guard chapter.chapterNumber > 0 else { return "Last read: \(chapter.name)" }
        let number = chapter.chapterNumber.formatted(.number.precision(.fractionLength(0 ... 2)))
        return "Last read chapter \(number)"
    }

    /// The row's text under the chapter name (J2K's `RecentMangaHolder.updateBody`).
    /// `showUpdatedTime` is J2K's "show updated time" for new chapters.
    static func body(_ item: RecentItem, expanded: Bool, showUpdatedTime: Bool = true, now: Date = Date()) -> String {
        var lines: [String] = []
        switch item.kind {
        case .added:
            lines.append("Added \(timeSpan(item.manga.dateAdded, now: now))")
        case .update:
            if let chapter = item.chapter, showUpdatedTime {
                lines.append("Fetched \(timeSpan(chapter.dateFetch, now: now))")
            }
            if !expanded, !item.extra.isEmpty {
                lines.append("and \(item.extra.count) more")
            }
        case .read:
            let read = "Read \(timeSpan(item.lastRead ?? 0, now: now))"
            if let finished = item.lastReadChapter {
                lines.append(expanded ? lastReadText(finished) : "\(read) · \(lastReadText(finished))")
            } else if let chapter = item.chapter, !chapter.read, chapter.pagesLeft > 0 {
                lines.append("\(read) · \(chapter.pagesLeft) \(chapter.pagesLeft == 1 ? "page" : "pages") left")
            } else {
                lines.append(read)
            }
        }
        return lines.joined(separator: "\n")
    }
}
