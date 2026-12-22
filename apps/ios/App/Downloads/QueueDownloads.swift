import BackgroundTasks
import Foundation
import MangaData
import Observation
import SwiftUI
import UIKit

/// "Download ahead for Up next queue": the settings. Off by default; Wi-Fi only by default.
@MainActor
@Observable
final class QueueDownloadOptions {
    static let shared = QueueDownloadOptions()
    static let countChoices = [2, 5, 10]

    enum Keys {
        static let enabled = "queue_download_ahead"
        static let count = "queue_download_ahead_count"
        static let onlyOnWiFi = "queue_download_ahead_wifi"
        static let onlyWhileCharging = "queue_download_ahead_charging"
    }

    @ObservationIgnored private let defaults: UserDefaults

    var enabled: Bool {
        didSet { defaults.set(enabled, forKey: Keys.enabled) }
    }

    /// Unread chapters kept downloaded per queued series.
    var count: Int {
        didSet { defaults.set(count, forKey: Keys.count) }
    }

    var onlyOnWiFi: Bool {
        didSet { defaults.set(onlyOnWiFi, forKey: Keys.onlyOnWiFi) }
    }

    var onlyWhileCharging: Bool {
        didSet { defaults.set(onlyWhileCharging, forKey: Keys.onlyWhileCharging) }
    }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        enabled = defaults.bool(forKey: Keys.enabled)
        count = defaults.object(forKey: Keys.count) as? Int ?? Self.countChoices[0]
        onlyOnWiFi = defaults.object(forKey: Keys.onlyOnWiFi) as? Bool ?? true
        onlyWhileCharging = defaults.bool(forKey: Keys.onlyWhileCharging)
    }
}

/// Which chapters of a queued series to download. Pure, for tests.
enum QueueDownloadLogic {
    /// The first `count` unread chapters from the series' next chapter on, in reading order,
    /// less those already downloaded or queued. Read chapters are never picked, so the
    /// "delete N days after reading" cleanup (which only deletes read chapters) never deletes
    /// something this would download again. `chapters` may be in any order.
    static func selection(
        _ chapters: [ChapterRecord],
        count: Int,
        isDownloaded: (ChapterRecord) -> Bool
    ) -> [ChapterRecord] {
        guard count > 0, let next = UpNextLogic.nextChapter(in: chapters) else { return [] }
        let reading = chapters.sorted { $0.sourceOrder > $1.sourceOrder }
        guard let start = reading.firstIndex(of: next) else { return [] }
        return reading[start...].filter { !$0.read }.prefix(count).filter { !isDownloaded($0) }
    }

    /// Whether the conditions allow a run now.
    static func allowed(enabled: Bool, onlyWhileCharging: Bool, charging: Bool) -> Bool {
        enabled && (!onlyWhileCharging || charging)
    }
}

/// Downloads the next unread chapters of each series in the binge ("Up next") queue through the
/// normal download manager: when the app becomes active, after the queue changes, and overnight
/// in a background processing task that iOS runs when it sees fit.
@MainActor
enum QueueDownloads {
    nonisolated static let taskID = "app.yorin.ios.queueDownloads"
    /// A run at most this often from the foreground triggers.
    private static let minimumGap: TimeInterval = 60
    private static var lastRun: Date?
    private static var running = false
    /// The background run's state, for its expiration handler.
    private static var backgroundEnqueued: [Int64] = []
    private static var backgroundExpired = false

    // MARK: Background task

    /// Registers the processing task; must be called before the app finishes launching.
    /// `nonisolated`: iOS runs the launch handler on a background queue (see TachiyomiApp.registerBackgroundUpdate).
    nonisolated static func register(model: AppModel) {
        BGTaskScheduler.shared.register(forTaskWithIdentifier: taskID, using: nil) { launched in
            let box = BackgroundTaskBox(launched)
            Task { @MainActor in
                let task = box.task
                schedule()
                backgroundExpired = false
                backgroundEnqueued = []
                task.expirationHandler = {
                    Task { @MainActor in expireBackgroundRun(app: model) }
                }
                await model.start()
                // Free space first: the same cleanup the app runs when it opens.
                await DownloadCleanup.runIfDue(app: model)
                backgroundEnqueued = await run(app: model, force: true)
                await waitForDownloads(app: model)
                task.setTaskCompleted(success: !backgroundExpired)
            }
        }
    }

    /// Asks iOS for an overnight run while the setting is on; cancels it when off.
    static func schedule(options: QueueDownloadOptions = .shared) {
        BGTaskScheduler.shared.cancel(taskRequestWithIdentifier: taskID)
        guard options.enabled else { return }
        let request = BGProcessingTaskRequest(identifier: taskID)
        request.earliestBeginDate = Date().addingTimeInterval(3600)
        request.requiresNetworkConnectivity = true
        request.requiresExternalPower = options.onlyWhileCharging
        try? BGTaskScheduler.shared.submit(request)
    }

    // MARK: Running

