import CryptoKit
import Foundation
import MangaData
import MediaCore
import Observation
import os
import SourceRuntime

/// An installed Stremio add-on: its `stremio_addon` row key (the manifest URL, or a `stremio-secret://`
/// placeholder for a configured URL kept in the Keychain) and what the client needs.
struct InstalledStremioAddon: Identifiable, Hashable {
    let key: String
    var ref: StremioAddonRef
    var addedAt: Millis

    var id: String {
        key
    }

    var manifest: StremioManifest {
        ref.manifest
    }

    var name: String {
        ref.name
    }

    var isBuiltIn: Bool {
        StremioDefaults.isDefault(key)
    }

    /// An Aniyomi extension running on this iPhone (LocalAniyomiBridge), not a stored add-on.
    var isOnThisIPhone: Bool {
        LocalAniyomiAddons.isLocal(key)
    }

    /// "Catalogs · Show info · Streams · Subtitles".
    var servesLine: String {
        let names: [(String, String)] = [
            ("catalog", "Catalogs"), ("meta", "Show info"), ("stream", "Streams"), ("subtitles", "Subtitles"),
        ]
        return names.filter { manifest.serves(resource: $0.0) }.map(\.1).joined(separator: " · ")
    }
}

/// A manifest fetched for the "Add add-on" preview card, not installed yet.
struct StremioAddonPreview: Identifiable, Hashable {
    let url: String
    let manifest: StremioManifest

    var id: String {
        url
    }
}

/// The installed Stremio add-ons (`stremio_addon`, in priority order) and every request made to them. Cinemeta and
/// OpenSubtitles v3 are seeded once from bundled manifests (so they work offline on the first launch); manifests
/// refresh once a day; each request's outcome goes to source health under `md5("stremio-addon/<manifest id>")`.
/// Configured URLs (tokens in the query or path) are kept in the Keychain; backups carry only the placeholder.
@MainActor
@Observable
final class StremioHub {
    enum Keys {
        static let seeded = "stremio_defaults_seeded"
        static let lastRefresh = "stremio_manifest_refresh"
        static let remembered = "stremio_remembered_addon"
    }

    private(set) var addons: [InstalledStremioAddon] = []
    private(set) var started = false

    @ObservationIgnored let database: AppDatabase
    @ObservationIgnored let client: StremioClient
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private var startTask: Task<Void, Never>?
    private static let logger = Logger(subsystem: "Tachiyomi", category: "stremio")
    static let refreshInterval: TimeInterval = 24 * 3600

    /// The app's hub, for the player's subtitle search (the player has no app model).
    weak static var current: StremioHub?

    /// The stream client for add-ons the Yorin engine serves: its own session, so a request may wait for the
    /// extension (the shared one gives up after 20 s without data).
    @ObservationIgnored let engineClient: StremioClient
    /// Whether an add-on (by manifest URL) is served by the Yorin engine on this iPhone or a Yorin Server; set by
    /// `AppModel` from `YorinServerHub.servesAddon`.
    @ObservationIgnored var isEngineAddon: (String) -> Bool = YorinServerEnginePort.isEngineLoopback

    /// Where the engine on this iPhone stands (`.off` when it isn't there), set by `AppModel`: a request to it that
    /// fails because it is still starting waits for it instead (`EngineStartWait`).
    @ObservationIgnored var engineState: @MainActor () -> YorinServerNoAnswer.Engine = { .off }

    init(database: AppDatabase, defaults: UserDefaults = .standard, http: (any MediaHTTP)? = nil) {
        self.database = database
        self.defaults = defaults
        defer { Self.current = self }
        var transport: any MediaHTTP =
            LocalAniyomiHTTP(inner: http ?? URLSessionMediaHTTP(session: TrackerHTTP.session))
        #if DEBUG
            transport = StremioFixture.wrap(transport)
        #endif
        let cache = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first?
            .appendingPathComponent("stremio", isDirectory: true)
        if let cache {
            try? FileManager.default.createDirectory(at: cache, withIntermediateDirectories: true)
        }
        client = StremioClient(http: transport, cacheDirectory: cache)
        let engineConfiguration = URLSessionConfiguration.ephemeral
        engineConfiguration.timeoutIntervalForRequest = 90
        engineConfiguration.timeoutIntervalForResource = 90
        engineConfiguration.waitsForConnectivity = false
        var engineTransport: any MediaHTTP =
            LocalAniyomiHTTP(inner: http ??
                URLSessionMediaHTTP(session: URLSession(configuration: engineConfiguration)))
        #if DEBUG
            engineTransport = StremioFixture.wrap(engineTransport)
        #endif
        engineClient = StremioClient(
            http: engineTransport,
            cacheDirectory: nil,
            streamTimeout: StreamLookup.engineTimeout + .seconds(10)
        )
    }

