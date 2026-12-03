import Foundation

/// The v7 requests (backend/README.md, "v7 — Shiori Cards"). Separate from `FriendsService`
/// so older fakes don't need them.
protocol CardService: Sendable {
    /// Uploads the cropped art and returns its path inside `card-art` ("<uid>/<uuid>.jpg").
    func uploadCardArt(jpeg: Data) async throws -> String
    func pullCard(_ request: CardPullRequest) async throws -> CardPullResult
    /// Starts the custom frame when the server could not (frame_job "client").
    func startCardFrame(cardID: String) async throws
    /// One card, for polling its frame.
    func card(id: String) async throws -> ShioriCard?
    /// Everyone's cards (RLS: the Arena's), newest first; one owner's with `owner`.
    func cards(owner: String?, limit: Int) async throws -> [ShioriCard]
    /// R+ pulls for the Arena feed, newest first.
    func cardFeed(limit: Int) async throws -> [ShioriCard]
    func setFavorite(cardID: String, _ favorite: Bool) async throws
    func deleteCard(_ card: ShioriCard) async throws
    /// An object of a private card bucket (`card-art` or `card-frames`).
    func cardImage(bucket: String, path: String) async throws -> Data
    /// Uploads the owner's rendered card to `card-renders/<uid>/<card id>.png` (replacing the
    /// previous one) and records it on the card; returns the render path.
    func uploadCardRender(cardID: String, png: Data) async throws -> String
    /// Valid pulls on `day` ("yyyy-MM-dd" in the Arena's zone).
    func pullsToday(user: String, day: String) async throws -> Int
}

enum CardBucket {
    static let art = "card-art"
    static let frames = "card-frames"
    static let renders = "card-renders"
}

extension FriendsClient: CardService {
    /// Judging (and the custom frame's start) can take a while.
    static let pullTimeout: TimeInterval = 120

    func uploadCardArt(jpeg: Data) async throws -> String {
        let user = try await validSession().userID.lowercased()
        let path = "\(user)/\(UUID().uuidString.lowercased()).jpg"
        _ = try await authorized(
            "/storage/v1/object/\(CardBucket.art)/\(path)",
            method: "POST",
            body: jpeg,
            headers: ["Content-Type": "image/jpeg"]
        )
        return path
    }

    func pullCard(_ request: CardPullRequest) async throws -> CardPullResult {
        let data: Data
        do {
            data = try await authorized(
                "/functions/v1/pull-card",
                method: "POST",
                body: JSONEncoder().encode(request),
                timeout: Self.pullTimeout
            )
        } catch let FriendsError.http(status, message, code) {
            throw Self.pullError(status: status, message: message, code: code)
        }
        let response = try decode(CardPullResponse.self, data)
        let pulls = response.pullsToday ?? 0
        guard response.valid, let card = response.card else {
            return .invalid(reason: response.reason ?? "That doesn't look like a panel.", pullsToday: pulls)
        }
        return .card(card, pullsToday: pulls, startFrame: response.frameJob == "client")
    }

    /// 429 `daily_limit` (or no code) → the daily limit; 502 → the judge is down; anything else (another 429
    /// such as `global_limit`, or 403 `league_private`) as the server put it.
    nonisolated static func pullError(status: Int, message: String, code: String? = nil) -> CardPullError {
        switch status {
        case 429 where code == nil || code == "daily_limit":
            .dailyLimit(used: CardRules.dailyLimit, limit: CardRules.dailyLimit)
        case 429:
            .other(message.isEmpty ? "The card judge is resting for today. Try again tomorrow." : message)
        case 502, 503, 504:
            .judgeUnavailable(message.isEmpty ? "The card judge is busy right now — try again in a minute." : message)
        default:
            .other(FriendsError.http(status: status, message: message, code: code).localizedDescription)
        }
    }

    func startCardFrame(cardID: String) async throws {
        _ = try await authorized(
            "/functions/v1/frame-card",
            method: "POST",
            body: JSONSerialization.data(withJSONObject: ["card_id": cardID]),
            timeout: Self.pullTimeout
        )
    }

    func card(id: String) async throws -> ShioriCard? {
        let data = try await authorized("/rest/v1/cards", query: [
            URLQueryItem(name: "id", value: "eq.\(id)"),
            URLQueryItem(name: "select", value: "*"),
        ])
        return try decode([ShioriCard].self, data).first
    }

    func cards(owner: String?, limit: Int) async throws -> [ShioriCard] {
        var query = [
            URLQueryItem(name: "select", value: "*"),
            URLQueryItem(name: "order", value: "created_at.desc"),
            URLQueryItem(name: "limit", value: "\(limit)"),
        ]
        if let owner {
            query.insert(URLQueryItem(name: "owner", value: "eq.\(owner)"), at: 1)
        }
        return try await decode([ShioriCard].self, authorized("/rest/v1/cards", query: query))
    }

    func cardFeed(limit: Int) async throws -> [ShioriCard] {
        let data = try await authorized(
            "/rest/v1/rpc/card_feed",
            method: "POST",
            body: JSONSerialization.data(withJSONObject: ["p_limit": limit])
        )
        return try decode([ShioriCard].self, data)
    }

    func setFavorite(cardID: String, _ favorite: Bool) async throws {
        _ = try await authorized(
            "/rest/v1/cards",
            query: [URLQueryItem(name: "id", value: "eq.\(cardID)")],
            method: "PATCH",
            body: JSONSerialization.data(withJSONObject: ["favorite": favorite]),
            headers: ["Prefer": "return=minimal"]
        )
    }

    func deleteCard(_ card: ShioriCard) async throws {
        let me = try await validSession().userID
        _ = try await authorized("/rest/v1/cards", query: [
            URLQueryItem(name: "id", value: "eq.\(card.id)"),
            URLQueryItem(name: "owner", value: "eq.\(me)"),
        ], method: "DELETE")
        // The art goes too; a failure here only leaves an orphaned file.
        _ = try? await authorized("/storage/v1/object/\(CardBucket.art)/\(card.artPath)", method: "DELETE")
    }

    func cardImage(bucket: String, path: String) async throws -> Data {
        try await authorized("/storage/v1/object/authenticated/\(bucket)/\(path)")
    }

    func uploadCardRender(cardID: String, png: Data) async throws -> String {
        let user = try await validSession().userID.lowercased()
        let path = "\(user)/\(cardID.lowercased()).png"
        _ = try await authorized(
            "/storage/v1/object/\(CardBucket.renders)/\(path)",
            method: "POST",
            body: png,
            headers: ["Content-Type": "image/png", "x-upsert": "true"]
        )
        // The server replaces render_updated_at with its own clock.
        let body: [String: Any] = ["render_path": path, "render_updated_at": FriendsJSON.formatDate(Date())]
        _ = try await authorized(
            "/rest/v1/cards",
            query: [URLQueryItem(name: "id", value: "eq.\(cardID)")],
            method: "PATCH",
            body: JSONSerialization.data(withJSONObject: body),
            headers: ["Prefer": "return=minimal"]
        )
        return path
    }

    func pullsToday(user: String, day: String) async throws -> Int {
        struct Row: Decodable {
            let count: Int
        }
        let data = try await authorized("/rest/v1/card_pulls", query: [
            URLQueryItem(name: "select", value: "count"),
            URLQueryItem(name: "user_id", value: "eq.\(user)"),
            URLQueryItem(name: "day", value: "eq.\(day)"),
        ])
        return try decode([Row].self, data).first?.count ?? 0
    }
}
