import Foundation
import MangaData

/// What has been uploaded for one player: the newest history time sent. Everyone starts at 0
/// in the Arena, so the cursor starts when the player joined and nothing older is ever sent.
struct ReadUploadState: Codable, Equatable, Sendable {
    var cursor: Millis = 0
    /// v1's 400-day backfill was done (kept only to read old files).
    var backfilled = false
    /// The cursor was moved to the Arena start (registration, or the first launch of v2).
    var arena = false

    init(cursor: Millis = 0, backfilled: Bool = false, arena: Bool = false) {
        self.cursor = cursor
        self.backfilled = backfilled
        self.arena = arena
    }

    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        cursor = try container.decodeIfPresent(Millis.self, forKey: .cursor) ?? 0
        backfilled = try container.decodeIfPresent(Bool.self, forKey: .backfilled) ?? false
        arena = try container.decodeIfPresent(Bool.self, forKey: .arena) ?? false
    }
}

/// Turns local history into `reads` rows (backend/README.md, "Uploading reads").
enum ReadUploadBuilder {
    static let batchSize = 500
    static let maxGenres = 12
    static let maxDuration = 86400

    /// The row for a chapter read at its history time, or nil unless it qualifies (`ReadRule`):
    /// chapters marked read without reading them (a restored backup, "mark all as read") and
    /// chapters only opened or skimmed don't count.
    static func row(_ entry: ReadChapterEntry, fallbackSourceName: String? = nil) -> ReadRow? {
        guard ReadRule.qualifies(entry) else { return nil }
        return ReadRow(
            clientID: FriendsHash.clientID(
                sourceID: entry.sourceID,
                mangaURL: entry.mangaURL,
                chapterURL: entry.chapterURL
            ),
            readAt: Date(timeIntervalSince1970: Double(entry.lastRead) / 1000),
            seriesKey: FriendsHash.seriesKey(sourceID: entry.sourceID, mangaURL: entry.mangaURL),
            seriesTitle: entry.mangaTitle,
            coverURL: cover(entry.thumbnailURL),
            sourceName: entry.sourceName ?? fallbackSourceName,
            chapterName: entry.chapterName,
            chapterNumber: entry.chapterNumber < 0 ? nil : entry.chapterNumber,
            genres: genres(entry.genre),
            durationS: duration(millis: entry.timeRead)
        )
    }

    /// Comma-separated genres, trimmed, without empty ones, at most 12 (or `limit`; nil: all).
    static func genres(_ raw: String?, limit: Int? = maxGenres) -> [String] {
        let all = (raw ?? "").split(separator: ",")
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        return Array(all.prefix(limit ?? all.count))
    }

    /// Only web covers; local files and data URLs mean nothing to the other phone.
    static func cover(_ url: String?) -> String? {
        guard let url, let scheme = URL(string: url)?.scheme?.lowercased(), scheme == "http" || scheme == "https"
        else { return nil }
        return url
    }

    static func duration(millis: Millis) -> Int {
        Int(min(max(millis / 1000, 0), Millis(maxDuration)))
    }

    static func batches<Element>(_ items: [Element], size: Int = batchSize) -> [[Element]] {
        stride(from: 0, to: items.count, by: max(size, 1)).map { Array(items[$0 ..< min($0 + size, items.count)]) }
    }

    /// The distinct series of the rows, for publishing their covers.
    static func coverSeries(_ entries: [ReadChapterEntry], rows: [ReadRow]) -> [CoverSeries] {
        let keys = Set(rows.map(\.seriesKey))
        var seen = Set<String>()
        return entries.compactMap { entry in
            let key = FriendsHash.seriesKey(sourceID: entry.sourceID, mangaURL: entry.mangaURL)
            guard keys.contains(key), seen.insert(key).inserted else { return nil }
            return CoverSeries(
                key: key,
                sourceID: entry.sourceID,
                mangaURL: entry.mangaURL,
                thumbnailURL: entry.thumbnailURL
            )
        }
    }

    /// The rows with their published cover URLs; the rest keep the original.
    static func withCovers(_ rows: [ReadRow], _ published: [String: String]) -> [ReadRow] {
        rows.map { row in
            var row = row
            row.coverURL = published[row.seriesKey] ?? row.coverURL
            return row
        }
    }

    static func millis(_ date: Date) -> Millis {
        Millis((date.timeIntervalSince1970 * 1000).rounded(.down))
    }

    /// Moves a state that predates the Arena to its start: `start` is when the player joined
    /// (registration), or now when that isn't known. A v1 install that already backfilled keeps
    /// nothing older than that; the server ignores pre-join reads anyway.
    static func started(_ state: ReadUploadState, at start: Date) -> ReadUploadState {
        guard !state.arena else { return state }
        var next = state
        next.cursor = max(state.cursor, millis(start))
        next.arena = true
        return next
    }

