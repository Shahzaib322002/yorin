import Foundation
import GRDB
import MangaCore

/// What a backup includes besides manga.
public struct MediaBackupOptions: Sendable, Equatable {
    /// Every episode, not only those with state (seen, bookmark, filler, a position or history).
    public var fullEpisodeLists = false
    /// Media source names by id, for top-level 503 (media sources have no table of names).
    public var mediaSourceNames: [Int64: String] = [:]
    /// Media settings from the app's preferences, for `ShioriExtras.settings`.
    public var settings: [BackupSetting] = []
    /// Novels (7701–7703) and the novel plugin repos go in the backup.
    public var includeNovels = true
    /// Every chapter of a novel, not only those with state (read, bookmark, locator, progress or history).
    public var fullChapterLists = false
    /// Novel source names by id, for top-level 7703.
    public var novelSourceNames: [Int64: String] = [:]
    /// The Binge queue for top-level 7704, in order (the app holds it, not the database).
    public var queue: [BackupQueueEntry] = []
    /// The manga source repos for `ShioriExtras.mangaRepos` (the app keeps them in its preferences).
    public var mangaRepos: [BackupMangaSourceRepo] = []

    public init(
        fullEpisodeLists: Bool = false,
        mediaSourceNames: [Int64: String] = [:],
        settings: [BackupSetting] = [],
        includeNovels: Bool = true,
        fullChapterLists: Bool = false,
        novelSourceNames: [Int64: String] = [:],
        queue: [BackupQueueEntry] = [],
        mangaRepos: [BackupMangaSourceRepo] = []
    ) {
        self.fullEpisodeLists = fullEpisodeLists
        self.mediaSourceNames = mediaSourceNames
        self.settings = settings
        self.includeNovels = includeNovels
        self.fullChapterLists = fullChapterLists
        self.novelSourceNames = novelSourceNames
        self.queue = queue
        self.mangaRepos = mangaRepos
    }
}

public extension MediaRecord {
    /// The source id of Stremio items: `md5("stremio/all/1")`, as any Tachiyomi source id.
    static let stremioSourceID = SourceID.generate(name: "stremio", lang: "all", versionId: 1)

    /// Stremio items keep `type/id` (`series/tt0944947`) as their url.
    var stremioRef: BackupStremioRef? {
        guard sourceID == Self.stremioSourceID, let slash = url.firstIndex(of: "/") else { return nil }
        return BackupStremioRef(type: String(url[..<slash]), id: String(url[url.index(after: slash)...]))
    }
}

extension AppDatabase {
    /// Adds the media library, its categories and sources, and the extras to a backup.
    static func addMedia(to backup: inout Backup, options: MediaBackupOptions, db: Database) throws {
        let categories = try MediaCategoryRecord.order(MediaCategoryRecord.CodingKeys.order).fetchAll(db)
        let orderByID = Dictionary(
            categories.compactMap { category in category.id.map { ($0, category.order) } },
            uniquingKeysWith: { first, _ in first }
        )
        backup.animeCategories = categories.map {
            BackupCategory(name: $0.name, order: $0.order, flags: $0.flags, id: $0.id ?? 0)
        }
        let library = try MediaRecord.filter(MediaRecord.CodingKeys.favorite == true)
            .order(MediaRecord.CodingKeys.id)
            .fetchAll(db)
        let ids = Set(library.compactMap(\.id))
        var sourceIDs = Set<Int64>()
        for media in library {
            guard let mediaID = media.id else { continue }
            sourceIDs.insert(media.sourceID)
            var entry = try backupEntry(for: media, id: mediaID, orderByID: orderByID, options: options, db: db)
            if let parent = entry.parentID, !ids.contains(parent) {
                entry.parentID = nil
            }
            backup.anime.append(entry)
        }
        backup.animeSources = sourceIDs.sorted().map {
            BackupAnimeSource(name: options.mediaSourceNames[$0] ?? "", sourceID: $0)
        }
        if options.includeNovels {
            try addNovels(to: &backup, options: options, db: db)
        }
        backup.queue = options.queue
        backup.extras = try backupExtras(options: options, db: db)
    }

