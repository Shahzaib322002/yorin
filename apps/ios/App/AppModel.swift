import AixRuntime
import ExtensionRuntime
import Foundation
import MangaCore
import MangaData
import Observation
import os
import SourceRuntime

/// What the whole app shares: the database and the extension manager. Created once at launch
/// and passed down through the environment.
@MainActor
@Observable
final class AppModel {
    let database: AppDatabase
    let extensions: ExtensionManager
    /// Installed Aidoku sources (`.aix` packages from Aidoku source lists).
    let aidoku: AixSourceManager
    /// The chapter download queue and what is on disk.
    let downloads = DownloadManager()
    /// Library updates (J2K's LibraryUpdateJob).
    let updater = LibraryUpdater()
    /// Tracker logins and entries (J2K's TrackManager).
    let tracking: TrackingManager
    /// Anime entries on AniList, MyAnimeList and Kitsu, on `tracking`'s logins.
    let mediaTracking: MediaTrackingManager
    let novelTracking: NovelTrackingManager

    /// Trakt and Simkl (Movies & TV): logins, recommendations and related titles.
    var tvTracking: TVTracking {
        tracking.tv
    }

    /// "Track your library": its background search queue outlives the page.
    let libraryTracking = LibraryTrackingStore()
    /// Automatic backups to the Files app or iCloud Drive.
    let backups = AutomaticBackups()
    /// Folder sync between devices, with the Spotlight and Handoff switches.
    let sync = SyncController()
    /// The library in Spotlight search.
    let spotlight = SpotlightIndexer()
    /// Opens what Handoff and Spotlight ask for.
    let continuity = ContinuityCenter()
    /// The optional Yorin account: sign-in, cloud sync, friends (both builds).
    let account = AccountController()
    /// Setup sync: repos, extensions, plugins, add-ons and servers that follow the account (Settings › Account).
    let setup = SetupSyncController()
    /// Continue on: this device's now-playing row for the account's other devices.
    let nowPlaying = NowPlayingPublisher()
    /// Discord Rich Presence (App/Discord): fed by the same hooks as Continue on, needs no Yorin account.
    let discord = DiscordPresenceCenter()
    /// Continue on: the cards for what the other devices play or read.
    let continueOn = ContinueOnCenter()
    /// Each source's recent request outcomes and the daily health check.
    let health: SourceHealthMonitor
    /// Media sources (anime, movies & TV); idle until the media feature is on.
    let media: MediaHub
    /// Novel plugins (web and light novels) and imported books; idle until a Novels screen asks.
    let novels: NovelHub
    /// Suwayomi servers: their sources join `sources` (Android extensions run on the user's own server).
    let suwayomi = SuwayomiHub()
    /// Yorin Server connections: they feed `suwayomi` (Mihon) and the Stremio add-ons (CloudStream).
    let yorinServer = YorinServerHub()
    /// Mihon extensions on this iPhone (beta): their sources join `sources` (docs/ios-on-device-extensions.md).
    let localExtensions = LocalExtensionsHub()
    /// Every installed source (JavaScript extensions and Aidoku sources), refreshed after installs
    /// and removals.
    private(set) var sources: [any InstalledSource] = []
    /// True once the launch chores have started (`runLaunchChores`); the foreground handlers skip the launch's own
    /// activation until then.
    @ObservationIgnored var launchSettled = false
    /// Set when the database could not be opened, so the UI can say so instead of crashing.
    private(set) var startupError: String?

    private static let logger = Logger(subsystem: "Tachiyomi", category: "app")
    /// What Aidoku sources print, and the host functions they call that are not supported.
    private nonisolated static let aidokuLogger = Logger(subsystem: "Tachiyomi", category: "aidoku")

