import Foundation
import MangaCore
import MangaData
import Observation
import os
import UIKit
import YorinAccount

/// What the TV app shares: the library database (in Caches), the optional account and the phone transfer.
@MainActor
@Observable
final class TVModel {
    let database: AppDatabase
    let account: TVAccountController
    let transfer = TVTransferController()
    let media: TVMedia
    /// The installed manga sources (JavaScript and Aidoku), for browsing and the reader.
    let manga = TVMangaHub()
    /// Jellyfin and Emby servers: the list, sign-in and a client per server (the hub iOS uses).
    let servers = JellyfinHub()
    /// The tracker logins (AniList, MyAnimeList, Kitsu, Trakt, Simkl) and the media tracking on top of them: the same
    /// classes iOS runs. Rebuilt after tokens arrive from the phone (`reloadTrackers`), which read them at creation.
    private(set) var tracking: TrackingManager
    private(set) var mediaTracking: MediaTrackingManager
    /// Goes up when a tracker signs in or out, for the screens that list them.
    private(set) var loginRevision = 0
    let reachability = TVReachability()
    private(set) var startupError: String?
    /// False only while the debug seed fills the in-memory library.
    var ready = true
    @ObservationIgnored private var browseModels: [TVMode: TVBrowseModel] = [:]
    /// The library as last counted; nil before the first count.
    private(set) var counts: CloudLocalCounts?

    @ObservationIgnored private let defaults = UserDefaults.standard
    private static let logger = Logger(subsystem: "Yorin", category: "tv")

    /// First launch: offer sign-in and Receive from iPhone until the user finishes or skips once.
    var setupDone: Bool {
        didSet { defaults.set(setupDone, forKey: TVStorage.setupDoneKey) }
    }

    private var noticeDismissed: Bool {
        didSet { defaults.set(noticeDismissed, forKey: TVStorage.noticeDismissedKey) }
    }

    init(database: AppDatabase, startupError: String? = nil) {
        self.database = database
        media = TVMedia(database: database)
        let tracking = TrackingManager()
        self.tracking = tracking
        let mediaTracking = MediaTrackingManager(database: database, service: .live(tracking))
        // No Undo or Ask on the remote: a watched episode is sent unless the setting is Never.
        if mediaTracking.updateMode == .ask {
            mediaTracking.updateMode = .always
        }
        self.mediaTracking = mediaTracking
        self.startupError = startupError
        account = TVAccountController(defaults: .standard)
        setupDone = defaults.bool(forKey: TVStorage.setupDoneKey)
        noticeDismissed = defaults.bool(forKey: TVStorage.noticeDismissedKey)
    }

    static func live() -> TVModel {
        #if DEBUG
            if TVSeed.enabled, let memory = try? AppDatabase.inMemory() {
                if CommandLine.arguments.contains("-tvTrackersSeed") {
                    // A placeholder login, so the Trackers screen shows a signed-in row (the token is never valid).
                    Keychain.set("debug-token", for: "tracker.simkl.token")
                    UserDefaults.standard.set("seed_user", forKey: "simkl_user_name")
                }
                let model = TVModel(database: memory)
                if TVSeed.serversSeeded {
                    model.servers.debugSeed(TVSeed.serverRecord)
                }
                model.setupDone = true
                model.ready = false
                Task {
                    await TVSeed.populate(memory)
                    await model.refreshCounts()
                    model.ready = true
                }
                return model
            }
        #endif
        do {
            return try TVModel(database: AppDatabase.onDisk(at: TVStorage.databaseURL()))
        } catch {
            logger.error("Startup failed: \(error.localizedDescription, privacy: .public)")
            let memory = (try? AppDatabase.inMemory()) ?? { preconditionFailure("No in-memory database") }()
            return TVModel(database: memory, startupError: error.localizedDescription)
        }
    }

    /// Reads the tracker logins again (after Receive from iPhone or a TV sign-in wrote them to the Keychain).
    func reloadTrackers() {
        let tracking = TrackingManager()
        self.tracking = tracking
        let mode = mediaTracking.updateMode
        mediaTracking = MediaTrackingManager(database: database, service: .live(tracking))
        mediaTracking.updateMode = mode
    }

    /// A sign-in finished on the TV: the manager keeps the tokens, so views and the next scrobble see it.
    func trackerLoggedIn(_: TrackerID) {
        loginRevision += 1
    }

    /// The page model of Home, Anime or Movies & TV, kept so switching sections doesn't reload the rows.
    func browse(_ mode: TVMode) -> TVBrowseModel {
        if let existing = browseModels[mode] {
            return existing
        }
        let created = TVBrowseModel(mode: mode)
        browseModels[mode] = created
        return created
    }

    var libraryIsEmpty: Bool {
        guard let counts else { return false }
        return counts.library == 0 && counts.progress == 0 && counts.categories == 0
    }

    /// Not signed in, a library existed before and now it is gone: tvOS cleared the storage.
    var showsPurgeNotice: Bool {
        setupDone && !account.isSignedIn && libraryIsEmpty && defaults.bool(forKey: TVStorage.hadLibraryKey)
            && !noticeDismissed
    }

    func dismissPurgeNotice() {
        noticeDismissed = true
    }

    func start() async {
        await refreshCounts()
        // An empty database with a remembered sync position is a purged one: pull everything again.
        if libraryIsEmpty {
            await account.resetForFullPull(database: database)
        }
        await account.start(model: self)
        await refreshCounts()
    }

    func becameActive() {
        account.appBecameActive(model: self)
    }

    /// Recounts the library and remembers that there was one, for the purge notice.
    func refreshCounts() async {
        counts = try? await database.cloudCounts()
        #if DEBUG
            // The debug seed's in-memory library is not the TV's: it must not arm the purge notice for a later launch.
            if TVSeed.enabled { return }
        #endif
        if let counts, counts.library > 0 || counts.progress > 0 {
            defaults.set(true, forKey: TVStorage.hadLibraryKey)
            noticeDismissed = false
        }
    }

    /// A Receive from iPhone payload: the backup is restored the way iOS restores one (merged into the library).
    func importTransfer(_ plain: Data) async throws -> TVTransferSummary {
        let payload = try JSONDecoder().decode(TVTransferPayload.self, from: plain)
        var summary = TVTransferSummary(device: payload.device)
        if let text = payload.backup, let data = Data(base64Encoded: text) {
            let result = try await database.restore(Backup.decode(data))
            summary.library = result.mangaRestored + result.mediaRestored
            summary.errors = result.errors.count
        }
        let imported = await TVTransferImport.run(payload, database: database, media: media)
        summary.addons = imported.addons
        summary.sources = imported.sources
        summary.sourceFailures = imported.sourceFailures
        summary.trackers = imported.trackers
        reloadTrackers()
        await refreshCounts()
        await account.sync(model: self, reason: "transfer")
        return summary
    }
}

struct TVTransferSummary: Equatable {
    var device: String
    var library = 0
    var errors = 0
    var addons = 0
    var sources = 0
    var sourceFailures: [String] = []
    var trackers = 0

    /// What else arrived, one line each.
    var lines: [String] {
        var lines: [String] = []
        if addons > 0 {
            lines.append("\(addons) add-on\(addons == 1 ? "" : "s") installed.")
        }
        if sources > 0 {
            lines.append("\(sources) video source\(sources == 1 ? "" : "s") installed.")
        }
        if trackers > 0 {
            lines.append("\(trackers) tracker login\(trackers == 1 ? "" : "s") saved.")
        }
        lines += sourceFailures.prefix(3).map { "Couldn't install \($0)" }
        return lines
    }
}
