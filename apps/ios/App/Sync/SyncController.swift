import Foundation
import MangaData
import MangaSync
import Observation
import os
import UIKit

/// Folder sync between devices, and the Spotlight and Handoff switches that sit with it in
/// Settings → Sync. The engine is in MangaKit (`MangaSync`); this keeps the picked folder, runs
/// syncs (now, or debounced for automatic triggers) and remembers how the last one went.
///
/// No CloudKit: the app is sideloaded with a free Apple ID, which has no iCloud entitlements.
/// A folder picked in iCloud Drive works anyway, through the document picker's access.
@MainActor
@Observable
final class SyncController {
    private static let logger = Logger(subsystem: "Tachiyomi", category: "sync")
    @ObservationIgnored private let defaults: UserDefaults

    enum Keys {
        static let folder = "sync_folder_bookmark"
        /// The switch `frequency` replaced; read once to carry it over.
        static let automatic = "sync_automatic"
        static let frequency = "sync_frequency"
        static let installID = "sync_install_id"
        static let deviceName = "sync_device_name"
        static let lastSync = "sync_last"
        static let peers = "sync_peers"
        static let lastReport = "sync_last_report"
        static let spotlight = "spotlight_enabled"
        static let handoff = "handoff_enabled"
    }

    /// Random per install, so Tachiyomi and Shiori on one phone are two devices.
    let installID: String
    private(set) var folderName: String?
    /// How often syncs run on their own (device-local, not synced).
    var frequency: SyncFrequency {
        didSet { defaults.set(frequency.rawValue, forKey: Keys.frequency) }
    }

    var deviceName: String {
        didSet { defaults.set(deviceName, forKey: Keys.deviceName) }
    }

    var spotlightEnabled: Bool {
        didSet { defaults.set(spotlightEnabled, forKey: Keys.spotlight) }
    }

    var handoffEnabled: Bool {
        didSet { defaults.set(handoffEnabled, forKey: Keys.handoff) }
    }

    private(set) var isSyncing = false
    private(set) var lastSync: Date?
    private(set) var lastReport: SyncApplyReport?
    /// Settings and covers taken in by the last sync (not kept across launches).
    private(set) var lastExtrasChanged = 0
    /// Media (anime, TV, movies) changes taken in by the last sync (not kept across launches).
    private(set) var lastMediaChanged = 0
    private(set) var lastError: String?
    /// Other devices seen in the folder, from the last sync.
    private(set) var peers: [SyncPeer] = []
    private(set) var pending: [String] = []
    private(set) var problems: [String] = []

