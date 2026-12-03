import Foundation
import MangaData

/// Which chapters count as read for the Arena (backend/README.md, "v5"): finished, with a
/// history entry, read for at least 15 seconds. Opening a chapter or scrolling a page creates
/// history, so history alone is not enough.
enum ReadRule {
    static let minimumMillis: Millis = 15000

    static func qualifies(_ entry: ReadChapterEntry) -> Bool {
        entry.read && entry.lastRead > 0 && entry.timeRead >= minimumMillis
    }
}

/// One of my reads as the server has it.
struct ServerRead: Codable, Equatable, Sendable {
    var clientID: String
    var readAt: Date?

    enum CodingKeys: String, CodingKey {
        case clientID = "client_id"
        case readAt = "read_at"
    }
}

/// What an upload pass changes beyond the new reads: server rows that no longer qualify go,
/// qualifying reads the server is missing (finished after the cursor passed them) come back.
enum ReadReconcile {
    struct Diff: Equatable {
        /// Client IDs to delete from the server.
        var stale: [String]
        /// Qualifying reads at or after the Arena start that the server doesn't have.
        var missing: [ReadChapterEntry]
    }

    /// `entries` is the whole local history (any read flag, any time). `start` is when the
    /// player joined (nil: nothing is re-sent). With no local history at all nothing is deleted:
    /// that is a fresh install signed in to an old player, not a player who unread everything.
    static func diff(entries: [ReadChapterEntry], server: [ServerRead], start: Millis?) -> Diff {
        var qualifying: [String: ReadChapterEntry] = [:]
        for entry in entries where ReadRule.qualifies(entry) {
            qualifying[clientID(entry)] = entry
        }
        let onServer = Set(server.map(\.clientID))
        let stale = entries.isEmpty ? [] : onServer.filter { qualifying[$0] == nil }.sorted()
        let missing = start.map { start in
            qualifying.filter { !onServer.contains($0.key) && $0.value.lastRead >= start }
                .values
                .sorted { $0.lastRead < $1.lastRead }
        } ?? []
        return Diff(stale: stale, missing: missing)
    }

    static func clientID(_ entry: ReadChapterEntry) -> String {
        FriendsHash.clientID(sourceID: entry.sourceID, mangaURL: entry.mangaURL, chapterURL: entry.chapterURL)
    }
}

/// The v5 requests (backend/README.md): reconciling my reads, library stats and a player's feed.
/// Separate from `FriendsService` so older fakes don't need them.
protocol ArenaExtrasService: Sendable {
    /// Every read of mine on the server (client ID and time), all pages.
    func ownReads() async throws -> [ServerRead]
    /// Deletes my reads with these client IDs (in chunks).
    func deleteReads(clientIDs: [String]) async throws
    /// Upserts my library stats.
    func saveStats(_ stats: LibraryStatsPayload) async throws
    /// The library stats of these players (those who published any).
    func stats(users: [String]) async throws -> [ProfileStatsRow]
    /// One player's counted reads, newest first, older than `before` when given.
    func playerFeed(user: String, before: Date?, limit: Int) async throws -> [FeedRow]
}

extension FriendsClient: ArenaExtrasService {
    static let readsPage = 1000
    static let deleteChunk = 100

    func ownReads() async throws -> [ServerRead] {
        let me = try await validSession().userID
        var all: [ServerRead] = []
        while true {
            let data = try await authorized("/rest/v1/reads", query: [
                URLQueryItem(name: "select", value: "client_id,read_at"),
                URLQueryItem(name: "user_id", value: "eq.\(me)"),
                URLQueryItem(name: "order", value: "client_id"),
                URLQueryItem(name: "limit", value: "\(Self.readsPage)"),
                URLQueryItem(name: "offset", value: "\(all.count)"),
            ])
            let page = try decode([ServerRead].self, data)
            all += page
            if page.count < Self.readsPage {
                return all
            }
        }
    }

    func deleteReads(clientIDs: [String]) async throws {
        guard !clientIDs.isEmpty else { return }
        let me = try await validSession().userID
        for chunk in ReadUploadBuilder.batches(clientIDs, size: Self.deleteChunk) {
            _ = try await authorized("/rest/v1/reads", query: [
                URLQueryItem(name: "user_id", value: "eq.\(me)"),
                URLQueryItem(name: "client_id", value: "in.(\(chunk.joined(separator: ",")))"),
            ], method: "DELETE")
        }
    }

    func saveStats(_ stats: LibraryStatsPayload) async throws {
        let me = try await validSession().userID
        let encoded = try FriendsJSON.encoder().encode(stats)
        let object = try JSONSerialization.jsonObject(with: encoded)
        let body: [String: Any] = [
            "user_id": me,
            "stats": object,
            "updated_at": FriendsJSON.formatDate(Date()),
        ]
        _ = try await authorized(
            "/rest/v1/profile_stats",
            method: "POST",
            body: JSONSerialization.data(withJSONObject: body),
            headers: ["Prefer": "resolution=merge-duplicates,return=minimal"]
        )
    }

    func stats(users: [String]) async throws -> [ProfileStatsRow] {
        guard !users.isEmpty else { return [] }
        let data = try await authorized("/rest/v1/profile_stats", query: [
            URLQueryItem(name: "select", value: "user_id,stats,updated_at"),
            URLQueryItem(name: "user_id", value: "in.(\(users.joined(separator: ",")))"),
        ])
        return try decode([ProfileStatsRow].self, data)
    }

    func playerFeed(user: String, before: Date?, limit: Int) async throws -> [FeedRow] {
        let arguments: [String: Any] = [
            "p_user": user,
            "p_before": before.map(FriendsJSON.formatDate) ?? NSNull(),
            "p_limit": limit,
        ]
        let data = try await authorized(
            "/rest/v1/rpc/player_feed",
            method: "POST",
            body: JSONSerialization.data(withJSONObject: arguments)
        )
        return try decode([FeedRow].self, data)
    }
}
