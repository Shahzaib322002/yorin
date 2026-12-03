import Foundation

// Suggestions: "you should read this" from one Arena player to another (backend/README.md, "v3").

/// What the recipient did with a suggestion.
enum SuggestionStatus: String, Codable, Sendable, CaseIterable {
    case pending, added, dismissed
    /// The recipient read it (README v9); the sender sees it.
    case read

    var label: String {
        switch self {
        case .pending: "Pending"
        case .added: "Added ✓"
        case .dismissed: "Dismissed"
        case .read: "Read it 📖"
        }
    }

    /// The friend took it up: added it or read it.
    var accepted: Bool {
        self == .added || self == .read
    }
}

/// A row of `suggestions`, as the server returns it.
struct Suggestion: Codable, Equatable, Sendable, Identifiable {
    var id: String
    var fromUser: String
    var toUser: String
    /// The 64-bit source id in decimal (JSON numbers lose precision).
    var sourceID: String
    var sourceName: String?
    var mangaURL: String
    var title: String
    var coverURL: String?
    var genres: [String]
    var note: String?
    var status: SuggestionStatus
    var createdAt: Date
    var respondedAt: Date?

    enum CodingKeys: String, CodingKey {
        case id, title, genres, note, status
        case fromUser = "from_user"
        case toUser = "to_user"
        case sourceID = "source_id"
        case sourceName = "source_name"
        case mangaURL = "manga_url"
        case coverURL = "cover_url"
        case createdAt = "created_at"
        case respondedAt = "responded_at"
    }

    init(
        id: String,
        fromUser: String,
        toUser: String,
        sourceID: String,
        sourceName: String? = nil,
        mangaURL: String,
        title: String,
        coverURL: String? = nil,
        genres: [String] = [],
        note: String? = nil,
        status: SuggestionStatus = .pending,
        createdAt: Date,
        respondedAt: Date? = nil
    ) {
        self.id = id
        self.fromUser = fromUser
        self.toUser = toUser
        self.sourceID = sourceID
        self.sourceName = sourceName
        self.mangaURL = mangaURL
        self.title = title
        self.coverURL = coverURL
        self.genres = genres
        self.note = note
        self.status = status
        self.createdAt = createdAt
        self.respondedAt = respondedAt
    }

    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(String.self, forKey: .id)
        fromUser = try container.decode(String.self, forKey: .fromUser)
        toUser = try container.decode(String.self, forKey: .toUser)
        // Text in the table; tolerate a number should a client ever send one.
        if let text = try? container.decode(String.self, forKey: .sourceID) {
            sourceID = text
        } else {
            sourceID = try String(container.decode(Int64.self, forKey: .sourceID))
        }
        sourceName = try container.decodeIfPresent(String.self, forKey: .sourceName)
        mangaURL = try container.decode(String.self, forKey: .mangaURL)
        title = try container.decode(String.self, forKey: .title)
        coverURL = try container.decodeIfPresent(String.self, forKey: .coverURL)
        genres = try container.decodeIfPresent([String].self, forKey: .genres) ?? []
        note = try container.decodeIfPresent(String.self, forKey: .note)
        status = try (container.decodeIfPresent(String.self, forKey: .status))
            .flatMap(SuggestionStatus.init(rawValue:)) ?? .pending
        createdAt = try container.decode(Date.self, forKey: .createdAt)
        respondedAt = try container.decodeIfPresent(Date.self, forKey: .respondedAt)
    }

    /// The source id as the app keys sources, or nil if it isn't a number.
    var source: Int64? {
        Int64(sourceID)
    }

    /// The series key (shared cover thumbnails), nil when the source id isn't a number.
    var seriesKey: String? {
        source.map { FriendsHash.seriesKey(sourceID: $0, mangaURL: mangaURL) }
    }

    /// Same source and manga URL: the key both apps match library entries on.
    func matches(source: Int64, url: String) -> Bool {
        self.source == source && mangaURL == url
    }
}