    /// Every add-on as the client sees it, in order.
    var refs: [StremioAddonRef] {
        addons.map(\.ref)
    }

    /// Seeds the defaults once, loads the add-ons, and refreshes the manifests when a day has passed.
    func start() async {
        if let startTask {
            return await startTask.value
        }
        let task = Task { @MainActor in
            if !defaults.bool(forKey: Keys.seeded) {
                let existing = await Set(((try? database.stremioAddons()) ?? []).map(\.transportURL))
                for snapshot in StremioDefaults.snapshots where !existing.contains(snapshot.manifestURL) {
                    try? await database.saveStremioAddon(StremioAddonRecord(
                        transportURL: snapshot.manifestURL,
                        manifestJSON: snapshot.manifestJSON,
                        position: snapshot.position,
                        enabled: true,
                        addedAt: .now
                    ))
                }
                defaults.set(true, forKey: Keys.seeded)
            }
            #if DEBUG
                await installFixtureIfAsked()
            #endif
            await reload()
            started = true
            let last = defaults.double(forKey: Keys.lastRefresh)
            if Date().timeIntervalSince1970 - last > Self.refreshInterval {
                Task { await refreshManifests() }
            }
        }
        startTask = task
        await task.value
    }

    func reload() async {
        let rows = await (try? database.stremioAddons()) ?? []
        addons = rows.compactMap { row in
            guard let manifest = StremioManifest.parse(row.manifestJSON) else { return nil }
            var url = row.transportURL
            var needsSetup = false
            if StremioSecrets.isPlaceholder(row.transportURL) {
                if let secret = Keychain.get(Self.secretKey(row.transportURL)) {
                    url = secret
                } else {
                    needsSetup = true
                }
            }
            let ref = StremioAddonRef(
                manifestURL: url,
                manifest: manifest,
                enabled: row.enabled,
                needsSetup: needsSetup,
                position: row.position
            )
            return InstalledStremioAddon(key: row.transportURL, ref: ref, addedAt: row.addedAt)
        }
        .sorted { $0.ref.position < $1.ref.position }
        // Aniyomi extensions running on this iPhone, after the user's own; not stored, so never backed up or synced.
        let last = addons.map(\.ref.position).max() ?? -1
        addons += LocalAniyomiBridge.shared.addonRefs(after: last).map {
            InstalledStremioAddon(key: $0.manifestURL, ref: $0, addedAt: .now)
        }
    }

    // MARK: Managing

    /// Fetches the manifest behind what the user pasted.
    func preview(_ input: String) async throws -> StremioAddonPreview {
        guard let url = StremioRoutes.normalizeInstallLink(input) else { throw StremioHubError.badLink }
        return try await StremioAddonPreview(url: url, manifest: client.manifest(url: url))
    }

    /// The installed add-on a preview would replace (same manifest id).
    func replaced(by preview: StremioAddonPreview) -> InstalledStremioAddon? {
        addons.first { $0.manifest.id == preview.manifest.id }
    }

