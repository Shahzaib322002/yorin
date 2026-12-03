import Foundation

/// The v6 requests (backend/README.md, "v6 — Social Arena"). Separate from `FriendsService` so
/// older fakes don't need them.
protocol ArenaSocialService: Sendable {
    /// Reactions to reads with these client IDs (filter by owner on the caller's side).
    func reactions(clientIDs: [String]) async throws -> [FeedReaction]
    /// Sets (or replaces) my reaction to a read.
    func react(to read: ReadRef, emoji: String) async throws
    func removeReaction(from read: ReadRef) async throws
    func comments(clientIDs: [String]) async throws -> [FeedComment]
    func comment(on read: ReadRef, body: String) async throws -> FeedComment?
    func deleteComment(id: String) async throws
    /// Others' reactions and comments on my reads newer than `since` (an `AlertStamp`), oldest
    /// first, each with the server's `created_at` text.
    func newReactions(since: String) async throws -> [FeedReaction]
    func newComments(since: String) async throws -> [FeedComment]
    func races() async throws -> [RaceRow]
    func bets() async throws -> [Bet]
    func placeBet(challenge: Int, stake: Int) async throws -> Bet?
}

extension FriendsClient: ArenaSocialService {
    /// Client IDs per `in.(…)` filter, keeping URLs short.
    static let socialChunk = 100
    static let alertLimit = 50

    func reactions(clientIDs: [String]) async throws -> [FeedReaction] {
        var all: [FeedReaction] = []
        for chunk in ReadUploadBuilder.batches(Array(Set(clientIDs)).sorted(), size: Self.socialChunk) {
            let data = try await authorized("/rest/v1/feed_reactions", query: [
                URLQueryItem(name: "select", value: "owner_id,client_id,reactor_id,emoji,created_at"),
                URLQueryItem(name: "client_id", value: "in.(\(chunk.joined(separator: ",")))"),
            ])
            all += try decode([FeedReaction].self, data)
        }
        return all
    }

    func react(to read: ReadRef, emoji: String) async throws {
        let me = try await validSession().userID
        let body: [String: Any] = [
            "owner_id": read.owner, "client_id": read.clientID, "reactor_id": me, "emoji": emoji,
        ]
        _ = try await authorized(
            "/rest/v1/feed_reactions",
            query: [URLQueryItem(name: "on_conflict", value: "owner_id,client_id,reactor_id")],
            method: "POST",
            body: JSONSerialization.data(withJSONObject: body),
            headers: ["Prefer": "resolution=merge-duplicates,return=minimal"]
        )
    }

    func removeReaction(from read: ReadRef) async throws {
        let me = try await validSession().userID
        _ = try await authorized("/rest/v1/feed_reactions", query: [
            URLQueryItem(name: "owner_id", value: "eq.\(read.owner)"),
            URLQueryItem(name: "client_id", value: "eq.\(read.clientID)"),
            URLQueryItem(name: "reactor_id", value: "eq.\(me)"),
        ], method: "DELETE")
    }

    func comments(clientIDs: [String]) async throws -> [FeedComment] {
        var all: [FeedComment] = []
        for chunk in ReadUploadBuilder.batches(Array(Set(clientIDs)).sorted(), size: Self.socialChunk) {
            let data = try await authorized("/rest/v1/feed_comments", query: [
                URLQueryItem(name: "select", value: "id,owner_id,client_id,author_id,body,created_at"),
                URLQueryItem(name: "client_id", value: "in.(\(chunk.joined(separator: ",")))"),
                URLQueryItem(name: "order", value: "created_at"),
            ])
            all += try decode([FeedComment].self, data)
        }
        return all
    }

    func comment(on read: ReadRef, body: String) async throws -> FeedComment? {
        guard let text = FeedComment.validBody(body) else { return nil }
        let me = try await validSession().userID
        let object: [String: Any] = [
            "owner_id": read.owner, "client_id": read.clientID, "author_id": me, "body": text,
        ]
        let data = try await authorized(
            "/rest/v1/feed_comments",
            method: "POST",
            body: JSONSerialization.data(withJSONObject: object),
            headers: ["Prefer": "return=representation"]
        )
        return try decode([FeedComment].self, data).first
    }

    func deleteComment(id: String) async throws {
        let me = try await validSession().userID
        _ = try await authorized("/rest/v1/feed_comments", query: [
            URLQueryItem(name: "id", value: "eq.\(id)"),
            URLQueryItem(name: "author_id", value: "eq.\(me)"),
        ], method: "DELETE")
    }

    func newReactions(since: String) async throws -> [FeedReaction] {
        let me = try await validSession().userID
        let data = try await authorized("/rest/v1/feed_reactions", query: [
            URLQueryItem(
                name: "select",
                value: "owner_id,client_id,reactor_id,emoji,created_at,reads(series_title,chapter_number,chapter_name)"
            ),
            URLQueryItem(name: "owner_id", value: "eq.\(me)"),
            URLQueryItem(name: "reactor_id", value: "neq.\(me)"),
            URLQueryItem(name: "created_at", value: AlertStamp.filter(since)),
            URLQueryItem(name: "order", value: "created_at"),
            URLQueryItem(name: "limit", value: "\(Self.alertLimit)"),
        ])
        var rows = try decode([FeedReaction].self, data)
        let stamps = Self.stamps(data)
        for index in rows.indices where index < stamps.count {
            rows[index].createdAtText = stamps[index]
        }
        return rows
    }

    func newComments(since: String) async throws -> [FeedComment] {
        let me = try await validSession().userID
        let data = try await authorized("/rest/v1/feed_comments", query: [
            URLQueryItem(
                name: "select",
                value: "id,owner_id,client_id,author_id,body,created_at,reads(series_title,chapter_number,chapter_name)"
            ),
            URLQueryItem(name: "owner_id", value: "eq.\(me)"),
            URLQueryItem(name: "author_id", value: "neq.\(me)"),
            URLQueryItem(name: "created_at", value: AlertStamp.filter(since)),
            URLQueryItem(name: "order", value: "created_at"),
            URLQueryItem(name: "limit", value: "\(Self.alertLimit)"),
        ])
        var rows = try decode([FeedComment].self, data)
        let stamps = Self.stamps(data)
        for index in rows.indices where index < stamps.count {
            rows[index].createdAtText = stamps[index]
        }
        return rows
    }

    /// Each row's `created_at` exactly as the server wrote it (microseconds and all), by position.
    static func stamps(_ data: Data) -> [String?] {
        let rows = (try? JSONSerialization.jsonObject(with: data)) as? [[String: Any]] ?? []
        return rows.map { $0["created_at"] as? String }
    }

    func races() async throws -> [RaceRow] {
        let data = try await authorized("/rest/v1/rpc/arena_races", method: "POST", body: Data("{}".utf8))
        return try decode([RaceRow].self, data)
    }

    func bets() async throws -> [Bet] {
        let data = try await authorized("/rest/v1/bets", query: [
            URLQueryItem(name: "select", value: "user_id,challenge_id,stake,created_at"),
            URLQueryItem(name: "order", value: "created_at"),
        ])
        return try decode([Bet].self, data)
    }

    func placeBet(challenge: Int, stake: Int) async throws -> Bet? {
        let me = try await validSession().userID
        let object: [String: Any] = ["user_id": me, "challenge_id": challenge, "stake": stake]
        let data = try await authorized(
            "/rest/v1/bets",
            method: "POST",
            body: JSONSerialization.data(withJSONObject: object),
            headers: ["Prefer": "return=representation"]
        )
        return try decode([Bet].self, data).first
    }
}
