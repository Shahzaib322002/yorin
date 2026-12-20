import BackgroundTasks
import ExtensionRuntime
import Foundation
import MangaCore
import MangaData
import Network
import Observation
import os
import UserNotifications

/// J2K's library update rules (`LibraryUpdateJob`): which manga are checked.
enum LibraryUpdateLogic {
    /// Never-checked manga first, then the ones checked longest ago; ties keep library order.
    static func oldestCheckedFirst(_ items: [LibraryManga], checked: [Int64: Double]) -> [LibraryManga] {
        items.enumerated()
            .sorted { lhs, rhs in
                let left = checked[lhs.element.id] ?? 0
                let right = checked[rhs.element.id] ?? 0
                return left == right ? lhs.offset < rhs.offset : left < right
            }
            .map(\.element)
    }

    /// The notification text J2K posts: how many new chapters, and for which series.
    static func summary(_ results: [(title: String, newChapters: Int)]) -> (title: String, body: String)? {
        let updated = results.filter { $0.newChapters > 0 }
        guard !updated.isEmpty else { return nil }
        let total = updated.reduce(0) { $0 + $1.newChapters }
        let title = total == 1 ? "1 new chapter" : "\(total) new chapters"
        let body = updated.prefix(5).map { "\($0.title) (\($0.newChapters))" }.joined(separator: ", ")
            + (updated.count > 5 ? " and \(updated.count - 5) more" : "")
        return (title, body)
    }
}

/// Runs library updates, like J2K's `LibraryUpdateJob`: sources in parallel, each source's manga
/// one at a time, new chapters synced, optionally downloaded, and summarised in a notification.
@MainActor
@Observable
final class LibraryUpdater {
    struct Progress: Equatable {
        var done: Int
        var total: Int
        var current: String
    }

    private(set) var progress: Progress?
    private(set) var failures: [String] = []
    private var task: Task<Void, Never>?
    /// Per-source work runs in its own tasks, so cancelling is a flag they check.
    private var cancelled = false

    /// The media kinds whose library the refresh covers: Anime and Movies & TV, each only while its mode is on.
    static func mediaKinds(_ modes: ModeFlags) -> Set<MediaKind> {
        var kinds: Set<MediaKind> = []
        if modes.isOn(.anime) {
            kinds.insert(.anime)
        }
        if modes.isOn(.moviesTV) {
            kinds.formUnion([.tv, .movie, .other])
        }
        return kinds
    }

    static let backgroundTaskID = "app.yorin.ios.libraryUpdate"
    /// A longer run iOS grants while the phone is idle (usually overnight on the charger).
    static let processingTaskID = "app.yorin.ios.libraryUpdateFull"

    var isRunning: Bool {
        task != nil
    }

    /// Starts an update unless one is running. `categoryID` limits it to one category.
    func start(app: AppModel, preferences: AppPreferences, categoryID: Int64? = nil) {
        guard task == nil else { return }
        task = Task { [weak self] in
            await self?.run(app: app, preferences: preferences, categoryID: categoryID)
            self?.task = nil
        }
    }

    func cancel() {
        cancelled = true
        task?.cancel()
        task = nil
        progress = nil
    }

