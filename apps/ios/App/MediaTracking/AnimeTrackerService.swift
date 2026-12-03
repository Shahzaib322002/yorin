import Foundation
import MangaData
import MediaCore

/// What the anime tracking needs from the trackers and ani.zip. The live one goes through `TrackingManager`'s
/// logins (token refresh, expired logins); tests pass fakes.
struct AnimeTrackerService {
    var isLoggedIn: @MainActor (TrackerID) -> Bool
    var search: @MainActor (String, TrackerID) async throws -> [TrackerMedia]
    /// The user's entry for an anime id on the tracker, nil when it isn't on their list.
    var findEntry: @MainActor (Int64, TrackerID) async throws -> RemoteAnimeEntry?
    /// A linked entry as the tracker has it now, nil when it was removed there.
    var entry: @MainActor (MediaTrackRecord) async throws -> RemoteAnimeEntry?
    /// Adds or updates; returns the row as saved (list id filled in) and the tracker's update time.
    var save: @MainActor (MediaTrackRecord) async throws -> (MediaTrackRecord, Millis)
    var remove: @MainActor (MediaTrackRecord) async throws -> Void
    /// The user's whole anime list.
    var list: @MainActor (TrackerID) async throws -> [RemoteAnimeEntry]
    /// ani.zip's ids and episode map for an anime with these ids.
    var mappings: @MainActor ([String: String]) async -> AniZipMappings?
    /// The AniList anime for an AniList or MAL id (public, no login), for auto-binding.
    var aniListAnime: @MainActor (_ id: Int64?, _ malID: Int64?) async throws -> AniListAnime?
    var aniListScoreFormat: @MainActor () -> AniListScoreFormat
    /// Trakt and Simkl's extra calls (lookups by kind, scrobbles, plays). `search`, `entry`, `save` and `remove`
    /// above route them too, by the tracker and the kind in the link's URL.
    var tv = TVTrackerService()
}

/// What the Movies & TV tracking needs beyond the anime calls. Defaults do nothing (tests that don't use it).
struct TVTrackerService {
    /// The tracker's item for these external ids (`imdb`, `tmdb`, `tvdb`, `trakt`, `simkl`), nil when unknown.
    var lookup: @MainActor (TrackerID, MediaKind, [String: String]) async throws -> TrackerMedia? = { _, _, _ in nil }
    /// The user's state for a Trakt / Simkl id of a kind, nil when it isn't tracked there.
    var entry: @MainActor (TrackerID, Int64, MediaKind) async throws -> RemoteAnimeEntry? = { _, _, _ in nil }
    var scrobble: @MainActor (MediaTrackRecord, ScrobbleAction, Int, Double) async throws -> Void = { _, _, _, _ in }
    /// A rewatched movie's extra play, and its Undo.
    var addPlay: @MainActor (MediaTrackRecord) async throws -> Void = { _ in }
    var removeLastPlay: @MainActor (MediaTrackRecord) async throws -> Void = { _ in }
    /// Whether anything changed on the tracker since the last pull (`last_activities`).
    var hasRemoteChanges: @MainActor (TrackerID) async -> Bool = { _ in true }

    @MainActor
    static func live(_ tv: TVTracking) -> TVTrackerService {
        TVTrackerService(
            lookup: { [weak tv] tracker, kind, ids in try await tv?.lookup(tracker, kind: kind, ids: ids) },
            entry: { [weak tv] tracker, id, kind in try await tv?.entry(tracker, remoteID: id, kind: kind) },
            scrobble: { [weak tv] track, action, code, progress in
                try await tv?.scrobble(track, action: action, code: code, progress: progress)
            },
            addPlay: { [weak tv] track in try await tv?.addPlay(track) },
            removeLastPlay: { [weak tv] track in try await tv?.removeLastPlay(track) },
            hasRemoteChanges: { [weak tv] tracker in await tv?.hasRemoteChanges(tracker) ?? true }
        )
    }
}

@MainActor
extension AnimeTrackerService {
    static func live(_ tracking: TrackingManager) -> AnimeTrackerService {
        AnimeTrackerService(
            isLoggedIn: { [weak tracking] in tracking?.isLoggedIn($0) ?? false },
            search: { [weak tracking] query, tracker in
                guard let tracking else { throw TrackerError.notLoggedIn }
                return try await tracking.animeSearch(query, on: tracker)
            },
            findEntry: { [weak tracking] id, tracker in
                guard let tracking else { throw TrackerError.notLoggedIn }
                return try await tracking.animeFindEntry(animeID: id, on: tracker)
            },
            entry: { [weak tracking] track in
                guard let tracking else { throw TrackerError.notLoggedIn }
                return try await tracking.animeEntry(for: track)
            },
            save: { [weak tracking] track in
                guard let tracking else { throw TrackerError.notLoggedIn }
                return try await tracking.animeSave(track)
            },
            remove: { [weak tracking] track in
                guard let tracking else { throw TrackerError.notLoggedIn }
                try await tracking.animeRemove(track)
            },
            list: { [weak tracking] tracker in
                guard let tracking else { throw TrackerError.notLoggedIn }
                return try await tracking.animeList(on: tracker)
            },
            mappings: { ids in await AniZipClient.shared.mappings(for: ids) },
            aniListAnime: { id, malID in try await AniListAPI(token: "").anime(id: id, malID: malID) },
            aniListScoreFormat: { [weak tracking] in tracking?.aniListScoreFormat ?? .point10 },
            tv: .live(tracking.tv)
        )
    }
}

