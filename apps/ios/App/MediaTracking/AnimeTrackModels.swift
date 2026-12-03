import Foundation
import MangaData

/// Anime list statuses, one set for every tracker and stored as is in `media_track.status` (Watching 1, Completed 2,
/// On hold 3, Dropped 4, Plan to watch 5, Rewatching 6, as Android). MAL's rewatching is watching plus
/// `is_rewatching`, Kitsu's is current plus `reconsuming`.
enum AnimeStatus: Int, CaseIterable, Identifiable, Codable, Sendable {
    case watching = 1
    case completed = 2
    case onHold = 3
    case dropped = 4
    case planToWatch = 5
    case rewatching = 6

    var id: Int {
        rawValue
    }

    static let ordered: [AnimeStatus] = [.watching, .planToWatch, .completed, .rewatching, .onHold, .dropped]

    func title(for tracker: TrackerID) -> String {
        switch self {
        case .watching: "Watching"
        case .completed: "Completed"
        case .onHold: tracker == .aniList ? "Paused" : "On hold"
        case .dropped: "Dropped"
        case .planToWatch: "Plan to watch"
        case .rewatching: "Rewatching"
        }
    }

    /// The value kept in `media_track.status`: the same 1–6 for every tracker (Mihon's constants, as Android), so
    /// backups agree. The tracker argument stays for call sites that may need a per-tracker value later.
    func stored(for _: TrackerID) -> Int {
        rawValue
    }

    init(stored: Int, tracker _: TrackerID) {
        self = AnimeStatus(rawValue: stored) ?? .watching
    }

    // MARK: API names

    var aniListName: String {
        switch self {
        case .watching: "CURRENT"
        case .completed: "COMPLETED"
        case .onHold: "PAUSED"
        case .dropped: "DROPPED"
        case .planToWatch: "PLANNING"
        case .rewatching: "REPEATING"
        }
    }

    init(aniListName: String) {
        self = AnimeStatus.allCases.first { $0.aniListName == aniListName } ?? .watching
    }

    /// MAL has no rewatching status: it is watching with `is_rewatching` set.
    var malName: String {
        switch self {
        case .watching, .rewatching: "watching"
        case .completed: "completed"
        case .onHold: "on_hold"
        case .dropped: "dropped"
        case .planToWatch: "plan_to_watch"
        }
    }

    init(malName: String, rewatching: Bool) {
        if rewatching {
            self = .rewatching
            return
        }
        self = AnimeStatus.allCases.first { $0.malName == malName && $0 != .rewatching } ?? .watching
    }

    /// Kitsu has no rewatching status either: it is current with `reconsuming` set.
    var kitsuName: String {
        switch self {
        case .watching, .rewatching: "current"
        case .completed: "completed"
        case .onHold: "on_hold"
        case .dropped: "dropped"
        case .planToWatch: "planned"
        }
    }

    init(kitsuName: String, reconsuming: Bool) {
        if reconsuming, kitsuName == "current" {
            self = .rewatching
            return
        }
        self = AnimeStatus.allCases.first { $0.kitsuName == kitsuName && $0 != .rewatching } ?? .watching
    }

    /// The media library category an imported entry goes in.
    var libraryCategory: MediaStatus {
        switch self {
        case .watching, .rewatching: .watching
        case .completed: .completed
        case .onHold: .onHold
        case .dropped: .dropped
        case .planToWatch: .planToWatch
        }
    }
}

extension TrackerID {
    /// The trackers with anime lists, in the order chips and badges use.
    static let animeTrackers: [TrackerID] = [.aniList, .myAnimeList, .kitsu]

    /// The chip's short name: "AL", "MAL", "KT", "TR", "SK".
    var shortName: String {
        switch self {
        case .aniList: "AL"
        case .myAnimeList: "MAL"
        case .kitsu: "KT"
        case .trakt: "TR"
        case .simkl: "SK"
        default: String(name.prefix(2)).uppercased()
        }
    }

    /// The poster dot's letter.
    var initial: String {
        String(name.prefix(1))
    }
}