    /// Installs at the end of the list, or in place of the add-on with the same id (keeping its position and
    /// switch), which is how a reconfigured URL is applied.
    func install(_ preview: StremioAddonPreview) async throws {
        await start()
        let replaced = replaced(by: preview)
        let key: String
        if StremioSecrets.isSecret(manifestURL: preview.url, configurable: preview.manifest.configurable) {
            key = StremioSecrets.placeholderKey(for: preview.url)
            Keychain.set(preview.url, for: Self.secretKey(key))
        } else {
            key = preview.url
        }
        if let replaced, replaced.key != key {
            try await database.removeStremioAddon(transportURL: replaced.key)
            if StremioSecrets.isPlaceholder(replaced.key) {
                Keychain.set(nil, for: Self.secretKey(replaced.key))
            }
        }
        try await database.saveStremioAddon(StremioAddonRecord(
            transportURL: key,
            manifestJSON: preview.manifest.raw,
            position: replaced?.ref.position ?? ((addons.map(\.ref.position).max() ?? -1) + 1),
            enabled: replaced?.ref.enabled ?? true,
            addedAt: .now
        ))
        await reload()
        MediaModeStore.shared.libraryChanged()
    }

    func remove(_ addon: InstalledStremioAddon) async {
        guard !addon.isOnThisIPhone else { return }
        try? await database.removeStremioAddon(transportURL: addon.key)
        if StremioSecrets.isPlaceholder(addon.key) {
            Keychain.set(nil, for: Self.secretKey(addon.key))
        }
        await reload()
        MediaModeStore.shared.libraryChanged()
    }

    func setEnabled(_ addon: InstalledStremioAddon, _ enabled: Bool) async {
        // An extension on this iPhone is managed in Settings › Sources › On this iPhone, never stored here.
        guard !addon.isOnThisIPhone else { return }
        try? await database.saveStremioAddon(record(addon, enabled: enabled))
        await reload()
        MediaModeStore.shared.libraryChanged()
    }

    /// Saves the list's order as the stream priority.
    func reorder(_ ordered: [InstalledStremioAddon]) async {
        addons = ordered
        for (index, addon) in ordered.enumerated() where addon.ref.position != index && !addon.isOnThisIPhone {
            try? await database.saveStremioAddon(record(addon, position: index))
        }
        await reload()
    }

    /// Re-reads every manifest; a failing add-on keeps its last one and is marked in source health.
    func refreshManifests() async {
        for addon in addons where !addon.ref.needsSetup && !addon.isOnThisIPhone {
            do {
                let manifest = try await client.manifest(url: addon.ref.manifestURL)
                record(addon.ref, .details, error: nil)
                if manifest.raw != addon.manifest.raw {
                    var row = record(addon)
                    row.manifestJSON = manifest.raw
                    try? await database.saveStremioAddon(row)
                }
            } catch {
                record(addon.ref, .details, error: error)
            }
        }
        defaults.set(Date().timeIntervalSince1970, forKey: Keys.lastRefresh)
        await reload()
    }

    private func record(_ addon: InstalledStremioAddon, enabled: Bool? = nil, position: Int? = nil)
        -> StremioAddonRecord {
        StremioAddonRecord(
            transportURL: addon.key,
            manifestJSON: addon.manifest.raw,
            position: position ?? addon.ref.position,
            enabled: enabled ?? addon.ref.enabled,
            addedAt: addon.addedAt
        )
    }

    static func secretKey(_ placeholder: String) -> String {
        "stremio.secret." + placeholder
    }

    // MARK: Requests

    /// The show info: the first meta add-on that answers (Cinemeta by default), then the next on failure.
    func meta(type: String, id: String) async -> StremioMeta? {
        await metaAnswer(type: type, id: id)?.meta
    }

    /// `meta`, with the key (`stremio_addon` row) of the add-on that answered.
    func metaAnswer(type: String, id: String) async -> (meta: StremioMeta, addonKey: String?)? {
        await start()
        lastMetaFailure = nil
        let answering = StremioSelection.answering(refs, resource: "meta", type: type, id: id)
        for addon in answering {
            do {
                let meta = try await client.meta(manifestURL: addon.manifestURL, type: type, id: id)
                record(addon, .details, error: nil)
                if let meta {
                    return (meta, addons.first { $0.ref.manifestURL == addon.manifestURL }?.key)
                }
            } catch {
                record(addon, .details, error: error)
                let reason = (error as? StremioError)?.description ?? error.localizedDescription
                lastMetaFailure = "\(addon.name) couldn't open this title (\(reason)). "
                    + "The add-on or its site may not work right now."
            }
        }
        return nil
    }

    /// Why the last `metaAnswer` found nothing when an add-on that should have it failed, for the show page.
    private(set) var lastMetaFailure: String?

