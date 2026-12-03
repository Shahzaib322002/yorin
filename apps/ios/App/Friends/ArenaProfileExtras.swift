import Foundation
import MangaData
import Observation
import os

/// v5 profile data: everyone's library stats and each player's activity feed, plus publishing
/// my own library stats (on foreground at most every 30 minutes, and after an upload).
@MainActor
@Observable
final class ArenaProfileExtras {
    static let shared = ArenaProfileExtras()

    /// One player's loaded activity.
    struct Feed: Equatable {
        var rows: [FeedRow] = []
        var loading = false
        /// The server has nothing older.
        var exhausted = false
        var failed = false
    }

    static let publishedKey = "friends_stats_published_at"
    nonisolated static let throttle: TimeInterval = 30 * 60
    static let pageSize = 100

    private(set) var stats: [String: ProfileStatsRow] = [:]
    private(set) var feeds: [String: Feed] = [:]

    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private var publishing = false
    @ObservationIgnored private let serviceProvider: @MainActor () -> (any ArenaExtrasService)?
    private static let logger = Logger(subsystem: "Tachiyomi", category: "friends")

    init(
        defaults: UserDefaults = .standard,
        service: @escaping @MainActor () -> (any ArenaExtrasService)? = {
            FriendsStore.shared.service as? any ArenaExtrasService
        }
    ) {
        self.defaults = defaults
        serviceProvider = service
    }

    // MARK: Library stats

    /// Whether a publish is due: forced, or 30 minutes since the last one.
    nonisolated static func due(last: Date?, now: Date, force: Bool) -> Bool {
        guard !force, let last else { return true }
        return now.timeIntervalSince(last) >= throttle || now < last
    }

    /// Computes and upserts my library stats when due.
    func publish(app: AppModel, me: String, force: Bool, now: Date = Date()) async {
        guard let service = serviceProvider(), !publishing else { return }
        let last = defaults.object(forKey: Self.publishedKey) as? Date
        guard Self.due(last: last, now: now, force: force) else { return }
        publishing = true
        defer { publishing = false }
        do {
            let payload = try await Self.collect(app: app)
            try await service.saveStats(payload)
            defaults.set(now, forKey: Self.publishedKey)
            stats[me] = ProfileStatsRow(userID: me, stats: payload, updatedAt: now)
        } catch {
            Self.logger.error("Stats upload failed: \(error.localizedDescription, privacy: .public)")
        }
    }

    /// The numbers of the Statistics screen, in the shared shape.
    static func collect(app: AppModel) async throws -> LibraryStatsPayload {
        let library = try await app.database.library()
        var names: [Int64: String] = [:]
        for source in Set(library.map(\.manga.source)) {
            names[source] = await app.sourceName(id: source)
        }
        let totals = try await app.database.libraryStats()
        let readMillis = try await app.database.readingLog().reduce(Millis(0)) { $0 + $1.timeRead }
        let root = DownloadPaths.root()
        let downloaded = await Task.detached(priority: .utility) {
            DownloadedLibrary.scan(root: root).reduce(0) { $0 + $1.chapters.count }
        }.value
        var payload = LibraryStatsPayload.make(LibraryStatsPayload.Input(
            library: library,
            sourceNames: names,
            localSourceID: LocalSource.sourceID,
            stats: totals,
            readMillis: readMillis,
            downloadedChapters: downloaded,
            app: FriendsProfile.appName,
            appVersion: Bundle.main.shortVersion,
            trackersLoggedIn: TrackerID.mangaTrackers.count { app.tracking.isLoggedIn($0) }
        ))
        payload.timezone = TimeZone.current.identifier
        return payload
    }

    /// Loads a player's published stats.
    func loadStats(user: String) async {
        guard let service = serviceProvider() else { return }
        do {
            if let row = try await service.stats(users: [user]).first {
                stats[user] = row
            }
        } catch {
            Self.logger.error("Stats load failed: \(error.localizedDescription, privacy: .public)")
        }
    }

    // MARK: Activity

    /// Loads the newest page (`reset`) or the next older one.
    func loadFeed(user: String, reset: Bool) async {
        guard let service = serviceProvider() else { return }
        var feed = feeds[user] ?? Feed()
        guard !feed.loading, reset || !feed.exhausted else { return }
        let before = reset ? nil : feed.rows.last?.readAt
        feed.loading = true
        feeds[user] = feed
        do {
            let page = try await service.playerFeed(user: user, before: before, limit: Self.pageSize)
            feed.rows = Self.merge(reset ? [] : feed.rows, page)
            feed.exhausted = page.count < Self.pageSize
            feed.failed = false
        } catch {
            Self.logger.error("Feed load failed: \(error.localizedDescription, privacy: .public)")
            feed.failed = true
        }
        feed.loading = false
        feeds[user] = feed
    }

    /// Older rows appended, duplicates (same time, series and chapter) dropped, newest first.
    nonisolated static func merge(_ rows: [FeedRow], _ page: [FeedRow]) -> [FeedRow] {
        var seen = Set(rows.map(identity))
        return (rows + page.filter { seen.insert(identity($0)).inserted }).sorted { $0.readAt > $1.readAt }
    }

    private nonisolated static func identity(_ row: FeedRow) -> String {
        "\(row.readAt.timeIntervalSince1970)|\(row.seriesTitle)|\(row.chapterName ?? "")|\(row.chapterNumber ?? -1)"
    }
}
