import Foundation

extension AppModel {
    /// How long after the first frame the background chores wait (account sync, backups, cleanups, update
    /// checks). The first screen, scrolling and taps get the CPU, the disk and the network first.
    static let startupChoreDelay: Duration = .seconds(3)

    /// What the app does once at launch that the first frame does not need, run after the first frame plus a few
    /// seconds at `.utility` priority: the account's saved session and sync, the one-time cleanups, the media
    /// library's refresh, the automatic backup, the download cleanup and the source health check.
    /// Foreground handlers wait for it (`launchSettled`), so none of this runs twice at launch.
    func runLaunchChores(preferences: AppPreferences) async {
        try? await Task.sleep(for: Self.startupChoreDelay)
        guard !Task.isCancelled else { return }
        launchSettled = true
        // The Yorin account's saved session and a sync.
        Task { await account.start(app: self) }
        Task { await Social.features?.appBecameActive(app: self) }
        // One-time: books downloaded before a book took its files-only entry's place.
        await placeDownloadedBooksOnce()
        // English titles for the library, looked up in the background while the switch is on.
        Task { await TitleAliases.shared.start(database: database) }
        // The media library's episode refresh.
        Task { await MediaUpdateService.shared.refreshIfDue(app: self, preferences: preferences, trigger: .launch) }
        await backups.backUpIfDue(app: self)
        await DownloadCleanup.runIfDue(app: self)
        // Updates found in the background are announced with a notification. On a first launch the welcome
        // screens ask instead, in context.
        if preferences.libraryUpdateInterval > 0, Onboarding.shared.phase == .hidden {
            await LibraryUpdater.requestNotificationPermission()
        }
        await health.refreshLibrarySources(app: self)
        await health.runDailyCheckIfDue(app: self, preferences: preferences)
    }
}
