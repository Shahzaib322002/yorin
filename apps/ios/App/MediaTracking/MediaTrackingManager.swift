import Foundation
import MangaData
import MediaCore
import Observation

/// Keeps media library entries in step with their trackers (anime on AniList, MyAnimeList and Kitsu; movies and
/// shows on Trakt and Simkl, by `TrackerScope`), on the shared logins: binding, sending each watched episode (forward
/// only, with the status rules), a persistent retry queue, Undo, the
/// two-way pull with its catch-up offer, and score sync. Rows live in `media_track`; the rest in
/// `MediaTrackSyncStore`. The pull, score and import halves are in the extensions.
@MainActor
@Observable
final class MediaTrackingManager {
    enum Keys {
        static let updateMode = "media_tracking_update_mode"
    }

    /// A previous state to put back: the rows as they were before an episode was sent.
    struct UndoRecord {
        let mediaID: Int64
        let previous: [MediaTrackRecord]
    }

    /// "AniList says you're at E7. Mark 1–7 watched?" for one media.
    struct CatchUpOffer: Equatable {
        let tracker: TrackerID
        let progress: Int
        let episodeIDs: [Int64]
        var kind: MediaKind = .anime

        /// "AniList says you're at E7. Mark 1–7 watched?", "Trakt is at S2E3".
        var message: String {
            kind == .tv || kind == .movie
                ? TVTrackRules.catchUpMessage(tracker: tracker, kind: kind, progress: progress)
                : MediaTrackRules.catchUpMessage(tracker: tracker, progress: progress)
        }
    }

    /// "Update trackers after watching". Default Always.
    var updateMode: MediaTrackUpdateMode {
        didSet { defaults.set(updateMode.rawValue, forKey: Keys.updateMode) }
    }

    /// Goes up whenever a row, a sync state or an offer changes, for chips, badges and the sheet.
    private(set) var revision = 0
    private(set) var syncing: Set<String> = []
    var catchUpOffers: [Int64: CatchUpOffer] = [:]
    /// A media whose page should open the tracking sheet (the first-play prompt found no id to bind with).
    var sheetRequest: Int64?
    let toasts = MediaTrackToastCenter()
    /// "Track your library" → Anime; owned here so it keeps going while the page is closed.
    let importer = AnimeListImporter()

    @ObservationIgnored var service: AnimeTrackerService
    @ObservationIgnored let database: AppDatabase
    @ObservationIgnored let store: MediaTrackSyncStore
    @ObservationIgnored let defaults: UserDefaults
    @ObservationIgnored var now: () -> Millis = { .now }
    /// What to do when a tracker is further along: the manga option, shared.
    @ObservationIgnored var readSyncMode: @MainActor () -> TrackerReadSyncMode = { .ask }
    @ObservationIgnored var lastPulled: [Int64: Millis] = [:]
    @ObservationIgnored var retryTask: Task<Void, Never>?
    @ObservationIgnored var mappingCache: [Int64: AniZipMappings] = [:]
    /// Each media's kind, read once from its `media` row.
    @ObservationIgnored var kindCache: [Int64: MediaKind] = [:]

    init(
        database: AppDatabase,
        service: AnimeTrackerService,
        store: MediaTrackSyncStore = MediaTrackSyncStore(),
        defaults: UserDefaults = .standard
    ) {
        self.database = database
        self.service = service
        self.store = store
        self.defaults = defaults
        updateMode = defaults.string(forKey: Keys.updateMode).flatMap(MediaTrackUpdateMode.init(rawValue:)) ?? .always
    }

    /// Every media tracker that is logged in, anime and Movies & TV.
    var allLoggedInTrackers: [TrackerID] {
        (TrackerID.animeTrackers + TrackerID.tvTrackers).filter { service.isLoggedIn($0) }
    }

    /// The trackers a kind of title uses (`TrackerScope`).
    func trackers(for kind: MediaKind) -> [TrackerID] {
        TrackerScope.trackers(for: kind)
    }

    func loggedInTrackers(for kind: MediaKind) -> [TrackerID] {
        trackers(for: kind).filter { service.isLoggedIn($0) }
    }

    /// The media's kind from its row (anime when it can't be read).
    func kind(mediaID: Int64) async -> MediaKind {
        if let cached = kindCache[mediaID] {
            return cached
        }
        guard let media = await (try? database.media(id: mediaID)) else { return .anime }
        kindCache[mediaID] = media.kind
        return media.kind
    }