    /// Downloads ahead for every queued series when the setting and conditions allow. Returns
    /// the chapter IDs it queued. `force` skips the gap between foreground runs.
    @discardableResult
    static func run(
        app: AppModel,
        options: QueueDownloadOptions = .shared,
        store: PersonalStore = .shared,
        force: Bool = false
    ) async -> [Int64] {
        guard !running, QueueDownloadLogic.allowed(
            enabled: options.enabled,
            onlyWhileCharging: options.onlyWhileCharging,
            charging: isCharging()
        ) else { return [] }
        if !force, let lastRun, Date().timeIntervalSince(lastRun) < minimumGap {
            return []
        }
        let queue = store.queue
        guard !queue.isEmpty,
              await LibraryUpdater.networkAllowsAutomaticUpdate(onlyOnWiFi: options.onlyOnWiFi) else { return [] }
        running = true
        lastRun = Date()
        defer { running = false }
        var enqueued: [Int64] = []
        for key in queue {
            guard !Task.isCancelled else { break }
            enqueued += await downloadAhead(key, count: options.count, app: app)
        }
        return enqueued
    }

    private static func downloadAhead(_ key: SeriesKey, count: Int, app: AppModel) async -> [Int64] {
        guard let source = key.source, let url = key.url, source != LocalSource.sourceID,
              let manga = try? await app.database.manga(url: url, source: source), let mangaID = manga.id,
              let stored = try? await app.database.chapters(mangaID: mangaID) else { return [] }
        let chapters = ScanlatorFilter.visible(stored, manga: manga)
        let sourceName = await app.sourceName(id: manga.source)
        let downloads = app.downloads
        let picked = QueueDownloadLogic.selection(chapters, count: count) { chapter in
            downloads.status(of: chapter) != nil
                || downloads.isDownloaded(chapter, manga: manga, sourceName: sourceName)
        }
        guard !picked.isEmpty else { return [] }
        downloads.enqueue(picked, manga: manga, app: app)
        return picked.compactMap(\.id)
    }

    /// Keeps the background task alive while the download queue works, until time's up.
    private static func waitForDownloads(app: AppModel) async {
        while app.downloads.running, !backgroundExpired {
            try? await Task.sleep(for: .seconds(2))
        }
    }

    /// Time's up in the background: drop what this run queued and hasn't started.
    private static func expireBackgroundRun(app: AppModel) {
        backgroundExpired = true
        let ids = Set(backgroundEnqueued)
        for item in app.downloads.queue where ids.contains(item.id) && item.state == .queued {
            app.downloads.cancel(item)
        }
    }

    private static func isCharging() -> Bool {
        let device = UIDevice.current
        device.isBatteryMonitoringEnabled = true
        return device.batteryState == .charging || device.batteryState == .full
    }
}

/// Runs queue downloads when the app becomes active and shortly after the queue or the setting
/// changes, and schedules the overnight run when the app goes to the background.
private struct QueueDownloadsTrigger: ViewModifier {
    @Environment(AppModel.self) private var app
    @Environment(\.scenePhase) private var scenePhase

    func body(content: Content) -> some View {
        let options = QueueDownloadOptions.shared
        content
            .task(id: Trigger(queue: PersonalStore.shared.queue, enabled: options.enabled, count: options.count)) {
                // Waits so reordering or several taps in a row become one run.
                try? await Task.sleep(for: .seconds(3))
                guard !Task.isCancelled else { return }
                await QueueDownloads.run(app: app, force: true)
            }
            .onChange(of: scenePhase) { _, phase in
                switch phase {
                case .active: Task { await QueueDownloads.run(app: app) }
                case .background: QueueDownloads.schedule()
                default: break
                }
            }
    }

    private struct Trigger: Equatable {
        let queue: [SeriesKey]
        let enabled: Bool
        let count: Int
    }
}

extension View {
    /// Queue downloads' foreground triggers; inside the app model's environment.
    func queueDownloads() -> some View {
        modifier(QueueDownloadsTrigger())
    }
}

/// Settings → Downloads: download ahead for the Up next (binge) queue.
struct QueueDownloadsSection: View {
    var body: some View {
        @Bindable var options = QueueDownloadOptions.shared
        Section {
            Toggle("Download ahead for Up next queue", isOn: $options.enabled)
                .accessibilityIdentifier("queue-download-ahead")
            if options.enabled {
                Picker("Chapters per series", selection: $options.count) {
                    ForEach(QueueDownloadOptions.countChoices, id: \.self) { Text("\($0)").tag($0) }
                }
                Toggle("Only on Wi-Fi", isOn: $options.onlyOnWiFi)
                Toggle("Only while charging", isOn: $options.onlyWhileCharging)
            }
        } header: {
            Text("Up next queue")
        } footer: {
            Text("The next unread chapters of each queued series download when the app opens, when the "
                + "queue changes, and overnight when iOS allows. Downloaded and read chapters are skipped.")
        }
        .themedRows()
        .onChange(of: options.enabled) { QueueDownloads.schedule() }
        .onChange(of: options.onlyWhileCharging) { QueueDownloads.schedule() }
    }
}