    @ObservationIgnored private var scheduled: Task<Void, Never>?
    /// When the scheduled sync runs.
    @ObservationIgnored private var scheduledAt: Date?
    @ObservationIgnored private var runAgain = false
    /// Reloaded when another device's settings are taken in. Set by the window's sync hooks.
    @ObservationIgnored weak var preferences: AppPreferences?
    @ObservationIgnored private var settingsObserver: (any NSObjectProtocol)?

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        if let id = defaults.string(forKey: Keys.installID) {
            installID = id
        } else {
            installID = UUID().uuidString
            defaults.set(installID, forKey: Keys.installID)
        }
        frequency = SyncFrequency.stored(
            defaults.string(forKey: Keys.frequency),
            legacyAutomatic: defaults.object(forKey: Keys.automatic) as? Bool
        )
        deviceName = defaults.string(forKey: Keys.deviceName) ?? UIDevice.current.model
        spotlightEnabled = defaults.object(forKey: Keys.spotlight) as? Bool ?? true
        handoffEnabled = defaults.object(forKey: Keys.handoff) as? Bool ?? true
        lastSync = (defaults.object(forKey: Keys.lastSync) as? Double).map(Date.init(timeIntervalSince1970:))
        peers = defaults.data(forKey: Keys.peers).flatMap { try? JSONDecoder().decode([SyncPeer].self, from: $0) } ?? []
        lastReport = defaults.data(forKey: Keys.lastReport)
            .flatMap { try? JSONDecoder().decode(SyncApplyReport.self, from: $0) }
        folderName = (try? resolveFolder())?.lastPathComponent
        watchSettings()
    }

    /// Notes synced settings as they change, so each carries the time it was made rather than
    /// the time of the next sync.
    private func watchSettings() {
        AppSyncExtras.noteSettings(in: defaults)
        settingsObserver = NotificationCenter.default.addObserver(
            forName: UserDefaults.didChangeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                AppSyncExtras.noteSettings(in: self.defaults)
            }
        }
    }

    /// The sync folder, for other features to suggest it (automatic backups).
    func folderURL() -> URL? {
        try? resolveFolder()
    }

    var isConfigured: Bool {
        folderName != nil
    }

    var device: SyncDevice {
        SyncDevice(
            installID: installID,
            name: deviceName.trimmingCharacters(in: .whitespaces).isEmpty ? UIDevice.current.model : deviceName,
            brand: Brand.name,
            model: UIDevice.current.model,
            appVersion: Bundle.main.shortVersion
        )
    }

    // MARK: Folder

    /// Remembers the picked folder (a security-scoped bookmark, so access survives relaunches).
    func setFolder(_ url: URL?) {
        guard let url else {
            defaults.removeObject(forKey: Keys.folder)
            folderName = nil
            peers = []
            pending = []
            problems = []
            lastError = nil
            defaults.removeObject(forKey: Keys.peers)
            return
        }
        let access = url.startAccessingSecurityScopedResource()
        defer {
            if access {
                url.stopAccessingSecurityScopedResource()
            }
        }
        do {
            let bookmark = try url.bookmarkData(options: [], includingResourceValuesForKeys: nil, relativeTo: nil)
            defaults.set(bookmark, forKey: Keys.folder)
            folderName = url.lastPathComponent
            lastError = nil
        } catch {
            lastError = error.localizedDescription
        }
    }

    private func resolveFolder() throws -> URL? {
        guard let bookmark = defaults.data(forKey: Keys.folder) else { return nil }
        var stale = false
        let url = try URL(resolvingBookmarkData: bookmark, options: [], relativeTo: nil, bookmarkDataIsStale: &stale)
        if stale {
            setFolder(url)
        }
        return url
    }

    // MARK: Running

    /// Syncs now; if one is running, another follows it so the latest changes go out.
    func syncNow(app: AppModel) async {
        // Not from the empty stand-in database used when the library could not be opened.
        guard isConfigured, app.startupError == nil else { return }
        guard !isSyncing else {
            runAgain = true
            return
        }
        isSyncing = true
        defer { isSyncing = false }
        repeat {
            runAgain = false
            await runOnce(app: app)
        } while runAgain
    }

    private func runOnce(app: AppModel) async {
        do {
            guard let root = try resolveFolder() else { return }
            let access = root.startAccessingSecurityScopedResource()
            defer {
                if access {
                    root.stopAccessingSecurityScopedResource()
                }
            }
            let extras = AppSyncExtras(database: app.database, defaults: defaults, covers: .shared) { [weak self] in
                self?.preferences?.reloadSyncedSettings()
                ReaderSettings.shared.reloadSyncedSettings()
                DownloadOptions.shared.reload()
                LibraryInsightsSettings.shared.reload()
                HabitSettings.shared.reload()
                LibraryUpdateSettings.shared.reload()
                SmartCategoryStore.shared.reload()
                PersonalStore.shared.reload()
            }
            let engine = SyncEngine(
                database: app.database,
                folder: SyncFolder(root: root),
                device: device,
                extras: extras
            )
            let result = try await engine.run()
            lastSync = Date()
            lastReport = result.report
            peers = result.peers.sorted { $0.writtenAt > $1.writtenAt }
            pending = result.pending
            problems = result.problems
            lastError = nil
            defaults.set(lastSync?.timeIntervalSince1970, forKey: Keys.lastSync)
            defaults.set(try? JSONEncoder().encode(peers), forKey: Keys.peers)
            defaults.set(try? JSONEncoder().encode(result.report), forKey: Keys.lastReport)
            lastExtrasChanged = result.extrasChanged
            lastMediaChanged = result.mediaReport.total
            let changes = result.report.total + result.extrasChanged + result.mediaReport.total
            Self.logger.info("Synced: \(changes) changes, \(result.peers.count) other devices")
        } catch {
            lastError = error.localizedDescription
            Self.logger.error("Sync failed: \(error.localizedDescription, privacy: .public)")
        }
    }

    /// An automatic sync after `delay`, replacing one already waiting (so a burst of triggers,
    /// such as finishing several short chapters, syncs once).
    func schedule(app: AppModel, trigger: SyncTrigger = .foreground, after delay: Duration = .seconds(1)) {
        guard isConfigured, allows(trigger) else { return }
        scheduled?.cancel()
        scheduledAt = Date().addingTimeInterval(TimeInterval(delay.components.seconds))
        scheduled = Task { [weak self] in
            try? await Task.sleep(for: delay)
            guard !Task.isCancelled else { return }
            self?.scheduledAt = nil
            await self?.syncNow(app: app)
        }
    }

    /// Whether `trigger` may start a sync now, given the frequency and the last sync.
    func allows(_ trigger: SyncTrigger, now: Date = Date()) -> Bool {
        SyncSchedule.shouldSync(frequency: frequency, trigger: trigger, lastSync: lastSync, now: now)
    }

    /// When the next once-a-day sync is due, for Settings.
    var nextAutomaticSync: Date? {
        SyncSchedule.nextAutomaticSync(frequency: frequency, lastSync: lastSync)
    }

    /// After a chapter is finished: soon, but not on every page turn.
    func chapterFinished(app: AppModel) {
        schedule(app: app, trigger: .chapterFinished, after: .seconds(5))
    }

    /// The reading position moved: sent within half a minute while reading, so another device
    /// can pick up where this one is. A sync already due sooner is left alone, so steady page
    /// turns do not keep pushing it back.
    func readingPositionChanged(app: AppModel) {
        let delay = ReadingPositionSync.interval
        if let scheduledAt, scheduledAt.timeIntervalSinceNow <= TimeInterval(delay.components.seconds) {
            return
        }
        schedule(app: app, trigger: .readingPosition, after: delay)
    }

    /// The watch position moved (the player's progress writes): sent like a reading position, so
    /// another device can offer "Continue at 12:31 · iPad".
    func watchPositionChanged(app: AppModel) {
        readingPositionChanged(app: app)
    }

    /// A background refresh woke the app: the once-a-day sync, if due (automatic mode syncs on
    /// leaving and coming back instead).
    func backgroundRefresh(app: AppModel) async {
        guard isConfigured, frequency == .daily, allows(.backgroundRefresh) else { return }
        await syncNow(app: app)
    }

    /// Going to the background: sync right away, with time asked of the system to finish.
    func syncBeforeSuspending(app: AppModel) {
        guard isConfigured, allows(.background) else { return }
        scheduled?.cancel()
        let task = BackgroundTask.begin(name: "Sync")
        Task {
            await syncNow(app: app)
            task.end()
        }
    }

    /// Removes another device's file, for devices no longer in use. What it synced stays.
    func forget(_ peer: SyncPeer) {
        do {
            guard let root = try resolveFolder() else { return }
            let access = root.startAccessingSecurityScopedResource()
            defer {
                if access {
                    root.stopAccessingSecurityScopedResource()
                }
            }
            try SyncFolder(root: root).remove(installID: peer.device.installID)
            peers.removeAll { $0.id == peer.id }
            defaults.set(try? JSONEncoder().encode(peers), forKey: Keys.peers)
        } catch {
            lastError = error.localizedDescription
        }
    }
}

/// Extra time from the system to finish work as the app goes to the background.
@MainActor
final class BackgroundTask {
    private var identifier: UIBackgroundTaskIdentifier = .invalid

    static func begin(name: String) -> BackgroundTask {
        let task = BackgroundTask()
        task.identifier = UIApplication.shared.beginBackgroundTask(withName: name) { [weak task] in
            task?.end()
        }
        return task
    }

    func end() {
        guard identifier != .invalid else { return }
        UIApplication.shared.endBackgroundTask(identifier)
        identifier = .invalid
    }
}
