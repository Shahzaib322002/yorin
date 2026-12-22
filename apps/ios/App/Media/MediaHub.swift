import Foundation
import MangaData
import MediaRuntime
import Observation
import os

/// The app's media side: the media source manager and its installed sources. Nothing starts (no files, no network)
/// until the media feature is switched on.
@MainActor
@Observable
final class MediaHub {
    /// An installed source as the lists show it.
    struct SourceSummary: Identifiable, Hashable {
        let id: Int64
        let name: String
        let lang: String
        let types: [String]
        let iconURL: URL?
        let isVerified: Bool
        let hasSettings: Bool
        let version: String
        let repository: URL
        /// An Aniyomi extension running on this iPhone (the others are media source extensions).
        var isAniyomi = false

        init(_ installed: MediaSourceManager.Installed) {
            id = installed.id
            name = installed.entry.name
            lang = installed.entry.lang
            types = installed.entry.types
            iconURL = installed.entry.iconURL
            isVerified = installed.isVerified
            hasSettings = installed.entry.hasSettings || !installed.description.settings.isEmpty
            version = installed.entry.version
            repository = installed.entry.repository
        }

        /// A source of an Aniyomi extension running on this iPhone (LocalExtensionsHub.animeSources).
        init(id: Int64, name: String, lang: String, iconURL: URL?, version: String, repository: URL) {
            self.id = id
            self.name = name
            self.lang = lang
            types = ["anime"]
            self.iconURL = iconURL
            isVerified = true
            hasSettings = false
            self.version = version
            self.repository = repository
            isAniyomi = true
        }

        /// Whether the source serves this mode (anime sources are never listed under Movies & TV).
        func serves(_ mode: MediaMode) -> Bool {
            let lowered = Set(types.map { $0.lowercased() })
            switch mode {
            case .manga: return false
            case .anime: return lowered.isEmpty || lowered.contains("anime")
            case .moviesTV: return !lowered.isDisjoint(with: ["tv", "movie", "movies", "series"])
            case .novels: return false
            }
        }
    }

    private(set) var installed: [SourceSummary] = []
    /// Aniyomi sources on this iPhone, native like the others: what is listed, and the host answering for each.
    @ObservationIgnored var localSources: () -> [(summary: SourceSummary, host: MediaSourceHost)] = { [] }
    @ObservationIgnored private var localHosts: [Int64: MediaSourceHost] = [:]
    private(set) var broken: [MediaSourceManager.Broken] = []
    private(set) var started = false
    private(set) var startError: String?

    @ObservationIgnored let database: AppDatabase
    /// Stremio add-ons (Movies & TV), created on first use.
    @ObservationIgnored private(set) lazy var stremio = StremioHub(database: database)
    /// Personal media servers (Jellyfin, Emby). Cheap to create: it only reads the server list.
    @ObservationIgnored let jellyfin = JellyfinHub()
    /// Shared folders (WebDAV, SMB). Cheap to create: it only reads the share list.
    @ObservationIgnored let shares = ShareHub()
    /// Nuvio-format plugins (Extensions & Add-ons › Plugins), created on first use.
    @ObservationIgnored private(set) lazy var plugins = NuvioPlugins()
    @ObservationIgnored private let directory: URL?
    @ObservationIgnored private var managerStorage: MediaSourceManager?
    @ObservationIgnored private var startTask: Task<Void, Never>?

    init(database: AppDatabase, directory: URL? = nil) {
        self.database = database
        self.directory = directory
    }

    /// The manager, created on first use.
    var manager: MediaSourceManager {
        if let managerStorage {
            return managerStorage
        }
        let folder = directory ?? (try? MediaSourceManager.defaultDirectory())
            ?? FileManager.default.temporaryDirectory.appendingPathComponent("MediaSources")
        let manager = MediaSourceManager(directory: folder, store: database)
        managerStorage = manager
        return manager
    }

    /// Loads installed sources. Safe to call repeatedly. No repository is built in: the user adds them.
    func start() async {
        if let startTask {
            return await startTask.value
        }
        let task = Task { @MainActor in
            await manager.loadInstalled()
            await refresh()
            started = true
        }
        startTask = task
        await task.value
    }

    /// Re-reads installed and broken sources (after an install, update or removal).
    func refresh() async {
        let local = localSources()
        localHosts = Dictionary(local.map { ($0.summary.id, $0.host) }, uniquingKeysWith: { first, _ in first })
        installed = await (manager.installedSources().map(SourceSummary.init) + local.map(\.summary)).sorted {
            $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending
        }
        broken = await manager.brokenSources()
    }

    func host(for id: Int64) async -> MediaSourceHost? {
        if let local = localHosts[id] {
            return local
        }
        return await manager.host(for: id)
    }

    func source(id: Int64) -> SourceSummary? {
        installed.first { $0.id == id }
    }

    func sourceName(id: Int64) -> String {
        if id == MediaRecord.anilistSourceID {
            return AniListTitle.name
        }
        if let server = jellyfin.server(id) {
            return server.name
        }
        if let share = shares.share(id) {
            return share.name
        }
        if id == LocalVideos.sourceID {
            return LocalVideos.name
        }
        return source(id: id)?.name ?? "Source not installed"
    }

    func sources(for mode: MediaMode) -> [SourceSummary] {
        installed.filter { $0.serves(mode) }
    }
}