/// What a tracker has for one anime on the user's list.
struct RemoteAnimeEntry: Equatable, Sendable, Hashable {
    var tracker: TrackerID
    /// What `media_track.remote_id` holds: the AniList/MAL id, or Kitsu's library entry id (as Aniyomi).
    var remoteID: Int64
    /// The anime's id on the tracker (the same as `remoteID` except on Kitsu).
    var animeID: Int64
    var libraryID: Int64?
    var title: String
    var progress: Int
    var totalEpisodes: Int
    var status: AnimeStatus
    /// 0–10, as `media_track.score` stores it (each tracker converts at its edge); 0 is no score.
    var score: Double
    var startDate: Millis
    var finishDate: Millis
    /// When the tracker last changed it, 0 when unknown.
    var updatedAt: Millis
    var isPrivate = false
    var url: String
    /// Whether the show is still airing; nil when unknown.
    var airing: Bool?
    /// AniList's `idMal`, for the import.
    var malID: Int64?
    var altTitles: [String] = []
    var cover: String?
    /// The year it started airing, for matching on import.
    var year: Int?
    /// Trakt's status is worked out from history: a local On hold, Dropped or Rewatching is kept.
    var statusDerived = false

    /// The local row for it.
    func record(mediaID: Int64) -> MediaTrackRecord {
        var track = MediaTrackRecord(mediaID: mediaID, trackerID: tracker.rawValue, remoteID: remoteID, title: title)
        apply(to: &track)
        return track
    }

    /// Copies the tracker's state onto a local row, keeping its id and media.
    func apply(to track: inout MediaTrackRecord) {
        track.remoteID = remoteID
        track.libraryID = libraryID ?? track.libraryID
        if !title.isEmpty {
            track.title = title
        }
        let keepsStatus = statusDerived && TVTrackRules.keepsLocalStatus(track.animeStatus)
        // A rewatch counts again here; the history on Trakt still has every play.
        if !(keepsStatus && track.animeStatus == .rewatching) {
            track.lastEpisodeSeen = Double(progress)
        }
        if totalEpisodes > 0 {
            track.totalEpisodes = totalEpisodes
        }
        if !keepsStatus {
            track.status = status.stored(for: tracker)
        }
        // Scores and dates a tracker doesn't report come back as -1 (unknown): the local value stays.
        if score >= 0 {
            track.score = score
        }
        if startDate >= 0 {
            track.startDate = startDate
        }
        if finishDate >= 0 {
            track.finishDate = finishDate
        }
        track.isPrivate = isPrivate
        if !url.isEmpty {
            track.remoteURL = url
        }
    }
}

extension MediaTrackRecord {
    var tracker: TrackerID? {
        TrackerID(rawValue: trackerID)
    }

    var animeStatus: AnimeStatus {
        AnimeStatus(stored: status, tracker: tracker ?? .aniList)
    }

    var progress: Int {
        Int(lastEpisodeSeen)
    }

    /// The anime's id on Kitsu, from its URL (Kitsu rows keep the library entry in `remote_id`).
    var kitsuAnimeID: Int64? {
        remoteURL.split(separator: "/").last.flatMap { Int64($0) }
    }

    /// Whether the user-visible state differs (progress, status, score, dates).
    func differs(from other: MediaTrackRecord) -> Bool {
        lastEpisodeSeen != other.lastEpisodeSeen || status != other.status || abs(score - other.score) > 0.001
            || startDate != other.startDate || finishDate != other.finishDate
    }
}

/// "Update trackers after watching".
enum MediaTrackUpdateMode: String, CaseIterable, Identifiable, Sendable {
    case always
    case ask
    case never

    var id: String {
        rawValue
    }

    var title: String {
        switch self {
        case .always: "Always"
        case .ask: "Ask"
        case .never: "Never"
        }
    }
}

/// How a chip shows a linked entry's last sync.
enum MediaTrackSyncState: Equatable, Sendable {
    case synced
    case syncing
    /// Waiting in the retry queue (offline, rate limited, server trouble).
    case queued
    /// Needs the user: a rejected change, or the login expired.
    case failed(String, needsLogin: Bool)
}
