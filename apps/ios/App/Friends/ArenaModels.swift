import Foundation

// The Reading Arena's server data beyond v1 (backend/README.md, "v2 — The Reading Arena").

enum Arena {
    /// The one built-in league everybody joins on registration.
    static let leagueID = "0a12e000-0000-4000-8000-000000000001"
    /// Used only until the league row (which carries the real zone) has loaded.
    static let fallbackZone = "Europe/Belgrade"
}

/// A player's membership (`league_members`): when they joined, which is when they started at 0.
struct MemberRow: Codable, Equatable, Sendable {
    var userID: String
    var joinedAt: Date

    enum CodingKeys: String, CodingKey {
        case userID = "user_id"
        case joinedAt = "joined_at"
    }
}

/// A scheduled challenge (`challenges`).
struct Challenge: Codable, Equatable, Hashable, Identifiable, Sendable {
    enum Metric: String, Codable, Sendable {
        case chapters, minutes, series, genre, night, early, weekend
        case bestDay = "best_day"
        case streak
        case unknown

        init(from decoder: any Decoder) throws {
            let raw = try decoder.singleValueContainer().decode(String.self)
            self = Metric(rawValue: raw) ?? .unknown
        }

        /// What one point of the score is, for "12 chapters" and friends.
        func unit(_ value: Double) -> String {
            let one = value == 1
            switch self {
            case .chapters, .genre, .night, .early, .weekend, .bestDay, .unknown: return one ? "chapter" : "chapters"
            case .minutes: return "min"
            case .series: return "series"
            case .streak: return one ? "day" : "days"
            }
        }

        var symbol: String {
            switch self {
            case .chapters, .unknown: "book.fill"
            case .minutes: "timer"
            case .series: "square.stack.3d.up.fill"
            case .genre: "theatermasks.fill"
            case .night: "moon.stars.fill"
            case .early: "sunrise.fill"
            case .weekend: "calendar"
            case .bestDay: "flame.fill"
            case .streak: "bolt.fill"
            }
        }
    }

    enum Status: Equatable, Sendable {
        case upcoming, active, ended
    }

    var id: Int
    var title: String
    var emoji: String
    var description: String
    var metric: Metric
    var genre: String?
    var startsAt: Date
    var endsAt: Date

    enum CodingKeys: String, CodingKey {
        case id, title, emoji, description, metric, genre
        case startsAt = "starts_at"
        case endsAt = "ends_at"
    }

    /// Active: starts_at ≤ now < ends_at.
    func status(at now: Date) -> Status {
        if now < startsAt {
            return .upcoming
        }
        return now < endsAt ? .active : .ended
    }

    /// "12 chapters", "34.5 min".
    func format(_ score: Double) -> String {
        let number = score.rounded() == score ? "\(Int(score))" : String(format: "%.1f", score)
        return "\(number) \(metric.unit(score))"
    }
}

/// One player's score in a challenge (`challenge_board`). Higher wins.
struct ChallengeScore: Codable, Equatable, Sendable {
    var userID: String
    var score: Double

    enum CodingKeys: String, CodingKey {
        case userID = "user_id"
        case score
    }

    init(userID: String, score: Double) {
        self.userID = userID
        self.score = score
    }

    /// Postgres `numeric` arrives as a number, or as a string from some PostgREST setups.
    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        userID = try container.decode(String.self, forKey: .userID)
        if let value = try? container.decode(Double.self, forKey: .score) {
            score = value
        } else {
            score = try Double(container.decode(String.self, forKey: .score)) ?? 0
        }
    }
}