    /// How many trackers the title is tracked on, in its kind's scope: the action tile's "2 trackers".
    func trackedCount(mediaID: Int64) async -> Int {
        await tracks(mediaID: mediaID).count
    }

    func bump() {
        revision += 1
    }

    // MARK: State

    func state(mediaID: Int64, trackerID: Int) -> MediaTrackSyncState {
        if syncing.contains(MediaTrackSyncData.key(mediaID: mediaID, trackerID: trackerID)) {
            return .syncing
        }
        let meta = store.meta(mediaID: mediaID, trackerID: trackerID)
        if let failure = meta.failure {
            if meta.needsLogin {
                return .failed(failure, needsLogin: true)
            }
            return store.data.queue.contains(mediaID: mediaID, trackerID: trackerID)
                ? .queued : .failed(failure, needsLogin: false)
        }
        return store.data.queue.contains(mediaID: mediaID, trackerID: trackerID) ? .queued : .synced
    }

    /// The media's links in its kind's scope. A link of the wrong kind (a movie bound to AniList by an older build)
    /// is ignored here and everywhere that reads through this, but stays in the database.
    func tracks(mediaID: Int64) async -> [MediaTrackRecord] {
        let all = await (try? database.mediaTracks(mediaID: mediaID)) ?? []
        return await TrackerScope.scoped(all, kind: kind(mediaID: mediaID))
    }

    /// Ids for the media from the source and ani.zip (fetched once, cached 7 days).
    func externalIDs(mediaID: Int64) async -> [String: String] {
        var ids = await (try? database.externalIDs(mediaID: mediaID)) ?? [:]
        let kind = await kind(mediaID: mediaID)
        if kind != .anime {
            // A Stremio / Cinemeta item's IMDb id is in its url (`series/tt0944947`).
            if ids["imdb"] == nil, let media = await (try? database.media(id: mediaID)),
               let last = media.url.split(separator: "/").last, last.hasPrefix("tt") {
                ids["imdb"] = String(last)
            }
            return ids
        }
        if let mappings = await mappings(mediaID: mediaID, ids: ids) {
            var added: [String: String] = [:]
            for (provider, value) in mappings.ids where ids[provider] == nil {
                ids[provider] = value
                added[provider] = value
            }
            if !added.isEmpty {
                try? await database.setExternalIDs(mediaID: mediaID, added)
            }
        }
        return ids
    }

    func mappings(mediaID: Int64, ids: [String: String]? = nil) async -> AniZipMappings? {
        if let cached = mappingCache[mediaID] {
            return cached
        }
        guard await kind(mediaID: mediaID) == .anime else { return nil }
        var known = ids ?? [:]
        if ids == nil {
            known = await (try? database.externalIDs(mediaID: mediaID)) ?? [:]
        }
        if known["anilist"] == nil, known["mal"] == nil {
            for track in await tracks(mediaID: mediaID) {
                if track.trackerID == TrackerID.aniList.rawValue {
                    known["anilist"] = String(track.remoteID)
                } else if track.trackerID == TrackerID.myAnimeList.rawValue {
                    known["mal"] = String(track.remoteID)
                }
            }
        }
        guard let mappings = await service.mappings(known) else { return nil }
        mappingCache[mediaID] = mappings
        return mappings
    }

    // MARK: Binding