/// A manga to suggest, taken from its details page.
struct SuggestionDraft: Equatable, Sendable, Identifiable {
    static let maxNote = 200

    var sourceID: Int64
    var sourceName: String?
    var mangaURL: String
    var title: String
    var coverURL: String?
    var genres: [String]
    /// The cover this app shows (custom or the source's) and its referer, for the shared
    /// thumbnail; never sent.
    var localCoverURL: String?
    var referer: String?

    var id: String {
        "\(sourceID)|\(mangaURL)"
    }

    /// The series key of the manga (the covers bucket's object name).
    var seriesKey: String {
        FriendsHash.seriesKey(sourceID: sourceID, mangaURL: mangaURL)
    }

    /// The draft for a library or browse entry, with the README's value rules applied.
    init(sourceID: Int64, sourceName: String?, mangaURL: String, title: String, coverURL: String?, genre: String?) {
        self.sourceID = sourceID
        let name = sourceName?.trimmingCharacters(in: .whitespacesAndNewlines)
        self.sourceName = name?.isEmpty == false ? name : nil
        self.mangaURL = mangaURL
        self.title = title
        self.coverURL = ReadUploadBuilder.cover(coverURL)
        genres = ReadUploadBuilder.genres(genre)
    }

    /// Trimmed, at most 200 characters, nil when empty.
    static func normalizedNote(_ note: String) -> String? {
        let trimmed = note.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : String(trimmed.prefix(maxNote))
    }

    /// One upload row per friend.
    func rows(from sender: String, to friends: [String], note: String) -> [SuggestionUpload] {
        let note = Self.normalizedNote(note)
        return friends.filter { $0 != sender }.map { friend in
            SuggestionUpload(
                fromUser: sender,
                toUser: friend,
                sourceID: String(sourceID),
                sourceName: sourceName,
                mangaURL: mangaURL,
                title: title,
                coverURL: coverURL,
                genres: genres,
                note: note
            )
        }
    }
}

/// The body of a send: every key present (PostgREST bulk upserts need the same keys in each row,
/// and an absent note must clear an old one).
struct SuggestionUpload: Encodable, Equatable, Sendable {
    var fromUser: String
    var toUser: String
    var sourceID: String
    var sourceName: String?
    var mangaURL: String
    var title: String
    var coverURL: String?
    var genres: [String]
    var note: String?

    enum CodingKeys: String, CodingKey {
        case title, genres, note
        case fromUser = "from_user"
        case toUser = "to_user"
        case sourceID = "source_id"
        case sourceName = "source_name"
        case mangaURL = "manga_url"
        case coverURL = "cover_url"
    }

    func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(fromUser, forKey: .fromUser)
        try container.encode(toUser, forKey: .toUser)
        try container.encode(sourceID, forKey: .sourceID)
        try container.encode(sourceName, forKey: .sourceName)
        try container.encode(mangaURL, forKey: .mangaURL)
        try container.encode(title, forKey: .title)
        try container.encode(coverURL, forKey: .coverURL)
        try container.encode(genres, forKey: .genres)
        try container.encode(note, forKey: .note)
    }
}

/// The rules both apps share: lists, badge, automatic "added", stats and activity lines.
enum SuggestionRules {
    /// Suggestions to me: pending first, then newest first.
    static func forMe(_ all: [Suggestion], me: String) -> [Suggestion] {
        all.filter { $0.toUser == me }.sorted { lhs, rhs in
            let (left, right) = (lhs.status == .pending, rhs.status == .pending)
            return left != right ? left : lhs.createdAt > rhs.createdAt
        }
    }

    /// Suggestions I sent, newest first.
    static func sent(_ all: [Suggestion], me: String) -> [Suggestion] {
        all.filter { $0.fromUser == me }.sorted { $0.createdAt > $1.createdAt }
    }

    /// The badge: suggestions to me still waiting for an answer.
    static func badge(_ all: [Suggestion], me: String) -> Int {
        all.count { $0.toUser == me && $0.status == .pending }
    }