    /// The rows to send for `entries` (history at or after the cursor, so the newest is re-sent,
    /// which is idempotent) and the state to keep once they are all sent.
    static func plan(
        _ entries: [ReadChapterEntry],
        state: ReadUploadState,
        fallbackSourceName: String? = nil
    ) -> (rows: [ReadRow], state: ReadUploadState) {
        var next = state
        var rows: [ReadRow] = []
        for entry in entries where entry.lastRead >= state.cursor {
            guard let row = row(entry, fallbackSourceName: fallbackSourceName) else { continue }
            rows.append(row)
            next.cursor = max(next.cursor, entry.lastRead)
        }
        return (rows, next)
    }
}

/// Sends new reads in the background, one run at a time, and remembers what was sent.
actor ReadUploader {
    static let shared = ReadUploader()

    private var running = false
    private let directory: URL

    init(directory: URL? = nil) {
        self.directory = directory ?? FileManager.default
            .urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("FriendsLeague", isDirectory: true)
    }

    /// Uploads what is new since the last run and, when the service can, reconciles with the
    /// server: my rows that no longer qualify are deleted and qualifying reads it lacks are sent.
    /// `start` is when the player joined the Arena (nil when unknown: now). Returns what changed,
    /// or nil when a run was already going.
    @discardableResult
    func sync(
        database: AppDatabase,
        service: any FriendsService,
        userID: String,
        localSourceName: String?,
        start: Date?,
        now: Date = Date(),
        covers: CoverLookup? = nil
    ) async throws -> ReadSyncResult? {
        guard !running else { return nil }
        running = true
        defer { running = false }
        let state = ReadUploadBuilder.started(load(userID), at: start ?? now)
        // The whole history: reconciling needs it, and the plan only takes what's past the cursor.
        let entries = try await database.readChapterLog(since: 0)
        let plan = ReadUploadBuilder.plan(entries, state: state, fallbackSourceName: localSourceName)
        var rows = plan.rows
        var stale: [String] = []
        if let extras = service as? any ArenaExtrasService {
            let diff = try await ReadReconcile.diff(
                entries: entries,
                server: extras.ownReads(),
                start: start.map(ReadUploadBuilder.millis)
            )
            let planned = Set(rows.map(\.clientID))
            rows += diff.missing
                .compactMap { ReadUploadBuilder.row($0, fallbackSourceName: localSourceName) }
                .filter { !planned.contains($0.clientID) }
            stale = diff.stale
        }
        if let covers, !rows.isEmpty {
            let published = await covers(ReadUploadBuilder.coverSeries(entries, rows: rows))
            rows = ReadUploadBuilder.withCovers(rows, published)
        }
        for batch in ReadUploadBuilder.batches(rows) {
            try await service.uploadReads(batch)
        }
        if let extras = service as? any ArenaExtrasService, !stale.isEmpty {
            try await extras.deleteReads(clientIDs: stale)
        }
        save(plan.state, userID)
        return ReadSyncResult(sent: rows.count, deleted: stale.count)
    }

    /// A new player starts at 0: only reads from now on are sent.
    func begin(userID: String, at start: Date) {
        save(ReadUploadBuilder.started(ReadUploadState(), at: start), userID)
    }

    /// Forgets what was sent (resetting the player).
    func reset(userID: String) {
        try? FileManager.default.removeItem(at: file(userID))
    }

    func state(userID: String) -> ReadUploadState {
        load(userID)
    }

    private func file(_ userID: String) -> URL {
        directory.appendingPathComponent("upload-\(userID).json")
    }

    private func load(_ userID: String) -> ReadUploadState {
        guard let data = try? Data(contentsOf: file(userID)),
              let state = try? JSONDecoder().decode(ReadUploadState.self, from: data) else { return ReadUploadState() }
        return state
    }

    private func save(_ state: ReadUploadState, _ userID: String) {
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        if let data = try? JSONEncoder().encode(state) {
            try? data.write(to: file(userID), options: .atomic)
        }
    }
}

/// What one upload run changed on the server.
struct ReadSyncResult: Equatable, Sendable {
    var sent = 0
    var deleted = 0

    var changed: Bool {
        sent > 0 || deleted > 0
    }
}

/// A series in an upload, for publishing its cover.
struct CoverSeries: Equatable, Sendable {
    var key: String
    var sourceID: Int64
    var mangaURL: String
    var thumbnailURL: String?
}

/// Publishes the covers of these series; returns the public URL per series key.
typealias CoverLookup = @Sendable ([CoverSeries]) async -> [String: String]