    init(
        database: AppDatabase,
        extensions: ExtensionManager,
        aidoku: AixSourceManager? = nil,
        health: SourceHealthMonitor = .shared,
        mediaDirectory: URL? = nil
    ) {
        self.database = database
        self.extensions = extensions
        self.health = health
        media = MediaHub(database: database, directory: mediaDirectory)
        novels = NovelHub(database: database)
        let tracking = TrackingManager()
        self.tracking = tracking
        mediaTracking = MediaTrackingManager(database: database, service: .live(tracking))
        novelTracking = NovelTrackingManager(database: database, tracking: tracking)
        self.aidoku = aidoku ?? AixSourceManager(
            directory: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        )
        mediaTracking.readSyncMode = { [weak tracking] in tracking?.options.readSyncMode ?? .ask }
        suwayomi.onChange = { [weak self] in await self?.refreshSources() }
        yorinServer.startOnThisIPhone = { [weak self] in await self?.localExtensions.startCloudStream() }
        yorinServer.statusOnThisIPhone = { [weak self] in await self?.localExtensions.engineStatus() }
        yorinServer.restartOnThisIPhone = { [weak self] in await self?.localExtensions.restartCloudStream() }
        yorinServer.engineOnThisIPhone = { [weak self] in self?.localExtensions.noAnswerEngine ?? .off }
        yorinServer.attach(suwayomi: suwayomi) { [media] in media.stremio }
        media.stremio.engineState = { [weak self] in
            guard let self, !yorinServer.needsRelaunch else { return .off }
            return localExtensions.noAnswerEngine
        }
        media.stremio.isEngineAddon = { [yorinServer] in yorinServer.servesAddon(manifestURL: $0) }
        localExtensions.onChange = { [weak self] in
            await self?.refreshSources()
            // Aniyomi extensions on this iPhone are add-ons (LocalAniyomiBridge).
            await self?.media.stremio.reload()
            await self?.media.refresh()
        }
        media.localSources = { [weak self] in self?.localExtensions.animeSources() ?? [] }
        localExtensions.resumeRuntimeUpdate()
        #if DEBUG
            localExtensions.onDemo = { [weak self] arguments in await self?.openLocalExtensionDemo(arguments) }
            if ProcessInfo.processInfo.arguments.contains("-addons-check") {
                Task { [weak self] in await self?.runAddonsCheck() }
            }
            if ProcessInfo.processInfo.arguments.contains("-cloudstream-check") {
                Task { [weak self] in
                    try? await Task.sleep(for: .seconds(2))
                    await self?.runCloudStreamCheck(ProcessInfo.processInfo.arguments)
                }
            }
        #endif
    }

    /// The real stores on disk, falling back to in-memory ones (with `startupError` set) if the
    /// disk ones cannot be opened.
    static func live() -> AppModel {
        do {
            let database = try AppDatabase.onDisk()
            // No automatic challenge solver: a Cloudflare check surfaces as the source's error, and
            // the user passes it in the in-app browser, whose cookies and User-Agent the sources
            // then reuse (`browserUserAgents`). Where those still get challenged, the host's
            // requests are sent from a hidden page of that browser (`browserTransport`).
            let environment = SourceEnvironment(
                webViewRunner: ExtensionWebViewRunner(),
                browserUserAgents: .shared,
                browserTransport: WebViewBrowserTransport.shared,
                browserRouting: .shared
            )
            let extensions = try ExtensionManager(
                directory: ExtensionManager.defaultDirectory(),
                environment: environment
            )
            let aidoku = try AixSourceManager(
                directory: AixSourceManager.defaultDirectory(),
                environment: environment,
                log: { aidokuLogger.debug("\($0, privacy: .public)") }
            )
            return AppModel(database: database, extensions: extensions, aidoku: aidoku)
        } catch {
            logger.error("Startup failed: \(error.localizedDescription, privacy: .public)")
            let model = AppModel(
                database: inMemoryDatabase(),
                extensions: ExtensionManager(directory: FileManager.default.temporaryDirectory)
            )
            model.startupError = error.localizedDescription
            return model
        }
    }

    /// An in-memory app for previews and tests.
    static func preview() -> AppModel {
        AppModel(
            database: inMemoryDatabase(),
            extensions: ExtensionManager(directory: FileManager.default.temporaryDirectory
                .appendingPathComponent(UUID().uuidString)),
            // Not the app's saved outcomes: previews and tests record into their own.
            health: SourceHealthMonitor(defaults: nil),
            mediaDirectory: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        )
    }

    /// An empty in-memory database. Creating one only fails if SQLite itself is broken.
    private static func inMemoryDatabase() -> AppDatabase {
        do {
            return try AppDatabase.inMemory()
        } catch {
            preconditionFailure("Could not create an in-memory database: \(error)")
        }
    }

    /// Loads installed extensions and Aidoku sources. Called once when the app starts.
    func start() async {
        nowPlaying.attach(app: self)
        // The two managers are separate actors: load them side by side.
        async let javaScript: Void = extensions.loadInstalled()
        async let aidokuSources: Void = aidoku.loadInstalled()
        _ = await (javaScript, aidokuSources)
        await refreshSources()
    }

