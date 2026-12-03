import Foundation

// v6 server rows (backend/README.md, "v6 — Social Arena"): reactions and comments on reads,
// series races and weekly bets.

/// A read as reactions and comments address it: its owner and client ID (the client ID alone is
/// shared by everyone who read the same chapter).
struct ReadRef: Hashable, Sendable, Identifiable {
    var owner: String
    var clientID: String

    var id: String {
        "\(owner)|\(clientID)"
    }
}

extension FeedRow {
    /// Nil on servers before v6, which don't send `client_id`.
    var ref: ReadRef? {
        clientID.map { ReadRef(owner: userID, clientID: $0) }
    }
}

/// The five reactions, in display order.
enum FeedEmoji {
    static let all = ["🔥", "😂", "😭", "😍", "👀"]
}

/// The read an alert row is about (PostgREST embeds it from the `reads` foreign key).
struct EmbeddedRead: Codable, Equatable, Sendable {
    var seriesTitle: String
    var chapterNumber: Double?
    var chapterName: String?

    enum CodingKeys: String, CodingKey {
        case seriesTitle = "series_title"
        case chapterNumber = "chapter_number"
        case chapterName = "chapter_name"
    }

    /// "One Piece Ch. 40", else the chapter's name, else just the title.
    var label: String {
        if let number = chapterNumber, number >= 0 {
            return "\(seriesTitle) Ch. \(ArenaFormat.number(number))"
        }
        if let chapterName, !chapterName.isEmpty {
            return "\(seriesTitle) · \(chapterName)"
        }
        return seriesTitle
    }
}

/// One player's reaction to a read (`feed_reactions`).
struct FeedReaction: Codable, Equatable, Sendable {
    var ownerID: String
    var clientID: String
    var reactorID: String
    var emoji: String
    var createdAt: Date
    var read: EmbeddedRead?
    /// `created_at` as the server wrote it (alerts only; not decoded with the row).
    var createdAtText: String?

    enum CodingKeys: String, CodingKey {
        case emoji
        case ownerID = "owner_id"
        case clientID = "client_id"
        case reactorID = "reactor_id"
        case createdAt = "created_at"
        case read = "reads"
    }

    var ref: ReadRef {
        ReadRef(owner: ownerID, clientID: clientID)
    }
}

/// A comment on a read (`feed_comments`).
struct FeedComment: Codable, Equatable, Sendable, Identifiable {
    var id: String
    var ownerID: String
    var clientID: String
    var authorID: String
    var body: String
    var createdAt: Date
    var read: EmbeddedRead?
    /// `created_at` as the server wrote it (alerts only; not decoded with the row).
    var createdAtText: String?

    enum CodingKeys: String, CodingKey {
        case id, body
        case ownerID = "owner_id"
        case clientID = "client_id"
        case authorID = "author_id"
        case createdAt = "created_at"
        case read = "reads"
    }

    var ref: ReadRef {
        ReadRef(owner: ownerID, clientID: clientID)
    }

    static let maxLength = 200

    /// Trimmed, 1–200 characters, else nil.
    static func validBody(_ text: String) -> String? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return (1 ... maxLength).contains(trimmed.count) ? trimmed : nil
    }
}

/// One player's latest read in a series that two or more players read (`arena_races`).
struct RaceRow: Codable, Equatable, Sendable {
    var seriesKey: String
    var userID: String
    var seriesTitle: String
    var coverURL: String?
    var chapterNumber: Double?
    var chapterName: String?
    var lastReadAt: Date
    var chapters: Int

    enum CodingKeys: String, CodingKey {
        case chapters
        case seriesKey = "series_key"
        case userID = "user_id"
        case seriesTitle = "series_title"
        case coverURL = "cover_url"
        case chapterNumber = "chapter_number"
        case chapterName = "chapter_name"
        case lastReadAt = "last_read_at"
    }
}

/// A stake on winning a weekly challenge (`bets`).
struct Bet: Codable, Equatable, Sendable {
    var userID: String
    var challengeID: Int
    var stake: Int
    var createdAt: Date

    enum CodingKeys: String, CodingKey {
        case stake
        case userID = "user_id"
        case challengeID = "challenge_id"
        case createdAt = "created_at"
    }
}

/// Number formatting shared by the v6 copy.
enum ArenaFormat {
    /// "40", "40.5".
    static func number(_ value: Double) -> String {
        value.rounded() == value ? "\(Int(value))" : String(format: "%.1f", value)
    }

    /// "1 chapter", "3 chapters", "2.5 chapters".
    static func chapters(_ value: Double) -> String {
        "\(number(value)) \(value == 1 ? "chapter" : "chapters")"
    }
}
