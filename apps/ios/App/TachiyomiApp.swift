import BackgroundTasks
import SwiftUI

@main
struct TachiyomiApp: App {
    @State private var model: AppModel
    @State private var preferences: AppPreferences
    @Environment(\.scenePhase) private var scenePhase
    /// For the reader's rotation lock.
    @UIApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate

    init() {
        #if DEBUG
            if ProcessInfo.processInfo.arguments.contains("-uitest-reset") {
                Self.resetForUITests()
            }
        #endif
        let model = AppModel.live()
        let preferences = AppPreferences()
        preferences.addTrackerRestrictionOnce()
        _model = State(initialValue: model)
        _preferences = State(initialValue: preferences)
        Self.registerBackgroundUpdate(model: model, preferences: preferences)
        QueueDownloads.register(model: model)
        MediaDownloadBackgroundTask.register()
        // Episode downloads: the background sessions reconnect and unfinished items carry on.
        MediaDownloadCenter.shared.configure(app: model)
        MediaCaches.trimAtLaunch()
        // Torrent streaming's cache is emptied at every launch (nothing else starts until a torrent plays).
        TorrentStreaming.shared.launch()
        // Siri and Shortcuts run in this process and act on the same app.
        AppIntentContext.model = model
        AppIntentContext.preferences = preferences
    }

    /// Best-effort background library updates (J2K's periodic LibraryUpdateJob). iOS decides when
    /// these actually run; updates are reliable only while the app is open.
    private static func registerBackgroundUpdate(model: AppModel, preferences: AppPreferences) {
        for identifier in [LibraryUpdater.backgroundTaskID, LibraryUpdater.processingTaskID] {
            registerBackgroundUpdate(identifier, model: model, preferences: preferences)
        }
    }

    private static func registerBackgroundUpdate(_ identifier: String, model: AppModel, preferences: AppPreferences) {
        BGTaskScheduler.shared.register(forTaskWithIdentifier: identifier, using: nil) { task in
            Task { @MainActor in
                LibraryUpdater.scheduleBackgroundUpdate(intervalHours: preferences.libraryUpdateInterval)
                task.expirationHandler = { Task { @MainActor in model.updater.cancel() } }
                await model.start()
                // Backups need no network; the same wake-up serves both (J2K's BackupCreatorJob).
                await model.backups.backUpIfDue(app: model)
                // Folder sync set to once a day rides on the same wake-up.
                await model.sync.backgroundRefresh(app: model)
                // The daily source health check, at most once a day.
                await model.health.runDailyCheckIfDue(app: model, preferences: preferences)
                // Arena alerts: friends passing you, reactions and comments (local notifications).
                await Social.features?.backgroundRefresh(app: model)
                // New episodes for the media library, at most every few hours, when the feature is on.
                await MediaUpdateService.shared.refreshIfDue(app: model, preferences: preferences, trigger: .background)
                guard LibraryUpdater.isUpdateDue(
                    intervalHours: preferences.libraryUpdateInterval,
                    last: preferences.lastLibraryUpdate
                ) else {
                    task.setTaskCompleted(success: true)
                    return
                }
                guard await LibraryUpdater.networkAllowsAutomaticUpdate(onlyOnWiFi: preferences.libraryUpdateOnlyOnWiFi)
                else {
                    task.setTaskCompleted(success: false)
                    return
                }
                await model.updater.run(app: model, preferences: preferences)
                task.setTaskCompleted(success: true)
            }
        }
    }

    #if DEBUG
        /// Deletes the library, installed extensions and settings so a UI test starts clean.
        /// Debug builds only, and only with the `-uitest-reset` launch argument.
        private static func resetForUITests() {
            let fileManager = FileManager.default
            if let support = fileManager.urls(for: .applicationSupportDirectory, in: .userDomainMask).first {
                for name in ["tachiyomi.sqlite", "tachiyomi.sqlite-wal", "tachiyomi.sqlite-shm", "Extensions"] {
                    try? fileManager.removeItem(at: support.appendingPathComponent(name))
                }
            }
            if let domain = Bundle.main.bundleIdentifier {
                UserDefaults.standard.removePersistentDomain(forName: domain)
            }
        }
    #endif