    /// Once per device: books downloaded before a book took its files-only entry's place get it now
    /// (docs/NOVELS_PLAN.md, "The book takes the page's place"). The flag is set only after the pass worked.
    func placeDownloadedBooksOnce() async {
        let flag = "novels.bookPlace.v1"
        guard !UserDefaults.standard.bool(forKey: flag) else { return }
        do {
            if try await database.placeDownloadedBooks() > 0 {
                MediaModeStore.shared.libraryChanged()
            }
            UserDefaults.standard.set(true, forKey: flag)
        } catch {
            // Tried again at the next start.
        }
    }

    /// Keeps the old built-in repository and source list for users who installed from them (see
    /// `AppPreferences.adoptImplicitRepositories`).
    func adoptImplicitRepositories(preferences: AppPreferences) async {
        await preferences.adoptImplicitRepositories(installedFrom: extensions.installedExtensions().map(\.repository))
        await AidokuSourceLists.shared.adoptImplicitLists(installedFrom: aidoku.installedSources().compactMap(\.list))
    }

    /// Re-reads the installed sources and remembers their names for when an extension is removed.
    func refreshSources() async {
        let javaScript: [any InstalledSource] = await extensions.sources()
        let aidokuSources: [any InstalledSource] = await aidoku.sources()
        let suwayomiSources = suwayomi.sources()
        let localSources = localExtensions.sources()
        sources = javaScript + aidokuSources + suwayomiSources + localSources
        LocalCoverRouting.shared.set(localSources.compactMap { $0 as? LocalExtensionSource })
        var origins: [Int64: String] = [:]
        for installed in await extensions.installedExtensions() {
            for source in installed.sources {
                origins[source.id] = Self.repositoryLabel(installed.repository)
            }
        }
        for installed in await aidoku.installedSources() {
            origins[installed.source.id] = installed.list.map(Self.repositoryLabel) ?? "Installed from a file"
        }
        for case let source as SuwayomiSource in suwayomiSources {
            origins[source.id] = "Suwayomi · \(source.serverName)"
        }
        for record in localExtensions.installed {
            let label = URL(string: record.repository).map(Self.repositoryLabel) ?? "On this iPhone"
            for source in record.info.sources {
                origins[Int64(source.id) ?? 0] = "\(label) · on this iPhone"
            }
        }
        sourceOrigins = origins
        for source in sources {
            try? await database.rememberSource(id: source.id, name: source.name, lang: source.lang)
        }
    }

    /// Which repository or source list each installed source came from, as a short label.
    private(set) var sourceOrigins: [Int64: String] = [:]

    /// A short name for a repository address: the GitHub repository for raw.githubusercontent
    /// links, the account for github.io pages, else the host.
    nonisolated static func repositoryLabel(_ url: URL) -> String {
        let host = url.host ?? url.absoluteString
        let parts = url.pathComponents.filter { $0 != "/" }
        if host == "raw.githubusercontent.com", parts.count >= 2 {
            return parts[1]
        }
        if host.hasSuffix(".github.io") {
            return String(host.dropLast(".github.io".count))
        }
        return host.hasPrefix("www.") ? String(host.dropFirst(4)) : host
    }

    /// Manga stored on the device (J2K's local source).
    let localSource = LocalSource()

    /// An installed source, for things the local source lacks (settings, filters, base URL).
    func source(id: Int64) -> (any InstalledSource)? {
        sources.first { $0.id == id }
    }

    /// Any source by ID, the local source included: what reading, updating and browsing use.
    func catalog(id: Int64) -> (any Source)? {
        id == LocalSource.sourceID ? localSource : source(id: id)
    }

    /// The source's site with a trailing slash: the `Referer` covers are requested with, and
    /// the page "Open in browser" opens.
    func referer(sourceID: Int64) -> String? {
        source(id: sourceID).map { "\($0.baseURL)/" }
    }

    /// A source's name even when its extension is not installed, as J2K's StubSource.
    func sourceName(id: Int64) async -> String {
        if id == LocalSource.sourceID {
            return localSource.name
        }
        if let source = source(id: id) {
            return source.displayName
        }
        return await (try? database.sourceName(id: id)) ?? "Source \(id)"
    }
}