    /// Pending suggestions to me whose manga is already in my library (any path got it there).
    /// Pending suggestions to me already in the library: the same source and URL, or (added from
    /// another source, e.g. after "Add" fell back to a global search) a favourite with the same
    /// title, compared by `titleKey`.
    static func alreadyAdded(
        _ all: [Suggestion],
        me: String,
        libraryTitles: Set<String> = [],
        inLibrary: (Int64, String) -> Bool
    ) -> [String] {
        all.filter { suggestion in
            guard suggestion.toUser == me, suggestion.status == .pending else { return false }
            if let source = suggestion.source, inLibrary(source, suggestion.mangaURL) {
                return true
            }
            let key = titleKey(suggestion.title)
            return !key.isEmpty && libraryTitles.contains(key)
        }.map(\.id)
    }

    /// A title for matching across sources: lowercased letters and digits only, so "Swordmaster's
    /// Youngest Son" and "Swordmasters youngest son!" match.
    static func titleKey(_ title: String) -> String {
        String(title.lowercased().unicodeScalars.filter(CharacterSet.alphanumerics.contains).map(Character.init))
    }

    /// A player's suggestions that friends added or read ("Suggestions accepted", Taste Maker).
    static func accepted(_ all: [Suggestion], by player: String) -> Int {
        all.count { $0.fromUser == player && $0.status.accepted }
    }

    /// The Arena's "From <name>" rows: incoming suggestions still open (pending or added, not yet
    /// read), pending first, then newest first.
    static func open(_ all: [Suggestion], me: String, limit: Int = 3) -> [Suggestion] {
        Array(forMe(all, me: me).filter { $0.status == .pending || $0.status == .added }.prefix(limit))
    }

    /// The suggestions with an answer applied, as the server will store it.
    static func answering(
        _ all: [Suggestion],
        ids: Set<String>,
        status: SuggestionStatus,
        at now: Date
    ) -> [Suggestion] {
        all.map { suggestion in
            guard ids.contains(suggestion.id) else { return suggestion }
            var answered = suggestion
            answered.status = status
            answered.respondedAt = status == .pending ? nil : now
            return answered
        }
    }

    /// One line of the Arena's Suggestions section.
    struct Event: Equatable, Identifiable {
        let id: String
        let emoji: String
        let text: String
        let date: Date
    }

    /// The latest events: suggestions made (either way) and answers to mine.
    static func events(_ all: [Suggestion], me: String, name: (String) -> String, limit: Int = 3) -> [Event] {
        var events: [Event] = []
        for suggestion in all {
            if suggestion.fromUser == me {
                events.append(Event(
                    id: suggestion.id + "-sent",
                    emoji: "📬",
                    text: "You suggested \(suggestion.title) to \(name(suggestion.toUser))",
                    date: suggestion.createdAt
                ))
                if suggestion.status.accepted, let responded = suggestion.respondedAt {
                    let read = suggestion.status == .read
                    events.append(Event(
                        id: suggestion.id + (read ? "-read" : "-added"),
                        emoji: read ? "📖" : "✅",
                        text: "\(name(suggestion.toUser)) \(read ? "read" : "added") \(suggestion.title)",
                        date: responded
                    ))
                }
            } else if suggestion.toUser == me {
                events.append(Event(
                    id: suggestion.id + "-received",
                    emoji: "📬",
                    text: "\(name(suggestion.fromUser)) suggested \(suggestion.title)",
                    date: suggestion.createdAt
                ))
            }
        }
        return Array(events.sorted { $0.date > $1.date }.prefix(limit))
    }

    /// The Taste Maker value applied to a list of achievements.
    static func withTasteMaker(_ achievements: [AchievementProgress], accepted: Int) -> [AchievementProgress] {
        achievements.map { progress in
            progress
                .achievement == .tasteMaker ? AchievementProgress(achievement: .tasteMaker, value: accepted) : progress
        }
    }

    /// The toast after sending.
    static func sentMessage(names: [String]) -> String {
        names.count == 1 ? "Suggested to \(names[0])" : "Suggested to \(names.count) friends"
    }
}