    /// Media in a backup written as it goes: `isLegacy = false` when there is media, then the
    /// library a page at a time (by id, as `addMedia`), its categories, its sources and the extras.
    /// Only one page of titles and the set of library ids are held at once.
    static func streamMedia(
        options: MediaBackupOptions,
        pageSize: Int,
        db: Database,
        emit: (Data) throws -> Void
    ) throws {
        let categories = try MediaCategoryRecord.order(MediaCategoryRecord.CodingKeys.order).fetchAll(db)
        let orderByID = Dictionary(
            categories.compactMap { category in category.id.map { ($0, category.order) } },
            uniquingKeysWith: { first, _ in first }
        )
        let library = MediaRecord.filter(MediaRecord.CodingKeys.favorite == true)
        let ids = try library.select(MediaRecord.CodingKeys.id, as: Int64.self).fetchSet(db)
        if !ids.isEmpty || !categories.isEmpty {
            try emit(BackupTopLevel.notLegacy())
        }
        var sourceIDs = Set<Int64>()
        var lastID = Int64.min
        while true {
            let page = try library.filter(MediaRecord.CodingKeys.id > lastID)
                .order(MediaRecord.CodingKeys.id)
                .limit(pageSize)
                .fetchAll(db)
            for media in page {
                guard let mediaID = media.id else { continue }
                sourceIDs.insert(media.sourceID)
                var entry = try backupEntry(for: media, id: mediaID, orderByID: orderByID, options: options, db: db)
                if let parent = entry.parentID, !ids.contains(parent) {
                    entry.parentID = nil
                }
                try emit(BackupTopLevel.anime(entry))
            }
            guard page.count == pageSize, let last = page.last?.id else { break }
            lastID = last
        }
        for category in categories {
            try emit(BackupTopLevel.animeCategory(
                BackupCategory(name: category.name, order: category.order, flags: category.flags, id: category.id ?? 0)
            ))
        }
        for sourceID in sourceIDs.sorted() {
            try emit(BackupTopLevel.animeSource(
                BackupAnimeSource(name: options.mediaSourceNames[sourceID] ?? "", sourceID: sourceID)
            ))
        }
        if options.includeNovels {
            try streamNovels(options: options, pageSize: pageSize, db: db, emit: emit)
        }
        try options.queue.forEach { try emit(BackupTopLevel.queue($0)) }
        if let extras = try backupExtras(options: options, db: db) {
            try emit(BackupTopLevel.extras(extras))
        }
    }

    /// Stremio add-ons, media, novel and manga repos and settings, or nil when there are none.
    private static func backupExtras(options: MediaBackupOptions, db: Database) throws -> ShioriExtras? {
        let extras = try ShioriExtras(
            stremioAddons: StremioAddonRecord.order(StremioAddonRecord.CodingKeys.position).fetchAll(db).map {
                BackupStremioAddon(
                    transportURL: $0.transportURL,
                    manifestJSON: $0.manifestJSON,
                    position: $0.position,
                    enabled: $0.enabled,
                    addedAt: $0.addedAt
                )
            },
            mediaSourceRepos: MediaSourceRepoRecord.order(MediaSourceRepoRecord.CodingKeys.url).fetchAll(db).map {
                BackupMediaSourceRepo(url: $0.url, name: $0.name, kind: $0.kind, signingKey: $0.signingKey)
            },
            settings: options.settings,
            novelRepos: options.includeNovels ? novelRepos(db: db) : [],
            mangaRepos: options.mangaRepos
        )
        return extras.isEmpty ? nil : extras
    }