    /// Links the media to a tracker entry: reuses the user's list entry if there is one, otherwise adds it as
    /// Watching at the episodes already watched here, or Plan to watch when none are.
    @discardableResult
    func bind(_ media: TrackerMedia, mediaID: Int64) async throws -> MediaTrackRecord {
        let kind = await kind(mediaID: mediaID)
        guard TrackerScope.allows(media.tracker, kind: kind) else {
            throw TrackerError.api(kind == .anime ? "\(media.tracker.name) tracks movies and shows, not anime."
                : "\(media.tracker.name) tracks anime, not movies and shows.")
        }
        if TrackerID.tvTrackers.contains(media.tracker) {
            return try await bindTV(media, mediaID: mediaID, kind: kind)
        }
        var track: MediaTrackRecord
        if let existing = try await service.findEntry(media.id, media.tracker) {
            track = existing.record(mediaID: mediaID)
            store.update(mediaID: mediaID, trackerID: media.tracker.rawValue) {
                $0.remoteUpdatedAt = existing.updatedAt
                $0.airing = existing.airing
            }
        } else {
            track = MediaTrackRecord(mediaID: mediaID, trackerID: media.tracker.rawValue, remoteID: media.id)
            track.title = media.title
            track.totalEpisodes = media.chapters ?? 0
            track.remoteURL = media.url
            let watched = await watchedEpisode(mediaID: mediaID, entryCount: track.totalEpisodes)
            track.lastEpisodeSeen = Double(watched)
            track.status = (watched > 0 ? AnimeStatus.watching : .planToWatch).stored(for: media.tracker)
            if watched > 0 {
                track.startDate = now()
            }
            let (saved, _) = try await service.save(track)
            track = saved
        }
        try await database.saveMediaTrack(track)
        let provider = media.tracker == .aniList ? "anilist" : media.tracker == .myAnimeList ? "mal" : "kitsu"
        let animeID = media.tracker == .kitsu ? (track.kitsuAnimeID ?? media.id) : media.id
        var ids = [provider: String(animeID)]
        if let malID = media.malID {
            ids["mal"] = String(malID)
        }
        try? await database.setExternalIDs(mediaID: mediaID, ids)
        markSynced(mediaID: mediaID, trackerID: media.tracker.rawValue)
        bump()
        return track
    }

    /// Binds every logged-in tracker it can from the source's MAL / AniList id or ani.zip, without a search.
    /// Returns the trackers bound; empty means the search sheet is needed.
    @discardableResult
    func autoBind(mediaID: Int64) async -> [TrackerID] {
        let kind = await kind(mediaID: mediaID)
        let bound = await Set(tracks(mediaID: mediaID).compactMap(\.tracker))
        let wanted = loggedInTrackers(for: kind).filter { !bound.contains($0) }
        guard !wanted.isEmpty else { return [] }
        let ids = await externalIDs(mediaID: mediaID)
        if kind != .anime {
            return await autoBindTV(mediaID: mediaID, kind: kind, trackers: wanted, ids: ids)
        }
        var aniList: AniListAnime?
        let aniListID = ids["anilist"].flatMap { Int64($0) }
        let malID = ids["mal"].flatMap { Int64($0) }
        if aniListID != nil || malID != nil {
            aniList = try? await service.aniListAnime(aniListID, aniListID == nil ? malID : nil)
        }
        var done: [TrackerID] = []
        for tracker in wanted {
            let media: TrackerMedia? = switch tracker {
            case .aniList:
                aniList?.media
            case .myAnimeList:
                (malID ?? aniList?.idMal).map { id in
                    TrackerMedia(
                        tracker: .myAnimeList, id: id, title: aniList?.title ?? "", cover: aniList?.cover,
                        format: nil, status: nil, chapters: aniList?.episodes, summary: nil,
                        url: "https://myanimelist.net/anime/\(id)"
                    )
                }
            case .kitsu:
                ids["kitsu"].flatMap { Int64($0) }.map { id in
                    TrackerMedia(
                        tracker: .kitsu, id: id, title: aniList?.title ?? "", cover: aniList?.cover,
                        format: nil, status: nil, chapters: aniList?.episodes, summary: nil,
                        url: KitsuAPI.animeURL(id)
                    )
                }
            default:
                nil
            }
            guard let media else { continue }
            if await (try? bind(media, mediaID: mediaID)) != nil {
                done.append(tracker)
            }
        }
        return done
    }

    /// Unlinks, optionally removing the entry from the tracker too.
    func remove(_ track: MediaTrackRecord, fromTracker: Bool) async throws {
        if fromTracker {
            try await service.remove(track)
        }
        try await database.deleteMediaTrack(mediaID: track.mediaID, trackerID: track.trackerID)
        store.removeMeta(mediaID: track.mediaID, trackerID: track.trackerID)
        bump()
    }

    /// The highest tracker episode watched here (a season code for TV, 1 for a watched movie).
    func watchedEpisode(mediaID: Int64, entryCount: Int) async -> Int {
        let episodes = await (try? database.episodes(mediaID: mediaID)) ?? []
        let kind = await kind(mediaID: mediaID)
        if kind == .tv || kind == .movie {
            return episodes.filter(\.seen).compactMap { TVEpisodeCode.of(kind: kind, episode: $0) }.max() ?? 0
        }
        let mapper = await mappings(mediaID: mediaID)?.mapper
        return episodes.filter(\.seen).compactMap {
            MediaTrackRules.trackerEpisode(sourceNumber: $0.episodeNumber, mapper: mapper, entryCount: entryCount)
        }.max() ?? 0
    }