    var body: some Scene {
        WindowGroup {
            // The theme reads the preferences, so it must sit inside the `.environment` calls.
            RootView()
                .securityGate()
                .themedRoot()
                // The cold-launch logo intro over the first screen (LaunchIntro.swift).
                .launchIntro()
                .syncAndContinuity()
                .localImportOnOpen()
                // yorin://login links: approve another device's sign-in (Yorin account).
                .accountLinks()
                // yorin://media/<id> links: a widget's Continue Watching row opens the title.
                .mediaLinks()
                .queueDownloads()
                .debugPlayerLauncher()
                .environment(model)
                .environment(preferences)
                .task {
                    await model.start()
                    await model.adoptImplicitRepositories(preferences: preferences)
                    #if DEBUG
                        await ReaderDebugSeed.runIfRequested(app: model, preferences: preferences)
                        await RecapDebugSeed.runIfRequested(app: model)
                        await LibraryTrackingDebugSeed.runIfRequested(app: model)
                        await LibraryNavDebugSeed.runIfRequested(app: model, preferences: preferences)
                        await MediaDebugSeed.runIfRequested(app: model)
                        await BrowseDebugSeed.runIfRequested(app: model, preferences: preferences)
                        await ServersDebugSeed.runIfRequested(app: model)
                    #endif
                    // The Yorin account's saved session and a sync, beside the rest of startup.
                    Task { await model.account.start(app: model) }
                    // English titles for the library, looked up in the background while the switch is on.
                    Task { await TitleAliases.shared.start(database: model.database) }
                    // The media library's episode refresh runs beside the rest of startup.
                    Task { await MediaUpdateService.shared.refreshIfDue(
                        app: model,
                        preferences: preferences,
                        trigger: .launch
                    ) }
                    await Onboarding.shared.evaluate(app: model)
                    await model.backups.backUpIfDue(app: model)
                    await DownloadCleanup.runIfDue(app: model)
                    // Updates found in the background are announced with a notification. On a
                    // first launch the welcome screens ask instead, in context.
                    if preferences.libraryUpdateInterval > 0, Onboarding.shared.phase == .hidden {
                        await LibraryUpdater.requestNotificationPermission()
                    }
                    await model.health.refreshLibrarySources(app: model)
                    await model.health.runDailyCheckIfDue(app: model, preferences: preferences)
                }
                .onChange(of: scenePhase) { _, phase in
                    if phase == .active {
                        Task {
                            await model.backups.backUpIfDue(app: model)
                            await DownloadCleanup.runIfDue(app: model)
                            await model.health.runDailyCheckIfDue(app: model, preferences: preferences)
                            await MediaUpdateService.shared.refreshIfDue(
                                app: model,
                                preferences: preferences,
                                trigger: .foreground
                            )
                        }
                        Task { await Social.features?.appBecameActive(app: model) }
                        model.account.appBecameActive(app: model)
                        Task { await TitleAliases.shared.refresh(database: model.database) }
                    }
                    if phase == .background {
                        LibraryUpdater.scheduleBackgroundUpdate(intervalHours: preferences.libraryUpdateInterval)
                        MediaDownloadBackgroundTask.schedule()
                        Task { await model.backups.backUpIfDue(app: model) }
                    }
                }
        }
    }
}

private extension View {
    /// The player on its fixtures for UI tests (`-uitest-player`); nothing in release builds.
    func debugPlayerLauncher() -> some View {
        #if DEBUG
            playerDebugLauncher()
        #else
            self
        #endif
    }
}

extension Social {
    /// The composition root of the social flavor: the Friends build (`SHIORI_SOCIAL`, set by the
    /// YorinFriends target) carries the Friends League, Arena and Cards; the plain Yorin target
    /// compiles none of `App/Friends` and gets nil.
    static func make() -> (any SocialFeatures)? {
        #if SHIORI_SOCIAL
            FriendsSocialFeatures()
        #else
            nil
        #endif
    }
}
