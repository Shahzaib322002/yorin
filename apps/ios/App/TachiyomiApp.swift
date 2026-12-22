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
        // A write to a connection the other side closed sends SIGPIPE to the whole process on iOS, and its default
        // action ends the app without a crash report. Ignored, the write fails with EPIPE, which every caller handles.
        // (The extension engine's VM sets its own handler; YorinJVM.m ignores it again once the VM is up.)
        signal(SIGPIPE, SIG_IGN)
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
        model.setup.preferences = preferences
    }

    /// Best-effort background library updates (J2K's periodic LibraryUpdateJob). iOS decides when
    /// these actually run; updates are reliable only while the app is open.
    private static func registerBackgroundUpdate(model: AppModel, preferences: AppPreferences) {
        for identifier in [LibraryUpdater.backgroundTaskID, LibraryUpdater.processingTaskID] {
            registerBackgroundUpdate(identifier, model: model, preferences: preferences)
        }
    }

    /// `nonisolated`: iOS calls the launch handler on its own background queue. A handler made in this main-actor
    /// type would be main-actor isolated and Swift 6 stops the app when it is entered off the main thread; the
    /// work hops to the main actor inside.
    nonisolated private static func registerBackgroundUpdate(
        _ identifier: String,
        model: AppModel,
        preferences: AppPreferences
    ) {
        BGTaskScheduler.shared.register(forTaskWithIdentifier: identifier, using: nil) { launched in
            let box = BackgroundTaskBox(launched)
            Task { @MainActor in
                let task = box.task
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
                .novelImportOnOpen()
                // yorin://login links: approve another device's sign-in (Yorin account).
                .accountLinks()
                // yorin://media/<id> links: a widget's Continue Watching row opens the title.
                .mediaLinks()
                // Set up from your account: the sheet, and the Sources page's "From your account" row.
                .setupSync()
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
                        await YorinServerDebugSeed.runIfRequested(app: model)
                        await SetupDebugSeed.runIfRequested(app: model)
                        await HabitsDebugSeed.runIfRequested(app: model)
                    #endif
                    await Onboarding.shared.evaluate(app: model)
                    // Nothing else is needed for the first frame: the rest follows a few seconds later at
                    // low priority (account sync, one-time cleanups, backups, update checks).
                    Task(priority: .utility) { await model.runLaunchChores(preferences: preferences) }
                }
                .onChange(of: scenePhase) { _, phase in
                    if phase != .inactive {
                        model.discord.sceneChanged(background: phase == .background)
                    }
                    if phase == .active, model.launchSettled {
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
                        model.continueOn.appBecameActive(app: model)
                        Task { await TitleAliases.shared.refresh(database: model.database) }
                    }
                    if phase == .background {
                        model.continueOn.appEnteredBackground()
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

/// Carries a `BGTask` from the launch handler (a background queue) to the main actor. Apple documents `BGTask` as
/// safe to use from any thread (setTaskCompleted and expirationHandler included); it just isn't marked `Sendable`.
struct BackgroundTaskBox: @unchecked Sendable {
    let task: BGTask
    init(_ task: BGTask) { self.task = task }
}