    /// The update itself; awaitable for background refresh.
    func run(
        app: AppModel,
        preferences: AppPreferences,
        categoryID: Int64? = nil,
        settings: LibraryUpdateSettings = .shared
    ) async {
        failures = []
        cancelled = false
        // Manga turned off in Settings › Modes: its library is not updated.
        let library = MediaModeStore.shared.modeFlags.isOn(.manga) ? await (try? app.database.library()) ?? [] : []
        let rules = await settings.rules(
            restrictions: preferences.libraryUpdateRestrictions,
            categoryID: categoryID,
            database: app.database
        )
        let tracks = rules.restricts(.trackerFinished) ? await (try? app.database.libraryTracks()) ?? [:] : [:]
        let candidates = LibraryUpdateLogic.candidates(library, rules: rules, tracks: tracks)
        progress = Progress(done: 0, total: candidates.count, current: "")
        // Least recently checked first: a background run is cut short after about 30 seconds,
        // so the next one carries on with the manga this one did not reach.
        let checked = UpdateCheckTimes.shared.all()
        let bySource = Dictionary(grouping: candidates, by: \.manga.source)
            .mapValues { LibraryUpdateLogic.oldestCheckedFirst($0, checked: checked) }
        var results: [UpdatedSeries] = []
        let healthBefore = app.health.snapshot()
        let autoDownload = await AutoDownloadGate.current(preferences: preferences)

        // One task per source, all on the main actor; each source's manga go one at a time.
        let tasks = bySource.map { sourceID, items in
            Task {
                await self.updateSource(
                    sourceID,
                    items: items,
                    app: app,
                    preferences: preferences,
                    autoDownload: autoDownload
                )
            }
        }
        for task in tasks {
            results += await task.value
        }
        // Tachiyomi's "refresh tracking": pull changes made on the trackers' websites.
        if app.tracking.options.refreshOnLibraryUpdate, !cancelled, !Task.isCancelled {
            progress?.current = "Refreshing trackers"
            await app.tracking.refreshLibrary(mangaIDs: candidates.map(\.id), app: app)
            let modes = MediaModeStore.shared.modeFlags
            if modes.isOn(.anime) || modes.isOn(.moviesTV) {
                await app.mediaTracking.refreshLibrary(kinds: Self.mediaKinds(modes))
            }
        }
        if MediaModeStore.shared.modeFlags.isOn(.novels), !cancelled, !Task.isCancelled {
            await updateNovels(app: app)
        }
        preferences.lastLibraryUpdate = Date().timeIntervalSince1970
        progress = nil
        UpdateNotifier.remember(results)
        await UpdateNotifier.post(results)
        if app.health.checksEnabled {
            await app.health.alertChanges(since: healthBefore, app: app, library: library)
        }
    }

    private func updateSource(
        _ sourceID: Int64,
        items: [LibraryManga],
        app: AppModel,
        preferences: AppPreferences,
        autoDownload: AutoDownloadGate?
    ) async -> [UpdatedSeries] {
        var results: [UpdatedSeries] = []
        guard let source = app.catalog(id: sourceID) else {
            failures += items.map { "\($0.manga.title): extension not installed" }
            progress?.done += items.count
            return []
        }
        for item in items {
            guard !cancelled, !Task.isCancelled else { break }
            progress?.current = item.manga.title
            do {
                let stored = try await app.database.chapters(mangaID: item.id)
                let update = try await app.health.recording(sourceID, .libraryUpdate) {
                    try await source.mangaUpdate(
                        item.manga.sManga,
                        chapters: stored.map(\.sChapter),
                        fetchDetails: preferences.libraryUpdateRefreshDetails,
                        fetchChapters: true
                    )
                }
                var manga = item.manga
                if preferences.libraryUpdateRefreshDetails,
                   let updated = try await app.database.updateDetails(mangaID: item.id, from: update.manga) {
                    manga = updated
                }
                if !update.chapters.isEmpty {
                    let sync = try await app.database.syncChapters(update.chapters, manga: manga)
                    // Hidden scanlators' chapters are neither announced nor downloaded, as J2K.
                    let added = ScanlatorFilter.visible(sync.added, manga: manga)
                    results.append(UpdatedSeries(
                        manga: manga,
                        added: added,
                        referer: app.referer(sourceID: sourceID)
                    ))
                    let unread = added.filter { !$0.read }
                    if let autoDownload, !unread.isEmpty, autoDownload.allows(manga, categories: item.categoryIDs) {
                        app.downloads.enqueue(unread, manga: manga, app: app)
                    }
                }
            } catch {
                failures.append("\(item.manga.title): \(error.localizedDescription)")
            }
            UpdateCheckTimes.shared.record(item.id)
            progress?.done += 1
        }
        return results
    }

    /// Refreshes the plugin novels in the library (web and light novels; books and local files have no source).
    /// New chapters get a fetch date, which puts them in Updates.
    private func updateNovels(app: AppModel) async {
        let novels = await (try? app.database.novelLibrary(kinds: [.web, .light])) ?? []
        let candidates = novels.map(\.novel).filter { $0.filePath == nil }
        progress?.total += candidates.count
        for novel in candidates {
            guard !cancelled, !Task.isCancelled else { break }
            progress?.current = novel.title
            do {
                try await NovelRefresher.refresh(novel, app: app)
            } catch {
                failures.append("\(novel.title): \(error.localizedDescription)")
            }
            progress?.done += 1
        }
        MediaModeStore.shared.libraryChanged()
    }

    // MARK: Notifications

