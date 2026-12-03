import Foundation
import GRDB

/// English titles for library series (`docs/english-titles.md`): a rebuildable cache keyed by the normalised library
/// title and kind, filled from AniList and MyAnimeList. Not in backups or folder sync.
enum TitleAliasSchema {
    static func register(in migrator: inout DatabaseMigrator) {
        migrator.registerMigration("v8-title-alias") { db in
            try db.execute(sql: """
            CREATE TABLE title_alias(
                title_key TEXT NOT NULL,
                kind TEXT NOT NULL,
                english TEXT,
                source TEXT NOT NULL,
                remote_id INTEGER,
                fetched_at INTEGER NOT NULL,
                PRIMARY KEY(title_key, kind)
            );
            """)
        }
    }
}

/// What a title alias is for: the two kinds AniList and MAL know. Movies and TV have none.
public enum TitleKind: String, Codable, Sendable, CaseIterable {
    case manga
    case anime
}

/// Where a title alias came from.
public enum TitleAliasSource: String, Codable, Sendable {
    case aniList = "anilist"
    case myAnimeList = "mal"
    case search
    case none
}

/// A row of `title_alias`.
public struct TitleAliasRecord: Codable, Hashable, Sendable, FetchableRecord, PersistableRecord {
    public static let databaseTableName = "title_alias"

    public var titleKey: String
    public var kind: TitleKind
    /// nil: looked up, none found.
    public var english: String?
    public var source: TitleAliasSource
    public var remoteID: Int64?
    public var fetchedAt: Millis

    public init(
        titleKey: String,
        kind: TitleKind,
        english: String?,
        source: TitleAliasSource,
        remoteID: Int64?,
        fetchedAt: Millis
    ) {
        self.titleKey = titleKey
        self.kind = kind
        self.english = english
        self.source = source
        self.remoteID = remoteID
        self.fetchedAt = fetchedAt
    }

    enum CodingKeys: String, CodingKey, ColumnExpression {
        case titleKey = "title_key"
        case kind
        case english
        case source
        case remoteID = "remote_id"
        case fetchedAt = "fetched_at"
    }
}

extension TitleKind: DatabaseValueConvertible {}
extension TitleAliasSource: DatabaseValueConvertible {}

/// The shared rules: normalising, the strict search match, the refresh policy and the displayed title.
public enum TitleAliasRules {
    /// A row this old is fetched again.
    public static let lifetime: Millis = 7 * 24 * 3600 * 1000

    /// NFKC, lowercase, everything but letters and digits to spaces, spaces collapsed.
    public static func normalise(_ title: String) -> String {
        let folded = title.precomposedStringWithCompatibilityMapping.lowercased()
        var words: [String] = []
        var current = ""
        for scalar in folded.unicodeScalars {
            let category = scalar.properties.generalCategory
            if isLetterOrNumber(category) {
                current.unicodeScalars.append(scalar)
            } else if !current.isEmpty {
                words.append(current)
                current = ""
            }
        }
        if !current.isEmpty {
            words.append(current)
        }
        return words.joined(separator: " ")
    }

    private static func isLetterOrNumber(_ category: Unicode.GeneralCategory) -> Bool {
        switch category {
        case .uppercaseLetter, .lowercaseLetter, .titlecaseLetter, .modifierLetter, .otherLetter,
             .decimalNumber, .letterNumber, .otherNumber:
            true
        default:
            false
        }
    }

    /// An AniList search result the matching rule looks at.
    public struct Candidate: Hashable, Sendable {
        public var id: Int64
        public var kind: TitleKind
        public var names: [String]
        public var english: String?

        public init(id: Int64, kind: TitleKind, romaji: String?, native: String?, english: String?, synonyms: [String]) {
            self.id = id
            self.kind = kind
            names = ([romaji, native, english].compactMap(\.self) + synonyms)
            self.english = english
        }
    }

    /// The strict rule: candidates of the same kind whose romaji, native, English or synonym equals the title after
    /// normalising. One match (or several agreeing on the English title) gives its English title; otherwise nil.
    /// Returns the matched id with it, for the cache.
    public static func match(title: String, kind: TitleKind, candidates: [Candidate]) -> (id: Int64, english: String?)? {
        let key = normalise(title)
        guard !key.isEmpty else { return nil }
        var seen = Set<Int64>()
        let matches = candidates.filter { candidate in
            candidate.kind == kind && seen.insert(candidate.id).inserted
                && candidate.names.contains { normalise($0) == key }
        }
        guard let first = matches.first else { return nil }
        let englishKeys = Set(matches.map { cleaned($0.english).map(normalise) ?? "" })
        guard englishKeys.count == 1 else { return nil }
        return (first.id, cleaned(first.english))
    }

    /// Where a series' English title should come from now.
    public enum Wanted: Hashable, Sendable {
        case aniList(Int64)
        case myAnimeList(Int64)
        case search
    }

    /// Whether a series needs a lookup: no row, a row a week old, or a row from another source or id than wanted.
    public static func isDue(_ row: TitleAliasRecord?, wanted: Wanted, now: Millis) -> Bool {
        guard let row else { return true }
        if now - row.fetchedAt >= lifetime || row.fetchedAt > now {
            return true
        }
        switch wanted {
        case let .aniList(id):
            return !(row.source == .aniList && row.remoteID == id)
        case let .myAnimeList(id):
            return !(row.source == .myAnimeList && row.remoteID == id)
        case .search:
            // A row from a link that's gone stays until it ages out.
            return false
        }
    }

