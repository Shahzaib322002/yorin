import Foundation
import MangaCore
import MangaData
import Observation

/// A series as personal data names it: its source and URL (`source \n url`, as sync keys manga),
/// which mean the same on every device where row IDs don't.
struct SeriesKey: Hashable, Codable, Sendable, RawRepresentable {
    let rawValue: String

    init(rawValue: String) {
        self.rawValue = rawValue
    }

    init(source: Int64, url: String) {
        rawValue = SyncExtras.coverKey(source: source, url: url)
    }

    init(_ manga: MangaRecord) {
        self.init(source: manga.source, url: manga.url)
    }

    var source: Int64? {
        SyncExtras.mangaKey(rawValue)?.source
    }

    var url: String? {
        SyncExtras.mangaKey(rawValue)?.url
    }
}

/// The reader's own view of a series: a 1–10 score and a short private note.
struct PersonalRating: Codable, Equatable, Sendable {
    static let scores = Array(1 ... 10)
    static let noteLimit = 500

    var score: Int?
    var note = ""

    var isEmpty: Bool {
        score == nil && note.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }
}

/// A page saved while reading, with an optional note. Chapters are named by URL, as sync does.
struct PageBookmark: Codable, Hashable, Identifiable, Sendable {
    var id = UUID()
    var series: SeriesKey
    var chapterURL: String
    var chapterName: String
    /// 0-based, as the reader counts pages.
    var page: Int
    var note = ""
    var created: Millis
}

/// A user-named, ordered list of series ("Top 10 isekai").
struct TopList: Codable, Hashable, Identifiable, Sendable {
    var id = UUID()
    var name: String
    var series: [SeriesKey] = []
}

/// Ratings, notes, page bookmarks, the binge queue and top lists. Kept as JSON in the defaults
/// like smart categories, keyed by series key, so sync carries them with the other settings.
@MainActor
@Observable
final class PersonalStore {
    static let shared = PersonalStore()

    enum Keys {
        static let ratings = "personal_ratings"
        static let queue = "personal_binge_queue"
        static let lists = "personal_top_lists"
        static let bookmarks = "personal_page_bookmarks"
        /// Chapters a day per queued series: a JSON object from series key to count, beside the queue
        /// so an older app keeps its queue (`contracts/fixtures/reading-plan/README.md`).
        static let dailyCounts = "personal_binge_daily_counts"
        static let all = [ratings, queue, lists, bookmarks, dailyCounts]
    }

    @ObservationIgnored private let defaults: UserDefaults