    static func requestNotificationPermission() async {
        // UI tests and screenshot launches never see the system prompt (`-skip-notification-prompt`: Simulator
        // reviews, which have no one to answer it).
        guard !Onboarding.Launch.current.isTesting,
              !ProcessInfo.processInfo.arguments.contains("-skip-notification-prompt") else { return }
        _ = try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .badge, .sound])
    }

    // MARK: Background refresh

    /// Asks iOS to run background work after the user's interval: library updates, and
    /// automatic backups on the same refresh task (the sooner of the two intervals). iOS
    /// decides when it really runs; each job checks whether it is due.
    static func scheduleBackgroundUpdate(
        intervalHours: Int,
        backupIntervalHours: Int = AutomaticBackups.storedInterval(),
        arenaHours: Int? = Social.features?.backgroundRefreshHours()
    ) {
        BGTaskScheduler.shared.cancel(taskRequestWithIdentifier: backgroundTaskID)
        BGTaskScheduler.shared.cancel(taskRequestWithIdentifier: processingTaskID)
        guard let hours = refreshInterval(
            updateHours: intervalHours,
            backupHours: backupIntervalHours,
            healthHours: SourceHealthMonitor.storedEnabled() ? 24 : 0,
            arenaHours: arenaHours
        ) else { return }
        let refresh = BGAppRefreshTaskRequest(identifier: backgroundTaskID)
        refresh.earliestBeginDate = Date().addingTimeInterval(Double(hours) * 3600)
        try? BGTaskScheduler.shared.submit(refresh)
        guard intervalHours > 0 else { return }
        let processing = BGProcessingTaskRequest(identifier: processingTaskID)
        processing.earliestBeginDate = Date().addingTimeInterval(Double(intervalHours) * 3600)
        processing.requiresNetworkConnectivity = true
        try? BGTaskScheduler.shared.submit(processing)
    }

    /// Hours until the refresh task should next run: the shortest of the update, backup and
    /// source health check intervals that are on and the Arena alerts' check (hourly while on),
    /// or nil when all are off.
    nonisolated static func refreshInterval(
        updateHours: Int,
        backupHours: Int,
        healthHours: Int = 0,
        arenaHours: Int? = nil
    ) -> Int? {
        [updateHours, backupHours, healthHours, arenaHours ?? 0].filter { $0 > 0 }.min()
    }

    /// Whether a background wake-up should update the library: automatic updates are on and the
    /// last update is an interval ago (less a few minutes, as iOS runs tasks a little early or late).
    nonisolated static func isUpdateDue(intervalHours: Int, last: Double, now: Date = Date()) -> Bool {
        guard intervalHours > 0 else { return false }
        guard last > 0 else { return true }
        return now.timeIntervalSince1970 - last >= Double(intervalHours) * 3600 - 15 * 60
    }

    /// Whether automatic updates may run now: J2K's Wi-Fi restriction.
    static func networkAllowsAutomaticUpdate(onlyOnWiFi: Bool) async -> Bool {
        guard onlyOnWiFi else { return true }
        return await withCheckedContinuation { continuation in
            let monitor = NWPathMonitor()
            let resumed = OSAllocatedUnfairLock(initialState: false)
            monitor.pathUpdateHandler = { path in
                // The handler can fire more than once; resume only the first time.
                guard resumed.withLock({ done in defer { done = true }
                    return !done
                }) else { return }
                monitor.cancel()
                continuation.resume(returning: path.status == .satisfied && !path.isExpensive)
            }
            monitor.start(queue: DispatchQueue(label: "library-update-network"))
        }
    }
}

/// When each library manga was last checked for new chapters, so interrupted background runs
/// take turns through the library instead of always starting from the top.
@MainActor
final class UpdateCheckTimes {
    static let shared = UpdateCheckTimes(defaults: .standard)

    private static let key = "library_update_checked_at"
    private let defaults: UserDefaults
    private var times: [String: Double]

    init(defaults: UserDefaults) {
        self.defaults = defaults
        times = defaults.dictionary(forKey: Self.key) as? [String: Double] ?? [:]
    }

    func all() -> [Int64: Double] {
        Dictionary(uniqueKeysWithValues: times.compactMap { key, value in Int64(key).map { ($0, value) } })
    }

    func record(_ mangaID: Int64, at date: Date = Date()) {
        times[String(mangaID)] = date.timeIntervalSince1970
        defaults.set(times, forKey: Self.key)
    }
}