    /// Every enabled stream add-on that answers, merged in add-on order.
    func streams(type: String, videoID: String) async -> StremioStreamResult {
        await start()
        let (result, outcomes) = await client.streams(from: refs, type: type, videoId: videoID)
        recordOutcomes(outcomes)
        return result
    }

    /// Whether any installed add-on serves streams (the bundled ones serve only metadata and subtitles).
    var hasStreamAddons: Bool {
        addons.contains { addon in addon.manifest.resources.contains { $0.name == "stream" } }
    }

    /// The usable add-ons that answer `stream/<type>/<videoID>`, in order (one row each in the live stream list).
    func streamAddons(type: String, videoID: String) -> [StremioAddonRef] {
        StremioSelection.answering(refs, resource: "stream", type: type, id: videoID)
    }

    /// How long the live stream list lets this add-on take: the engine's add-ons get `StreamLookup.engineTimeout`,
    /// every other add-on the default (nil).
    func lookupTimeout(for addon: StremioAddonRef) -> Duration? {
        isEngineAddon(addon.manifestURL) ? StreamLookup.engineTimeout : nil
    }

    /// One add-on's streams, grouped under its name; its failure is thrown and counted for its health. An answer
    /// the engine marks partial comes back with `isPartial`.
    func streams(from addon: StremioAddonRef, type: String, videoID: String) async throws -> StremioStreamResult {
        do {
            let answer: (streams: [StremioStream], isPartial: Bool)
            if isEngineAddon(addon.manifestURL) {
                let client = engineClient
                let ask = {
                    try await client.streamsAnswer(manifestURL: addon.manifestURL, type: type, videoId: videoID)
                }
                answer = YorinServerEnginePort.isEngineLoopback(addon.manifestURL)
                    ? try await EngineStartWait.run(engine: engineState, operation: ask)
                    : try await ask()
            } else {
                answer = try await client.streamsAnswer(manifestURL: addon.manifestURL, type: type, videoId: videoID)
            }
            record(addon, .details, error: nil)
            return StremioStreams.map(answer.streams, addonName: addon.name, isPartial: answer.isPartial)
        } catch {
            if !(error is CancellationError) {
                record(addon, .details, error: StremioAddonFailure(text: StremioError.text(error)))
            }
            throw error
        }
    }

    // MARK: Anime

    /// Installed add-ons that take anime ids (Kitsu, or IMDb only), in order.
    var animeAddons: [InstalledStremioAddon] {
        addons.filter { AnimeStremio.support($0.manifest) != .none }
    }

    /// Usable add-ons that answer anime ids: every one is asked for anime (`docs/stremio-anime.md`).
    var animeRefs: [StremioAddonRef] {
        refs.filter { $0.isUsable && AnimeStremio.usedForAnime($0.manifest) }
    }

    /// Anime episodes: each add-on on for anime asked for the first of `refs` it answers, merged in add-on order.
    /// Nothing is asked when no add-on would answer.
    func bridgeStreams(refs: [StremioRef]) async -> StremioStreamResult {
        await start()
        let requests = AnimeStremioBridge.requests(animeRefs, refs: refs)
        guard !requests.isEmpty else { return StremioStreams.merge([]) }
        let byURL = Dictionary(requests.map { ($0.addon.manifestURL, $0.ref) }) { first, _ in first }
        let client = client
        let outcomes = await StremioClient.ask(requests.map(\.addon)) { addon in
            guard let ref = byURL[addon.manifestURL] else { return StremioStreams.merge([]) }
            let streams = try await client.streams(manifestURL: addon.manifestURL, type: ref.type, videoId: ref.id)
            return StremioStreams.map(streams, addonName: addon.name)
        }
        recordOutcomes(outcomes)
        return StremioStreams.merge(outcomes.compactMap(\.value))
    }

    /// Subtitles from every subtitle add-on that answers `subtitles/<movie|series>/<imdb>[:S:E]`.
    func subtitles(type: String, videoID: String, hints: StremioFileHints? = nil) async -> [SubtitleRef] {
        await start()
        let (subtitles, outcomes) = await client.subtitles(from: refs, type: type, videoId: videoID, hints: hints)
        recordOutcomes(outcomes)
        return subtitles
    }

