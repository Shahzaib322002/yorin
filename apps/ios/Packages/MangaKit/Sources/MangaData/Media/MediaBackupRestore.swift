import Foundation
import GRDB

/// Restores the media part of a backup (ours or Aniyomi's, current or old layout).
///
/// Rules, shared with Android: entries match on (source, url); categories by name; seen and
/// bookmark are OR-ed; the higher position wins unless the episode is seen; the latest history
/// wins; tracks upsert per tracker; add-ons and repos are a union.
extension AppDatabase {
    static func restoreMedia(_ backup: Backup, now: Millis, db: Database, result: inout RestoreResult) throws {
        for source in backup.animeSources {
            result.mediaSources[source.sourceID] = source.name
        }
        let categoryIDs = try restoreMediaCategories(backup.animeCategories, db: db, result: &result)
        var localIDs: [Int64: Int64] = [:]
        var parents: [(local: Int64, parent: Int64)] = []
        for entry in backup.anime {
            if result.mediaSources[entry.source] == nil {
                result.mediaSources[entry.source] = ""
            }
            do {
                let localID = try restoreMediaEntry(entry, categoryIDs: categoryIDs, now: now, db: db, result: &result)
                if let backupID = entry.id {
                    localIDs[backupID] = localID
                }
                if let parent = entry.parentID {
                    parents.append((localID, parent))
                }
            } catch {
                result.errors.append("\(entry.title): \(error.localizedDescription)")
            }
        }
        // Seasons point at their parent by the writing app's ids; map them to ours.
        for link in parents {
            guard let parentID = localIDs[link.parent], parentID != link.local else { continue }
            try db.execute(sql: "UPDATE media SET parent_id = ? WHERE _id = ?", arguments: [parentID, link.local])
        }
        if let extras = backup.extras {
            try restoreExtras(extras, db: db)
            result.settings = extras.settings
        }
    }

    /// Backup category order → local media category id, creating missing categories.
    private static func restoreMediaCategories(
        _ categories: [BackupCategory],
        db: Database,
        result: inout RestoreResult
    ) throws -> [Int: Int64] {
        var existing = try MediaCategoryRecord.fetchAll(db)
        var ids: [Int: Int64] = [:]
        for category in categories {
            if let match = existing.first(where: { $0.name.caseInsensitiveCompare(category.name) == .orderedSame }),
               let id = match.id {
                ids[category.order] = id
                continue
            }
            let nextOrder = (existing.map(\.order).max() ?? -1) + 1
            var record = MediaCategoryRecord(name: category.name, order: nextOrder, flags: category.flags)
            try record.insert(db)
            existing.append(record)
            ids[category.order] = record.id
            result.mediaCategoriesCreated += 1
        }
        return ids
    }

    private static func restoreMediaEntry(
        _ entry: BackupAnime,
        categoryIDs: [Int: Int64],
        now: Millis,
        db: Database,
        result: inout RestoreResult
    ) throws -> Int64 {
        var media = try mergedMedia(entry, db: db)
        try media.save(db)
        guard let mediaID = media.id else { throw DatabaseError(message: "media row without id") }
        result.mediaRestored += 1
        try setExternalIDs(
            mediaID: mediaID,
            Dictionary(entry.externalIDs.map { ($0.provider, $0.value) }, uniquingKeysWith: { _, last in last }),
            db: db
        )
        let episodes = try restoreEpisodes(entry.episodes, mediaID: mediaID, now: now, db: db, result: &result)
        for order in entry.categories {
            guard let categoryID = categoryIDs[order] else { continue }
            var link = MediaCategoryLinkRecord(mediaID: mediaID, categoryID: categoryID)
            try link.insert(db, onConflict: .ignore)
        }
        for history in entry.history {
            guard let episodeID = episodes[history.url] else { continue }
            try db.execute(
                sql: """
                INSERT INTO media_history (episode_id, last_seen, watch_duration_ms) VALUES (?, ?, ?)
                ON CONFLICT(episode_id) DO UPDATE SET
                    last_seen = MAX(last_seen, excluded.last_seen),
                    watch_duration_ms = MAX(watch_duration_ms, excluded.watch_duration_ms)
                """,
                arguments: [episodeID, history.lastRead, history.readDuration]
            )
        }
        for tracking in entry.tracking {
            var track = restoredTrack(tracking, mediaID: mediaID)
            try track.insert(db)
        }
        return mediaID
    }