    static func backupEntry(
        for media: MediaRecord,
        id mediaID: Int64,
        orderByID: [Int64: Int],
        options: MediaBackupOptions,
        db: Database
    ) throws -> BackupAnime {
        var entry = BackupAnime(source: media.sourceID, url: media.url)
        entry.title = media.title
        entry.description = media.description
        entry.genre = media.genres
        entry.status = media.status
        entry.thumbnailURL = media.thumbnailURL
        entry.dateAdded = media.dateAdded
        entry.favorite = media.favorite
        entry.episodeFlags = media.episodeFlags
        entry.viewerFlags = media.viewerFlags
        entry.updateStrategy = media.updateStrategy
        entry.backgroundURL = media.backgroundURL
        entry.id = mediaID
        entry.parentID = media.parentID
        entry.seasonNumber = media.seasonNumber
        entry.fetchType = media.fetchType
        entry.kind = media.kind.rawValue
        entry.year = media.year
        entry.stremioRef = media.stremioRef
        entry.externalIDs = try MediaExternalIDRecord
            .filter(MediaExternalIDRecord.CodingKeys.mediaID == mediaID)
            .order(MediaExternalIDRecord.CodingKeys.provider)
            .fetchAll(db)
            .map { BackupExternalID(provider: $0.provider, value: $0.value) }
        entry.categories = try Int64.fetchAll(
            db,
            sql: "SELECT category_id FROM media_categories WHERE media_id = ? ORDER BY category_id",
            arguments: [mediaID]
        ).compactMap { orderByID[$0] }
        entry.tracking = try MediaTrackRecord.filter(MediaTrackRecord.CodingKeys.mediaID == mediaID)
            .order(MediaTrackRecord.CodingKeys.trackerID)
            .fetchAll(db)
            .map(backupTrack)
        let history = try Row.fetchAll(db, sql: """
        SELECT e.url, h.last_seen, h.watch_duration_ms FROM media_history h
        JOIN media_episode e ON e._id = h.episode_id WHERE e.media_id = ? ORDER BY e.source_order
        """, arguments: [mediaID]).map { row in
            BackupHistory(url: row[0], lastRead: row[1], readDuration: row[2])
        }
        entry.history = history
        let watched = Set(history.map(\.url))
        entry.episodes = try MediaEpisodeRecord.filter(MediaEpisodeRecord.CodingKeys.mediaID == mediaID)
            .order(MediaEpisodeRecord.CodingKeys.sourceOrder)
            .fetchAll(db)
            .filter { options.fullEpisodeLists || $0.hasState || watched.contains($0.url) }
            .map(backupEpisode)
        return entry
    }

    private static func backupEpisode(_ episode: MediaEpisodeRecord) -> BackupEpisode {
        var backup = BackupEpisode(url: episode.url, name: episode.name)
        backup.scanlator = episode.scanlator
        backup.seen = episode.seen
        backup.bookmark = episode.bookmark
        backup.lastSecondSeen = episode.positionMs
        backup.totalSeconds = episode.durationMs
        backup.dateFetch = episode.dateFetch
        backup.dateUpload = episode.dateUpload
        backup.episodeNumber = Float(episode.episodeNumber)
        backup.sourceOrder = Int64(episode.sourceOrder)
        backup.fillermark = episode.filler
        backup.summary = episode.summary
        backup.previewURL = episode.previewURL
        backup.seasonNumber = episode.seasonNumber
        return backup
    }

    private static func backupTrack(_ track: MediaTrackRecord) -> BackupAnimeTracking {
        var backup = BackupAnimeTracking(syncID: track.trackerID)
        backup.libraryID = track.libraryID ?? 0
        backup.mediaID = track.remoteID
        backup.trackingURL = track.remoteURL
        backup.title = track.title
        backup.lastEpisodeSeen = Float(track.lastEpisodeSeen)
        backup.totalEpisodes = track.totalEpisodes
        backup.score = Float(track.score)
        backup.status = track.status
        backup.startedWatchingDate = track.startDate
        backup.finishedWatchingDate = track.finishDate
        backup.isPrivate = track.isPrivate
        return backup
    }
}