    func catalog(
        _ addon: StremioAddonRef,
        _ catalog: StremioCatalog,
        extras: [StremioExtraValue] = []
    ) async throws -> [StremioMetaPreview] {
        do {
            let items = try await client.catalog(manifestURL: addon.manifestURL, catalog: catalog, extras: extras)
            record(addon, .browse, error: nil)
            return items
        } catch {
            record(addon, .browse, error: error)
            throw error
        }
    }

    /// The player's online subtitles: every subtitle add-on that answers, else OpenSubtitles v3 directly when the
    /// hub isn't there (it always is in the app).
    nonisolated static func playerSubtitles(imdb: String, season: Int?, episode: Int?) async -> [SubtitleRef] {
        if let hub = await current {
            let type = season == nil ? "movie" : "series"
            let videoID = season.map { "\(imdb):\($0):\(episode ?? 1)" } ?? imdb
            return await hub.subtitles(type: type, videoID: videoID)
        }
        return await OpenSubtitlesAddon(http: URLSessionMediaHTTP())
            .subtitles(imdbId: imdb, season: season, episode: episode)
    }

    // MARK: Remembered add-on per title

    /// The add-on the user last picked for a title, so Play starts on it.
    func rememberedAddon(for entryURL: String) -> String? {
        (defaults.dictionary(forKey: Keys.remembered) as? [String: String])?[entryURL]
    }

    func remember(addonName: String, for entryURL: String) {
        var all = defaults.dictionary(forKey: Keys.remembered) as? [String: String] ?? [:]
        all[entryURL] = addonName
        if all.count > 500 {
            all = Dictionary(uniqueKeysWithValues: all.suffix(400).map { ($0.key, $0.value) })
        }
        defaults.set(all, forKey: Keys.remembered)
    }

    // MARK: Health

    /// `md5("stremio-addon/<manifest id>")`, as a source id.
    static func healthID(_ manifestID: String) -> Int64 {
        let digest = Insecure.MD5.hash(data: Data("stremio-addon/\(manifestID)".utf8))
        let high = digest.prefix(8).reduce(UInt64(0)) { ($0 << 8) | UInt64($1) }
        return Int64(bitPattern: high & UInt64(Int64.max))
    }

    func health(_ addon: InstalledStremioAddon) -> SourceHealthStatus {
        SourceHealthMonitor.shared.status(Self.healthID(addon.manifest.id))
    }

    private func record(_ addon: StremioAddonRef, _ operation: SourceOperation, error: Error?) {
        SourceHealthMonitor.shared.record(Self.healthID(addon.manifest.id), operation, error: error)
    }

    private func recordOutcomes(_ outcomes: [StremioAddonOutcome<some Any>]) {
        for outcome in outcomes {
            record(outcome.addon, .details, error: outcome.errorText.map(StremioAddonFailure.init))
        }
    }

    #if DEBUG
        /// `-stremio-fixture` installs the debug fixture add-on (Test Streams) once.
        private func installFixtureIfAsked() async {
            let arguments = ProcessInfo.processInfo.arguments
            guard arguments.contains("-stremio-fixture") || arguments.contains(TVDebugSeed.argument),
                  let manifest = StremioManifest.parse(StremioFixture.manifestJSON) else { return }
            let rows = await (try? database.stremioAddons()) ?? []
            guard !rows.contains(where: { $0.transportURL == StremioFixture.manifestURL }) else { return }
            try? await database.saveStremioAddon(StremioAddonRecord(
                transportURL: StremioFixture.manifestURL,
                manifestJSON: manifest.raw,
                position: (rows.map(\.position).max() ?? -1) + 1,
                enabled: true,
                addedAt: .now
            ))
        }
    #endif
}

enum StremioHubError: LocalizedError {
    case badLink

    var errorDescription: String? {
        switch self {
        case .badLink: "That doesn't look like an add-on link. Paste the link that ends in manifest.json."
        }
    }
}

/// An add-on's failure as source health records it.
struct StremioAddonFailure: LocalizedError {
    let text: String

    var errorDescription: String? {
        text
    }
}