    // MARK: Editing

    /// A change from the tracking sheet: saved here, then sent (queued when it can't be).
    func update(_ track: MediaTrackRecord) async {
        _ = try? await database.saveMediaTrack(track)
        store.update(mediaID: track.mediaID, trackerID: track.trackerID) { $0.localUpdatedAt = now() }
        bump()
        _ = await push(track)
    }

    // MARK: Pushing

    /// Sends one row. Success clears its failure and queue item; a failure queues it (transient), or marks it
    /// failed (login, rejected). Returns the failure, nil on success.
    @discardableResult
    func push(_ track: MediaTrackRecord) async -> MediaTrackFailure? {
        guard let tracker = track.tracker else { return nil }
        let key = MediaTrackSyncData.key(mediaID: track.mediaID, trackerID: track.trackerID)
        guard service.isLoggedIn(tracker) else {
            fail(track, .login(TrackerError.loginExpired(tracker).localizedDescription))
            return .login(TrackerError.notLoggedIn.localizedDescription)
        }
        syncing.insert(key)
        bump()
        defer {
            syncing.remove(key)
            bump()
        }
        do {
            var (saved, updatedAt) = try await service.save(track)
            // Dates sent as -1 (cleared) are stored as unset.
            saved.startDate = max(saved.startDate, 0)
            saved.finishDate = max(saved.finishDate, 0)
            _ = try? await database.saveMediaTrack(saved)
            markSynced(mediaID: track.mediaID, trackerID: track.trackerID, remoteUpdatedAt: updatedAt)
            return nil
        } catch {
            let failure = MediaTrackFailure(error)
            fail(track, failure)
            return failure
        }
    }

    func markSynced(mediaID: Int64, trackerID: Int, remoteUpdatedAt: Millis? = nil) {
        let time = now()
        store.update(mediaID: mediaID, trackerID: trackerID) {
            $0.failure = nil
            $0.needsLogin = false
            $0.lastSyncedAt = max(time, $0.localUpdatedAt)
            if let remoteUpdatedAt, remoteUpdatedAt > 0 {
                $0.remoteUpdatedAt = remoteUpdatedAt
            }
        }
        store.changeQueue { $0.remove(mediaID: mediaID, trackerID: trackerID) }
    }

    private func fail(_ track: MediaTrackRecord, _ failure: MediaTrackFailure) {
        store.update(mediaID: track.mediaID, trackerID: track.trackerID) {
            $0.failure = failure.message
            if case .login = failure {
                $0.needsLogin = true
            } else {
                $0.needsLogin = false
            }
        }
        switch failure {
        case .transient, .login:
            store.changeQueue { $0.failed(mediaID: track.mediaID, trackerID: track.trackerID, now: now()) }
            scheduleRetry()
        case .rejected:
            store.changeQueue { $0.remove(mediaID: track.mediaID, trackerID: track.trackerID) }
        }
    }

    // MARK: Retry queue

    /// Sends what's due (or everything for `mediaID`, or all with `force`); logins that are gone wait.
    func processQueue(mediaID: Int64? = nil, force: Bool = false) async {
        let time = now()
        let items = store.data.queue.items.filter { item in
            (mediaID == nil || item.mediaID == mediaID) && (force || mediaID != nil || item.nextAttemptAt <= time)
        }
        for item in items {
            guard let tracker = TrackerID(rawValue: item.trackerID), service.isLoggedIn(tracker) else { continue }
            guard let track = await tracks(mediaID: item.mediaID).first(where: { $0.trackerID == item.trackerID })
            else {
                store.changeQueue { $0.remove(mediaID: item.mediaID, trackerID: item.trackerID) }
                continue
            }
            await push(track)
        }
        bump()
    }

    /// Retry from a failed chip.
    func retry(mediaID: Int64, trackerID: Int) async {
        guard let track = await tracks(mediaID: mediaID).first(where: { $0.trackerID == trackerID }) else { return }
        await push(track)
    }

    /// Wakes up when the next queued item is due, while the app runs.
    func scheduleRetry() {
        retryTask?.cancel()
        guard let next = store.data.queue.nextAttempt else { return }
        let wait = max(Double(next - now()) / 1000, 1)
        retryTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(wait))
            guard !Task.isCancelled, let self else { return }
            await processQueue()
            scheduleRetry()
        }
    }
}
