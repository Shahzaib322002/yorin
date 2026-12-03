import Foundation

/// The suggestion requests of backend/README.md ("v3"). Separate from `FriendsService` so the
/// Arena's fakes don't need them.
protocol SuggestionsService: Sendable {
    /// Every suggestion I sent or got (RLS returns only those), newest first.
    func suggestions() async throws -> [Suggestion]
    /// Upserts one row per friend; suggesting the same manga again starts it over as pending.
    func sendSuggestions(_ rows: [SuggestionUpload]) async throws -> [Suggestion]
    /// The recipient's answer.
    func answerSuggestion(id: String, status: SuggestionStatus) async throws
    /// Marks pending suggestions to me as added (the manga reached the library some other way).
    func markSuggestionsAdded(ids: [String]) async throws
    /// Deletes a pending suggestion I sent.
    func withdrawSuggestion(id: String) async throws
}

extension FriendsClient: SuggestionsService {
    static let suggestionConflict = "from_user,to_user,source_id,manga_url"

    func suggestions() async throws -> [Suggestion] {
        let data = try await authorized("/rest/v1/suggestions", query: [
            URLQueryItem(name: "select", value: "*"),
            URLQueryItem(name: "order", value: "created_at.desc"),
            URLQueryItem(name: "limit", value: "500"),
        ])
        return try decode([Suggestion].self, data)
    }

    func sendSuggestions(_ rows: [SuggestionUpload]) async throws -> [Suggestion] {
        guard !rows.isEmpty else { return [] }
        let data = try await authorized(
            "/rest/v1/suggestions",
            query: [URLQueryItem(name: "on_conflict", value: Self.suggestionConflict)],
            method: "POST",
            body: FriendsJSON.encoder().encode(rows),
            headers: ["Prefer": "resolution=merge-duplicates,return=representation"]
        )
        return try decode([Suggestion].self, data)
    }

    func answerSuggestion(id: String, status: SuggestionStatus) async throws {
        let me = try await validSession().userID
        _ = try await authorized(
            "/rest/v1/suggestions",
            query: [
                URLQueryItem(name: "id", value: "eq.\(id)"),
                URLQueryItem(name: "to_user", value: "eq.\(me)"),
            ],
            method: "PATCH",
            body: JSONSerialization.data(withJSONObject: ["status": status.rawValue]),
            headers: ["Prefer": "return=representation"]
        )
    }

    func markSuggestionsAdded(ids: [String]) async throws {
        guard !ids.isEmpty else { return }
        let me = try await validSession().userID
        _ = try await authorized(
            "/rest/v1/suggestions",
            query: [
                URLQueryItem(name: "id", value: "in.(\(ids.joined(separator: ",")))"),
                URLQueryItem(name: "to_user", value: "eq.\(me)"),
                URLQueryItem(name: "status", value: "eq.pending"),
            ],
            method: "PATCH",
            body: JSONSerialization.data(withJSONObject: ["status": SuggestionStatus.added.rawValue])
        )
    }

    func withdrawSuggestion(id: String) async throws {
        let me = try await validSession().userID
        _ = try await authorized("/rest/v1/suggestions", query: [
            URLQueryItem(name: "id", value: "eq.\(id)"),
            URLQueryItem(name: "from_user", value: "eq.\(me)"),
            URLQueryItem(name: "status", value: "eq.pending"),
        ], method: "DELETE")
    }
}