    /// The stored entry with the backup's details on top. Details only fill a new or
    /// never-refreshed entry; library state merges.
    private static func mergedMedia(_ entry: BackupAnime, db: Database) throws -> MediaRecord {
        let stored = try media(sourceID: entry.source, url: entry.url, db: db)
        var media = stored ?? MediaRecord(
            kind: MediaKind(rawValue: entry.kind) ?? .other,
            sourceID: entry.source,
            url: entry.url,
            title: entry.title
        )
        if stored == nil || !media.initialized {
            media.title = entry.title.isEmpty ? media.title : entry.title
            media.description = entry.description
            media.genre = entry.genre.isEmpty ? nil : entry.genre.joined(separator: ", ")
            media.status = entry.status
            media.thumbnailURL = entry.thumbnailURL ?? media.thumbnailURL
            media.backgroundURL = entry.backgroundURL ?? media.backgroundURL
            media.year = entry.year ?? media.year
            media.initialized = entry.description != nil
        }
        media.favorite = media.favorite || entry.favorite
        if entry.dateAdded > 0 {
            media.dateAdded = entry.dateAdded
        }
        media.episodeFlags = entry.episodeFlags
        media.viewerFlags = entry.viewerFlags
        media.updateStrategy = entry.updateStrategy
        media.fetchType = entry.fetchType
        if entry.seasonNumber != -1 {
            media.seasonNumber = entry.seasonNumber
        }
        return media
    }

    /// Episode url → local id, after merging.
    private static func restoreEpisodes(
        _ backups: [BackupEpisode],
        mediaID: Int64,
        now: Millis,
        db: Database,
        result: inout RestoreResult
    ) throws -> [String: Int64] {
        let stored = try MediaEpisodeRecord.filter(MediaEpisodeRecord.CodingKeys.mediaID == mediaID).fetchAll(db)
        var byURL = Dictionary(stored.map { ($0.url, $0) }, uniquingKeysWith: { first, _ in first })
        for backup in backups {
            if var episode = byURL[backup.url] {
                episode.seen = episode.seen || backup.seen
                episode.bookmark = episode.bookmark || backup.bookmark
                episode.filler = episode.filler || backup.fillermark
                if !episode.seen, backup.lastSecondSeen > episode.positionMs {
                    episode.positionMs = backup.lastSecondSeen
                }
                episode.durationMs = max(episode.durationMs, backup.totalSeconds)
                try episode.update(db)
                byURL[backup.url] = episode
            } else {
                var episode = restoredEpisode(backup, mediaID: mediaID, now: now)
                try episode.insert(db)
                byURL[backup.url] = episode
                result.episodesAdded += 1
            }
        }
        return byURL.compactMapValues(\.id)
    }

    private static func restoredEpisode(_ backup: BackupEpisode, mediaID: Int64, now: Millis) -> MediaEpisodeRecord {
        var episode = MediaEpisodeRecord(
            mediaID: mediaID,
            url: backup.url,
            name: backup.name,
            episodeNumber: Double(backup.episodeNumber),
            sourceOrder: Int(backup.sourceOrder)
        )
        episode.scanlator = backup.scanlator
        episode.seasonNumber = backup.seasonNumber
        episode.dateUpload = backup.dateUpload
        episode.dateFetch = backup.dateFetch > 0 ? backup.dateFetch : now
        episode.seen = backup.seen
        episode.bookmark = backup.bookmark
        episode.filler = backup.fillermark
        episode.positionMs = backup.lastSecondSeen
        episode.durationMs = backup.totalSeconds
        episode.summary = backup.summary
        episode.previewURL = backup.previewURL
        return episode
    }

    private static func restoredTrack(_ tracking: BackupAnimeTracking, mediaID: Int64) -> MediaTrackRecord {
        var track = MediaTrackRecord(
            mediaID: mediaID,
            trackerID: tracking.syncID,
            remoteID: tracking.mediaID,
            title: tracking.title
        )
        track.libraryID = tracking.libraryID == 0 ? nil : tracking.libraryID
        track.lastEpisodeSeen = Double(tracking.lastEpisodeSeen)
        track.totalEpisodes = tracking.totalEpisodes
        track.status = tracking.status
        track.score = Double(tracking.score)
        track.remoteURL = tracking.trackingURL
        track.startDate = tracking.startedWatchingDate
        track.finishDate = tracking.finishedWatchingDate
        track.isPrivate = tracking.isPrivate
        return track
    }

    /// Add-ons and repos are a union: what is installed here stays as it is.
    private static func restoreExtras(_ extras: ShioriExtras, db: Database) throws {
        for addon in extras.stremioAddons where !addon.transportURL.isEmpty {
            try StremioAddonRecord(
                transportURL: addon.transportURL,
                manifestJSON: addon.manifestJSON,
                position: addon.position,
                enabled: addon.enabled,
                addedAt: addon.addedAt
            ).insert(db, onConflict: .ignore)
        }
        for repo in extras.mediaSourceRepos where !repo.url.isEmpty {
            try MediaSourceRepoRecord(
                url: repo.url,
                name: repo.name,
                kind: repo.kind.isEmpty ? "shiori" : repo.kind,
                signingKey: repo.signingKey
            ).insert(db, onConflict: .ignore)
        }
    }
}