/// The anime calls on each tracker, through the existing logins.
extension TrackingManager {
    func animeSearch(_ query: String, on tracker: TrackerID) async throws -> [TrackerMedia] {
        switch tracker {
        case .aniList: try await aniListCall { try await $0.animeSearch(query) }
        case .myAnimeList: try await myAnimeList { try await $0.animeSearch(query) }
        case .kitsu: try await kitsu { try await $0.animeSearch(query) }
        case .trakt, .simkl: try await tv.search(query, tracker: tracker)
        default: []
        }
    }

    func animeFindEntry(animeID: Int64, on tracker: TrackerID) async throws -> RemoteAnimeEntry? {
        switch tracker {
        case .aniList:
            guard let userID = aniListUserID else { throw TrackerError.notLoggedIn }
            return try await aniListCall { try await $0.animeEntry(mediaID: animeID, userID: userID) }
        case .myAnimeList:
            return try await myAnimeList { try await $0.animeEntry(animeID: animeID) }.entry
        case .kitsu:
            guard let userID = kitsuUserID else { throw TrackerError.notLoggedIn }
            return try await kitsu { try await $0.findAnimeEntry(animeID: animeID, userID: userID) }
        default:
            return nil
        }
    }

    func animeEntry(for track: MediaTrackRecord) async throws -> RemoteAnimeEntry? {
        switch track.tracker {
        case .trakt, .simkl:
            return try await tv.entry(
                track.tracker ?? .trakt,
                remoteID: track.remoteID,
                kind: TVTracking.kind(of: track)
            )
        case .kitsu:
            let libraryID = track.libraryID ?? track.remoteID
            return try await kitsu { try await $0.animeEntry(libraryID: libraryID) }
        case let .some(tracker):
            return try await animeFindEntry(animeID: track.remoteID, on: tracker)
        case nil:
            return nil
        }
    }

    func animeSave(_ track: MediaTrackRecord) async throws -> (MediaTrackRecord, Millis) {
        var track = track
        switch track.tracker {
        case .trakt, .simkl:
            return try await tv.save(track)
        case .aniList:
            let saved = try await aniListCall { try await $0.saveAnime(track) }
            track.libraryID = saved.listID
            return (track, saved.updatedAt)
        case .myAnimeList:
            let saved = try await myAnimeList { try await $0.updateAnime(track) }
            let time = MyAnimeListAPI.millis(fromISODateTime: saved.updatedAt)
            // Keep dates being cleared (-1) as they were sent; MAL echoes an empty date.
            var applied = saved.applied(to: track)
            applied.startDate = track.startDate
            applied.finishDate = track.finishDate
            return (applied, time)
        case .kitsu:
            if track.libraryID == nil || track.libraryID == 0 {
                guard let userID = kitsuUserID else { throw TrackerError.notLoggedIn }
                let animeID = track.kitsuAnimeID ?? track.remoteID
                let added = track
                let libraryID = try await kitsu { try await $0.addAnime(added, animeID: animeID, userID: userID) }
                track.libraryID = libraryID
                track.remoteID = libraryID
                track.remoteURL = KitsuAPI.animeURL(animeID)
            }
            let updated = track
            try await kitsu { try await $0.updateAnime(updated) }
            return (track, .now)
        default:
            throw TrackerError.api("This tracker has no anime lists.")
        }
    }

    func animeRemove(_ track: MediaTrackRecord) async throws {
        switch track.tracker {
        case .trakt, .simkl:
            try await tv.remove(track)
        case .aniList:
            if let listID = track.libraryID {
                try await aniListCall { try await $0.remove(listID: listID) }
            }
        case .myAnimeList:
            try await myAnimeList { try await $0.removeAnime(animeID: track.remoteID) }
        case .kitsu:
            try await kitsu { try await $0.remove(libraryID: track.libraryID ?? track.remoteID) }
        default:
            break
        }
    }

    func animeList(on tracker: TrackerID) async throws -> [RemoteAnimeEntry] {
        switch tracker {
        case .aniList:
            guard let userID = aniListUserID else { throw TrackerError.notLoggedIn }
            return try await aniListCall { try await $0.animeList(userID: userID) }
        case .myAnimeList:
            return try await myAnimeList { try await $0.animeList() }
        default:
            throw TrackerError.api("Importing a list works with AniList and MyAnimeList.")
        }
    }
}
