import Foundation
import MangaData
import MediaCore
import MediaRuntime

@MainActor
extension AnimeImportService {
    static func live(app: AppModel) -> AnimeImportService {
        let database = app.database
        let tracking = app.mediaTracking
        return AnimeImportService(
            list: { tracker in try await tracking.service.list(tracker) },
            existing: { entry in
                for (provider, value) in AnimeImportLogic.externalIDs(entry) {
                    if let id = await (try? database.media(provider: provider, externalID: value))?.first?.id {
                        return id
                    }
                }
                return nil
            },
            sources: {
                await app.media.start()
                return app.media.sources(for: .anime).map(\.id)
            },
            search: { sourceID, query in
                guard let host = await app.media.host(for: sourceID) else { return [] }
                return try await host.search(query: query)
            },
            malID: { sourceID, url in
                guard let host = await app.media.host(for: sourceID) else { return nil }
                return try? await host.getDetail(url: url).malId
            },
            create: { entry, match in
                var record = MediaRecord(
                    kind: .anime, sourceID: match.sourceID, url: match.item.url, title: match.item.title
                )
                record.thumbnailURL = match.item.cover ?? entry.cover
                let saved = try await database.networkToLocalMedia(record)
                guard let id = saved.id else { throw TrackerError.api("Couldn't save \(entry.title).") }
                try await database.setExternalIDs(mediaID: id, AnimeImportLogic.externalIDs(entry))
                return id
            },
            link: { entry, mediaID in
                let category = try await Self.categoryID(for: entry.status.libraryCategory, database: database)
                if try await database.media(id: mediaID)?.favorite == true {
                    try await database.setMediaCategories(mediaID: mediaID, [category])
                } else {
                    try await database.setMediaFavorite(mediaID: mediaID, true, categories: [category])
                }
                try await database.saveMediaTrack(entry.record(mediaID: mediaID))
                tracking.store.update(mediaID: mediaID, trackerID: entry.tracker.rawValue) {
                    $0.remoteUpdatedAt = entry.updatedAt
                    $0.lastSyncedAt = .now
                    $0.airing = entry.airing
                }
                tracking.bump()
            }
        )
    }

    /// The default status category's id, creating it when missing.
    static func categoryID(for status: MediaStatus, database: AppDatabase) async throws -> Int64 {
        var categories = try await database.mediaCategories()
        if !categories.contains(where: { $0.name == status.rawValue }) {
            // All five at once, so the library's first-visit defaults stay complete and in order.
            for missing in MediaLibraryGrouping.missingDefaults(in: categories) {
                _ = try await database.createMediaCategory(named: missing.rawValue)
            }
            categories = try await database.mediaCategories()
        }
        guard let id = categories.first(where: { $0.name == status.rawValue })?.id else {
            throw TrackerError.api("Couldn't create the \(status.rawValue) category.")
        }
        return id
    }
}
