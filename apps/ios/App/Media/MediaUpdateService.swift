import Foundation
import MangaData
import MediaRuntime
import Observation

/// A library title that got new episodes in a refresh.
struct UpdatedMedia: Sendable, Equatable {
    struct Episode: Sendable, Equatable {
        var id: Int64
        var number: Double
        var name: String
    }

    var mediaID: Int64
    var title: String
    var coverURL: String?
    /// Newest (highest number) first.
    var episodes: [Episode]
    /// Anime notifications use the English title when "English titles" is on.
    var kind: MediaKind = .anime
}

/// The pure rules of episode updates, kept apart from the service so they can be tested.
enum MediaUpdateDiff {
    /// Episode urls in `incoming` that are not stored. A first sync (nothing stored) has none: the list a title
    /// arrives with is never "new".
    static func newEpisodeURLs(stored: [String], incoming: [String]) -> [String] {
        guard !stored.isEmpty else { return [] }
        let known = Set(stored)
        var seen: Set<String> = []
        return incoming.filter { !known.contains($0) && seen.insert($0).inserted }
    }

    /// Whether an automatic refresh may run: never run before, or `interval` has passed.
    static func isDue(last: Double, interval: TimeInterval, now: Date = Date()) -> Bool {
        last <= 0 || now.timeIntervalSince1970 - last >= interval
    }

    /// The episodes a refresh stored at `fetchedAt`, newest first.
    static func added(_ episodes: [MediaEpisodeRecord], fetchedAt: Millis) -> [UpdatedMedia.Episode] {
        episodes.filter { $0.dateFetch == fetchedAt }
            .sorted { $0.episodeNumber > $1.episodeNumber }
            .compactMap { episode in
                episode.id.map { UpdatedMedia.Episode(id: $0, number: episode.episodeNumber, name: episode.name) }
            }
    }
}

/// Refreshes the media library's episode lists from their sources, like the manga `LibraryUpdater`: sources in
/// parallel, each source's titles one at a time. Runs on launch and on returning to the foreground at most every
/// `minimumInterval`, in the background refresh task, and on pull-to-refresh (which ignores the interval).
@MainActor
@Observable
final class MediaUpdateService {
    enum Trigger {
        case launch, foreground, background, manual

        /// Automatic runs announce new episodes with a notification; a pull-to-refresh shows them on screen.
        var isAutomatic: Bool {
            self != .manual
        }
    }

    /// Asks a title's source for its detail and episodes; nil when the source isn't installed.
    typealias Fetcher = @MainActor (MediaRecord) async throws -> (MediaDetail, [MediaEpisode])?

    static let shared = MediaUpdateService()
    static let minimumInterval: TimeInterval = 6 * 3600
    static let lastRunKey = "media_update_last_run"

    private(set) var isRunning = false
    private(set) var failures: [String] = []
    @ObservationIgnored let defaults: UserDefaults
    @ObservationIgnored private var running: Task<[UpdatedMedia], Never>?

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    var lastRun: Double {
        defaults.double(forKey: Self.lastRunKey)
    }

    /// An automatic refresh, when the media feature is on and the last one is long enough ago.
    func refreshIfDue(app: AppModel, preferences: AppPreferences, trigger: Trigger) async {
        guard MediaModeStore.shared.featureEnabled,
              MediaUpdateDiff.isDue(last: lastRun, interval: Self.minimumInterval) else { return }
        _ = await refresh(app: app, preferences: preferences, trigger: trigger)
    }

    /// Whether an automatic refresh may post new-episode notifications: an automatic trigger, automatic updates on
    /// (the manga interval; 0 is manual only), and the media notifications toggle on. Pure, so the tests cover it.
    static func shouldPostNotifications(trigger: Trigger, preferences: AppPreferences) -> Bool {
        trigger.isAutomatic && preferences.libraryUpdateInterval > 0 && preferences.mediaUpdateNotifications
    }

    /// Refreshes every library title now. A run already going is joined instead of starting another.
    @discardableResult
    func refresh(
        app: AppModel,
        preferences: AppPreferences,
        trigger: Trigger,
        fetcher: Fetcher? = nil
    ) async -> [UpdatedMedia] {
        if let running {
            return await running.value
        }
        let fetch = fetcher ?? Self.liveFetcher(app: app)
        let task = Task { await self.run(database: app.database, fetch: fetch) }
        running = task
        isRunning = true
        let results = await task.value
        running = nil
        isRunning = false
        defaults.set(Date().timeIntervalSince1970, forKey: Self.lastRunKey)
        if !results.isEmpty {
            MediaModeStore.shared.libraryChanged()
            if Self.shouldPostNotifications(trigger: trigger, preferences: preferences) {
                await MediaUpdateNotifier.post(results)
            }
        }
        return results
    }

    static func liveFetcher(app: AppModel) -> Fetcher {
        { media in
            await app.media.start()
            // AniList-backed titles get their newly aired episodes too.
            if media.sourceID == MediaRecord.anilistSourceID {
                guard let id = AniListTitle.id(of: media.url),
                      let entry = try await AniListCatalogClient.shared.media(id: id) else { return nil }
                let zip = await AniZipClient.shared.mappings(for: [MediaExternalProvider.anilist: String(id)])
                let detail = AniListTitle.detail(
                    entry,
                    extras: zip?.extras ?? [:],
                    english: TitleAliases.shared.englishOn
                )
                return (detail, detail.episodes)
            }
            guard let host = await app.media.host(for: media.sourceID) else { return nil }
            return try await MediaUpdateStore.fetch(host: host, url: media.url)
        }
    }

    private func run(database: AppDatabase, fetch: @escaping Fetcher) async -> [UpdatedMedia] {
        failures = []
        let library = await (try? database.mediaLibrary()) ?? []
        let bySource = Dictionary(grouping: library.map(\.media), by: \.sourceID)
        let tasks = bySource.values.map { titles in
            Task { await self.update(titles, database: database, fetch: fetch) }
        }
        var results: [UpdatedMedia] = []
        for task in tasks {
            results += await task.value
        }
        return results.sorted { $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending }
    }

    private func update(
        _ titles: [MediaRecord],
        database: AppDatabase,
        fetch: @escaping Fetcher
    ) async -> [UpdatedMedia] {
        var results: [UpdatedMedia] = []
        for media in titles {
            guard !Task.isCancelled, let id = media.id else { continue }
            do {
                guard let fetched = try await fetch(media), !fetched.1.isEmpty else { continue }
                let (detail, list) = fetched
                let now = Millis.now
                let target = MediaTarget(
                    sourceID: media.sourceID,
                    url: media.url,
                    title: media.title,
                    coverURL: media.thumbnailURL,
                    kind: media.kind
                )
                let stored = try await MediaUpdateStore.store(
                    detail,
                    episodes: list,
                    target: target,
                    database: database,
                    now: now
                )
                guard stored.added > 0 else { continue }
                let episodes = try await database.episodes(mediaID: id)
                results.append(UpdatedMedia(
                    mediaID: id,
                    title: stored.media.title,
                    coverURL: stored.media.thumbnailURL,
                    episodes: MediaUpdateDiff.added(episodes, fetchedAt: now),
                    kind: stored.media.kind
                ))
            } catch {
                failures.append("\(media.title): \(error.localizedDescription)")
            }
        }
        return results
    }
}