    private(set) var ratings: [String: PersonalRating] = [:]
    private(set) var queue: [SeriesKey] = []
    private(set) var lists: [TopList] = []
    private(set) var bookmarks: [PageBookmark] = []
    /// Series key to chapters a day (1...20); a series without an entry isn't in today's plan.
    private(set) var dailyCounts: [String: Int] = [:]

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        load()
    }

    // MARK: Ratings

    func rating(_ series: SeriesKey) -> PersonalRating {
        ratings[series.rawValue] ?? PersonalRating()
    }

    func setRating(_ rating: PersonalRating, for series: SeriesKey) {
        var updated = ratings
        var rating = rating
        rating.note = String(rating.note.prefix(PersonalRating.noteLimit))
        updated[series.rawValue] = rating.isEmpty ? nil : rating
        ratings = updated
        save(updated, Keys.ratings)
    }

    /// Scores by library row ID, for sorting the library.
    func scores(for items: [LibraryManga]) -> [Int64: Int] {
        guard !ratings.isEmpty else { return [:] }
        var result: [Int64: Int] = [:]
        for item in items {
            if let score = ratings[SeriesKey(item.manga).rawValue]?.score {
                result[item.id] = score
            }
        }
        return result
    }

    // MARK: Binge queue

    func isQueued(_ series: SeriesKey) -> Bool {
        queue.contains(series)
    }

    func toggleQueued(_ series: SeriesKey) {
        setQueue(isQueued(series) ? BingeQueueLogic.removing(series, from: queue)
            : BingeQueueLogic.adding(series, to: queue))
    }

    func removeFromQueue(_ series: SeriesKey) {
        setQueue(BingeQueueLogic.removing(series, from: queue))
    }

    func moveQueue(from source: IndexSet, to destination: Int) {
        setQueue(BingeQueueLogic.moving(queue, from: source, to: destination))
    }

    private func setQueue(_ updated: [SeriesKey]) {
        queue = updated
        save(updated, Keys.queue)
        // A series that leaves the queue takes its count with it.
        let kept = dailyCounts.filter { entry in updated.contains { $0.rawValue == entry.key } }
        if kept != dailyCounts {
            setDailyCounts(kept)
        }
    }

    // MARK: Chapters a day

    /// The series' count as the plan reads it; nil when it isn't in today's plan.
    func dailyCount(_ series: SeriesKey) -> Int? {
        ReadingPlan.dailyCount(dailyCounts[series.rawValue])
    }

    /// Sets (1...20) or clears (nil) the series' count; only queued series have one.
    func setDailyCount(_ count: Int?, for series: SeriesKey) {
        var updated = dailyCounts
        if isQueued(series), let count = ReadingPlan.dailyCount(count) {
            updated[series.rawValue] = count
        } else {
            updated[series.rawValue] = nil
        }
        setDailyCounts(updated)
    }

    private func setDailyCounts(_ updated: [String: Int]) {
        dailyCounts = updated
        // Keys are written sorted.
        save(updated, Keys.dailyCounts)
    }

    /// The queue as a backup holds it (7704).
    func backupQueue() -> [BackupQueueEntry] {
        queue.compactMap { key in
            guard let source = key.source, let url = key.url else { return nil }
            return BackupQueueEntry(source: source, url: url, dailyCount: dailyCount(key) ?? 0)
        }
    }

    /// A restore keeps the union of both queues; a count fills in only where this device has none.
    func mergeBackupQueue(_ incoming: [BackupQueueEntry]) {
        guard !incoming.isEmpty else { return }
        let merged = BackupQueueEntry.merged(local: backupQueue(), backup: incoming)
        let keys = merged.map { SeriesKey(source: $0.source, url: $0.url) }
        queue = keys
        save(keys, Keys.queue)
        var counts: [String: Int] = [:]
        for (key, entry) in zip(keys, merged) {
            counts[key.rawValue] = ReadingPlan.dailyCount(entry.dailyCount)
        }
        setDailyCounts(counts)
    }

    // MARK: Top lists

    func list(id: UUID) -> TopList? {
        lists.first { $0.id == id }
    }

    /// Adds `list`, or replaces the one with its ID.
    func saveList(_ list: TopList) {
        var updated = lists
        if let index = updated.firstIndex(where: { $0.id == list.id }) {
            updated[index] = list
        } else {
            updated.append(list)
        }
        setLists(updated)
    }

    func deleteLists(at offsets: IndexSet) {
        var updated = lists
        updated.remove(atOffsets: offsets)
        setLists(updated)
    }

    func moveLists(from source: IndexSet, to destination: Int) {
        var updated = lists
        updated.move(fromOffsets: source, toOffset: destination)
        setLists(updated)
    }

    func toggle(_ series: SeriesKey, in listID: UUID) {
        guard var list = list(id: listID) else { return }
        list.series = list.series.contains(series) ? BingeQueueLogic.removing(series, from: list.series)
            : BingeQueueLogic.adding(series, to: list.series)
        saveList(list)
    }

    private func setLists(_ updated: [TopList]) {
        lists = updated
        save(updated, Keys.lists)
    }

    // MARK: Page bookmarks

    func bookmarks(for series: SeriesKey) -> [PageBookmark] {
        bookmarks.filter { $0.series == series }
    }

    func addBookmark(_ bookmark: PageBookmark) {
        // One bookmark per page: saving again updates the note.
        var updated = bookmarks.filter {
            !($0.series == bookmark.series && $0.chapterURL == bookmark.chapterURL && $0.page == bookmark.page)
        }
        updated.append(bookmark)
        setBookmarks(updated)
    }

    func removeBookmark(id: UUID) {
        setBookmarks(bookmarks.filter { $0.id != id })
    }

    func isBookmarked(series: SeriesKey, chapterURL: String, page: Int) -> Bool {
        bookmarks.contains { $0.series == series && $0.chapterURL == chapterURL && $0.page == page }
    }

    private func setBookmarks(_ updated: [PageBookmark]) {
        bookmarks = updated
        save(updated, Keys.bookmarks)
    }

    // MARK: Storage

    /// Picks up values another device synced into the defaults.
    func reload() {
        load()
    }

    private func load() {
        let ratings: [String: PersonalRating] = Self.decode(defaults.string(forKey: Keys.ratings)) ?? [:]
        let queue: [SeriesKey] = Self.decode(defaults.string(forKey: Keys.queue)) ?? []
        let lists: [TopList] = Self.decode(defaults.string(forKey: Keys.lists)) ?? []
        let bookmarks: [PageBookmark] = Self.decode(defaults.string(forKey: Keys.bookmarks)) ?? []
        let counts: [String: Int] = Self.decode(defaults.string(forKey: Keys.dailyCounts)) ?? [:]
        if counts != dailyCounts {
            dailyCounts = counts
        }
        if ratings != self.ratings {
            self.ratings = ratings
        }
        if queue != self.queue {
            self.queue = queue
        }
        if lists != self.lists {
            self.lists = lists
        }
        if bookmarks != self.bookmarks {
            self.bookmarks = bookmarks
        }
    }

    nonisolated static func decode<Value: Decodable>(_ json: String?) -> Value? {
        guard let data = json?.data(using: .utf8) else { return nil }
        return try? JSONDecoder().decode(Value.self, from: data)
    }

    nonisolated static func encode(_ value: some Encodable) -> String? {
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        return (try? encoder.encode(value)).flatMap { String(data: $0, encoding: .utf8) }
    }

    /// Strings, as sync carries settings by type.
    private func save(_ value: some Encodable, _ key: String) {
        defaults.set(Self.encode(value), forKey: key)
    }
}

/// The binge queue's order: series in the order the reader put them, each once.
enum BingeQueueLogic {
    static func adding<Key: Equatable>(_ key: Key, to queue: [Key]) -> [Key] {
        queue.contains(key) ? queue : queue + [key]
    }

    static func removing<Key: Equatable>(_ key: Key, from queue: [Key]) -> [Key] {
        queue.filter { $0 != key }
    }

    static func moving<Key>(_ queue: [Key], from source: IndexSet, to destination: Int) -> [Key] {
        var moved = queue
        moved.move(fromOffsets: source, toOffset: destination)
        return moved
    }

    /// The series to offer after finishing `current`: the first one after it in the queue with
    /// chapters left, wrapping around to the start; the first with chapters left when `current`
    /// isn't queued. Never `current` itself.
    static func next<Key: Equatable>(after current: Key, in queue: [Key], hasChaptersLeft: (Key) -> Bool) -> Key? {
        let start = queue.firstIndex(of: current).map { $0 + 1 } ?? 0
        let ordered = queue[start...] + queue[..<start]
        return ordered.first { $0 != current && hasChaptersLeft($0) }
    }
}
