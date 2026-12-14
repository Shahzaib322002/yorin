import Foundation
import MangaData

/// What the manga side of the trackers needs from the app: its database. `AppModel` on iOS, `TVModel` on Apple TV.
protocol TrackingDatabaseHost: AnyObject {
    var database: AppDatabase { get }
}

#if !os(tvOS)
    extension AppModel: TrackingDatabaseHost {}
#endif

/// The manga side of the tracker logins: linking a manga to an entry, saving it, and sending reading progress.
extension TrackingManager {
    /// Links a manga to a tracker entry: reuses the user's list entry if there is one,
    /// otherwise adds it as Reading (J2K's `bind`).
    func bind(_ media: TrackerMedia, mangaID: Int64, app: any TrackingDatabaseHost) async throws -> TrackRecord {
        var track = switch media.tracker {
        case .myAnimeList: try await bindMyAnimeList(media, mangaID: mangaID)
        case .kitsu: try await bindKitsu(media, mangaID: mangaID)
        case .mangaUpdates: try await bindMangaUpdates(media, mangaID: mangaID)
        default: try await bindAniList(media, mangaID: mangaID)
        }
        track.mangaID = mangaID
        return try await app.database.saveTrack(track)
    }

    func bindAniList(_ media: TrackerMedia, mangaID: Int64) async throws -> TrackRecord {
        guard let userID = aniListUserID else { throw TrackerError.notLoggedIn }
        if let existing = try await aniListCall({ try await $0.libraryEntry(mediaID: media.id, userID: userID) }) {
            return existing
        }
        var track = TrackRecord(
            mangaID: mangaID,
            syncID: TrackerID.aniList.rawValue,
            mediaID: media.id,
            title: media.title,
            totalChapters: media.chapters ?? 0,
            status: AniListStatus.reading.rawValue,
            trackingURL: media.url
        )
        track.libraryID = try await aniListCall { try await $0.add(track) }
        return track
    }

    /// Saves a changed entry locally and on the tracker.
    func update(_ track: TrackRecord, app: any TrackingDatabaseHost) async throws -> TrackRecord {
        switch TrackerID(rawValue: track.syncID) {
        case .myAnimeList:
            let saved = try await myAnimeList { try await $0.update(track) }
            return try await app.database.saveTrack(saved.applied(to: track))
        case .kitsu:
            let saved = try await kitsu { try await $0.update(track) }
            return try await app.database.saveTrack(saved)
        case .mangaUpdates:
            try await mangaUpdates { try await $0.update(track) }
            return try await app.database.saveTrack(track)
        default:
            try await aniListCall { try await $0.update(track) }
            return try await app.database.saveTrack(track)
        }
    }

    /// Unlinks the manga, optionally removing the entry from the tracker too.
    func remove(_ track: TrackRecord, fromTracker: Bool, app: any TrackingDatabaseHost) async throws {
        if fromTracker {
            switch TrackerID(rawValue: track.syncID) {
            case .aniList:
                if let listID = track.libraryID {
                    try await aniListCall { try await $0.remove(listID: listID) }
                }
            case .myAnimeList:
                try await myAnimeList { try await $0.remove(mediaID: track.mediaID) }
            case .kitsu:
                try await kitsu { try await $0.remove(libraryID: track.mediaID) }
            case .mangaUpdates:
                try await mangaUpdates { try await $0.remove(seriesID: track.mediaID) }
            default:
                break
            }
        }
        try await app.database.deleteTrack(mangaID: track.mangaID, syncID: track.syncID)
    }

    /// After a chapter is finished in the reader, unless "Update progress after reading" is off
    /// (J2K's `updateTrackChapterAfterReading`). Returns what was sent to each tracker, empty when
    /// nothing was, so the reader can say whether it synced.
    @discardableResult
    func chapterRead(mangaID: Int64, chapterNumber: Double, app: any TrackingDatabaseHost) async -> [TrackSyncResult] {
        guard options.autoUpdateTrack else { return [] }
        return await pushProgress(mangaID: mangaID, chapterNumber: chapterNumber, app: app)
    }

    /// Raises progress (never lowers it), marks Reading, and Completed when the last chapter is
    /// read, on every logged-in tracker. Mirrors J2K's `updateTrackChapterRead`.
    @discardableResult
    func pushProgress(mangaID: Int64, chapterNumber: Double, app: any TrackingDatabaseHost) async -> [TrackSyncResult] {
        guard chapterNumber > 0, TrackerID.mangaTrackers.contains(where: isLoggedIn) else { return [] }
        let tracks = await (try? app.database.tracks(mangaID: mangaID)) ?? []
        var results: [TrackSyncResult] = []
        for track in tracks {
            guard let tracker = TrackerID(rawValue: track.syncID), isLoggedIn(tracker),
                  let updated = Self.progressed(track, chapter: chapterNumber) else { continue }
            do {
                _ = try await update(updated, app: app)
                results.append(TrackSyncResult(tracker: tracker, chapter: updated.lastChapterRead, error: nil))
            } catch {
                results.append(TrackSyncResult(
                    tracker: tracker,
                    chapter: updated.lastChapterRead,
                    error: error.localizedDescription
                ))
            }
        }
        return results
    }
}