    /// The title to show: the English one when the switch is on, the kind has them, and it differs from the title.
    public static func display(title: String, kind: TitleKind?, englishOn: Bool, english: String?) -> String {
        guard englishOn, kind != nil, let english = cleaned(english), normalise(english) != normalise(title) else {
            return title
        }
        return english
    }

    /// The other name, for a series page's second line: the original while English is shown, otherwise the English
    /// one when known and different.
    public static func otherName(title: String, kind: TitleKind?, englishOn: Bool, english: String?) -> String? {
        guard kind != nil, let english = cleaned(english), normalise(english) != normalise(title) else { return nil }
        return englishOn ? title : english
    }

    static func cleaned(_ value: String?) -> String? {
        guard let value = value?.trimmingCharacters(in: .whitespacesAndNewlines), !value.isEmpty else { return nil }
        return value
    }
}

/// A library series that may need its English title looked up.
public struct TitleAliasSubject: Hashable, Sendable {
    public var title: String
    public var kind: TitleKind
    public var aniListID: Int64?
    public var malID: Int64?

    public init(title: String, kind: TitleKind, aniListID: Int64?, malID: Int64?) {
        self.title = title
        self.kind = kind
        self.aniListID = aniListID
        self.malID = malID
    }

    public var key: String {
        TitleAliasRules.normalise(title)
    }

    public var wanted: TitleAliasRules.Wanted {
        if let aniListID, aniListID > 0 {
            return .aniList(aniListID)
        }
        if let malID, malID > 0 {
            return .myAnimeList(malID)
        }
        return .search
    }
}

public extension AppDatabase {
    /// Every cached alias that has an English title, by kind and title key.
    func titleAliases() async throws -> [TitleAliasRecord] {
        try await writer.read { db in
            try TitleAliasRecord.filter(TitleAliasRecord.CodingKeys.english != nil).fetchAll(db)
        }
    }

    /// Every cached row, "none" rows included, for the refresh policy.
    func allTitleAliases() async throws -> [TitleAliasRecord] {
        try await writer.read { try TitleAliasRecord.fetchAll($0) }
    }

    func titleAlias(key: String, kind: TitleKind) async throws -> TitleAliasRecord? {
        try await writer.read { db in
            try TitleAliasRecord.fetchOne(db, key: [
                TitleAliasRecord.CodingKeys.titleKey.rawValue: key,
                TitleAliasRecord.CodingKeys.kind.rawValue: kind.rawValue,
            ])
        }
    }

    func saveTitleAliases(_ rows: [TitleAliasRecord]) async throws {
        guard !rows.isEmpty else { return }
        try await writer.write { db in
            for row in rows {
                try row.save(db)
            }
        }
    }

    /// Library series that can have an English title: favourite manga without a custom title, and favourite anime,
    /// with their AniList and MAL links.
    func titleAliasSubjects() async throws -> [TitleAliasSubject] {
        try await writer.read { try Self.titleAliasSubjects($0) }
    }

    /// `titleAliasSubjects()`, re-emitted when a series joins the library, is renamed or gets a tracker link.
    func observeTitleAliasSubjects() -> AsyncValueObservation<[TitleAliasSubject]> {
        ValueObservation
            .tracking { try Self.titleAliasSubjects($0) }
            .removeDuplicates()
            .values(in: writer)
    }

    private static func titleAliasSubjects(_ db: Database) throws -> [TitleAliasSubject] {
        do {
            let manga = try Row.fetchAll(db, sql: """
            SELECT m.title,
                (SELECT remote_id FROM manga_sync s WHERE s.manga_id = m._id AND s.sync_id = 2 AND s.remote_id > 0) AS al,
                (SELECT remote_id FROM manga_sync s WHERE s.manga_id = m._id AND s.sync_id = 1 AND s.remote_id > 0) AS mal
            FROM mangas m
            WHERE m.favorite = 1
                AND NOT EXISTS (SELECT 1 FROM manga_custom_info c WHERE c.manga_id = m._id AND c.title IS NOT NULL)
            """).map { row in
                TitleAliasSubject(title: row["title"], kind: .manga, aniListID: row["al"], malID: row["mal"])
            }
            let anime = try Row.fetchAll(db, sql: """
            SELECT m.title,
                COALESCE(
                    (SELECT remote_id FROM media_track t WHERE t.media_id = m._id AND t.tracker_id = 2 AND t.remote_id > 0),
                    (SELECT CAST(value AS INTEGER) FROM media_external_id e WHERE e.media_id = m._id AND e.provider = 'anilist')
                ) AS al,
                COALESCE(
                    (SELECT remote_id FROM media_track t WHERE t.media_id = m._id AND t.tracker_id = 1 AND t.remote_id > 0),
                    (SELECT CAST(value AS INTEGER) FROM media_external_id e WHERE e.media_id = m._id AND e.provider = 'mal')
                ) AS mal
            FROM media m
            WHERE m.favorite = 1 AND m.kind = 0
            """).map { row in
                TitleAliasSubject(title: row["title"], kind: .anime, aniListID: row["al"], malID: row["mal"])
            }
            // One lookup per title and kind, preferring a linked series.
            var byKey: [String: TitleAliasSubject] = [:]
            for subject in manga + anime where !subject.key.isEmpty {
                let id = "\(subject.kind.rawValue)|\(subject.key)"
                if let existing = byKey[id], existing.wanted != .search { continue }
                byKey[id] = subject
            }
            return byKey.values.sorted { ($0.kind.rawValue, $0.key) < ($1.kind.rawValue, $1.key) }
        }
    }
}
