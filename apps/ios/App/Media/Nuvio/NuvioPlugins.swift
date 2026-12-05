import CryptoKit
import Foundation
import MangaData
import MediaCore
import MediaRuntime
import Observation
import os

/// A provider's stored state: the user's switch and its downloaded script (by hash), or why the download failed.
struct NuvioProviderState: Codable, Hashable {
    var id: String
    var enabled: Bool
    var sha256: String?
    var version: String?
    var error: String?
}

/// A plugin repository as stored: the manifest text and its providers' states.
struct NuvioRepoState: Codable, Hashable, Identifiable {
    var url: String
    var manifestJSON: String
    var addedAt: Date
    var updatedAt: Date
    var providers: [NuvioProviderState]

    var id: String {
        url
    }
}

/// A repository read from a link, before it is added.
struct NuvioRepositoryPreview {
    var url: String
    var manifest: NuvioManifest
    var text: String
}

/// One plugin's answer for the stream list.
struct NuvioAnswer {
    var key: String
    var name: String
    var result: Result<[NuvioStream], NuvioRunError>
}

/// Nuvio-format plugins (Extensions & Add-ons › Plugins, `docs/NUVIO_PLUGINS.md`): repositories whose
/// `manifest.json` lists JavaScript providers. Scripts are downloaded with the repository (and on Update), stored
/// with their SHA-256 (checked before every run) and run by `NuvioHost` for movies and episodes with a TMDB id.
/// SkyStream repositories (`repo.json`, `docs/CLOUDSTREAM_SKYSTREAM.md`) are stored in their Yorin form, a Nuvio
/// manifest whose providers are `.sky` files: their `plugin.js` is what is stored, and it runs behind the adapter
/// with the title to search for. Plugins are third-party code the user chose to install: sandboxed, with the guarded
/// network client only.
@MainActor
@Observable
final class NuvioPlugins {
    /// What `supportedPlatforms` / `disabledPlatforms` call this app.
    static let platform = "ios"
    /// The user's own TMDB key (Keychain), passed to plugins as `TMDB_API_KEY` and used to find TMDB ids.
    static let tmdbKeyAccount = "plugins.tmdb-key"
    private static let resultTTL: TimeInterval = 10 * 60
    private static let errorTTL: TimeInterval = 60
    private static let logger = Logger(subsystem: "Yorin", category: "plugins")

    private(set) var repos: [NuvioRepoState] = []
    /// Bumped when the TMDB key changes, so views reading it refresh.
    private(set) var keyChanges = 0

    @ObservationIgnored private let directory: URL
    @ObservationIgnored private let transport: any MediaHTTPTransport
    @ObservationIgnored private var manifests: [String: NuvioManifest] = [:]
    @ObservationIgnored private var cache: [String: (Date, Result<[NuvioStream], NuvioRunError>)] = [:]

    init(directory: URL? = nil, transport: any MediaHTTPTransport = URLSessionMediaTransport()) {
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        self.directory = directory ?? support.appendingPathComponent("Plugins", isDirectory: true)
        self.transport = transport
        try? FileManager.default.createDirectory(at: scriptsDirectory, withIntermediateDirectories: true)
        if let data = try? Data(contentsOf: stateFile),
           let stored = try? JSONDecoder().decode([NuvioRepoState].self, from: data) {
            repos = stored
        }
    }

    private var stateFile: URL {
        directory.appendingPathComponent("plugins.json")
    }

    private var scriptsDirectory: URL {
        directory.appendingPathComponent("scripts", isDirectory: true)
    }

    // MARK: Reading

    /// `plugin:<manifest URL>#<id>`: the provider's key (its `SCRAPER_ID` and its row in the stream list).
    static func key(repoURL: String, id: String) -> String {
        "plugin:\(repoURL)#\(id)"
    }

    func manifest(_ repo: NuvioRepoState) -> NuvioManifest? {
        if let known = manifests[repo.url] {
            return known
        }
        let parsed = try? NuvioManifest.parse(repo.manifestJSON)
        manifests[repo.url] = parsed
        return parsed
    }

    func state(_ repo: NuvioRepoState, _ id: String) -> NuvioProviderState? {
        repo.providers.first { $0.id == id }
    }

    /// Whether the provider can run here: the repository has it on and doesn't exclude iOS.
    static func usable(_ entry: NuvioProviderEntry) -> Bool {
        entry.enabled && !entry.disabled(on: platform)
    }

    /// Whether the user's switch is on (always off where the provider can't run).
    func isEnabled(_ repo: NuvioRepoState, _ entry: NuvioProviderEntry) -> Bool {
        Self.usable(entry) && (state(repo, entry.id)?.enabled ?? true)
    }

    var tmdbKey: String? {
        _ = keyChanges
        return Keychain.get(Self.tmdbKeyAccount).flatMap { $0.isEmpty ? nil : $0 }
    }

    func setTMDBKey(_ key: String?) {
        let trimmed = key?.trimmingCharacters(in: .whitespacesAndNewlines)
        Keychain.set(trimmed?.isEmpty == false ? trimmed : nil, for: Self.tmdbKeyAccount)
        keyChanges += 1
        cache = [:]
    }

    /// Whether any plugin would run for `type`.
    func anyEnabled(_ type: NuvioMediaType) -> Bool {
        !runnable(type).isEmpty
    }

    private func runnable(_ type: NuvioMediaType) -> [(repo: NuvioRepoState, entry: NuvioProviderEntry)] {
        repos.flatMap { repo in
            (manifest(repo)?.providers ?? []).filter { entry in
                isEnabled(repo, entry) && entry.supports(type) && state(repo, entry.id)?.sha256 != nil
            }.map { (repo, $0) }
        }
    }

    // MARK: Repositories

    /// The repository behind a link, before adding it: its URL, the manifest and the text to store (a Nuvio
    /// manifest as it is, a SkyStream repository in its Yorin form). A CloudStream repository fails with its message.
    func preview(_ link: String) async throws -> (url: String, manifest: NuvioManifest, text: String) {
        let repo = try await SkyStream.loadRepository(link, fetch: manifestFetch)
        return (repo.url, repo.manifest, repo.text)
    }

    /// Every repository behind a link (a bundle's repositories, the repository file of a GitHub repository page),
    /// before adding them; a bundled repository that can't be read is a failure in its place.
    func previews(_ link: String) async throws -> [(link: String, result: Result<NuvioRepositoryPreview, any Error>)] {
        try await SkyStream.loadRepositories(link, fetch: manifestFetch).map { link, result in
            (link, result.map { NuvioRepositoryPreview(url: $0.url, manifest: $0.manifest, text: $0.text) })
        }
    }

    /// Repository files (manifests, `repo.json`, plugin lists), at most 1 MB each.
    private var manifestFetch: SkyStream.Fetch {
        let transport = transport
        return { url in try await Self.download(url, max: NuvioManifest.maxManifestBytes, transport: transport) }
    }

    /// Adds (or updates) the repository and downloads its providers.
    func add(url: String, manifest: NuvioManifest, text: String) async {
        let now = Date()
        let previous = repos.first { $0.url == url }
        var repo = NuvioRepoState(
            url: url,
            manifestJSON: text,
            addedAt: previous?.addedAt ?? now,
            updatedAt: now,
            providers: previous?.providers ?? []
        )
        repo.providers = await downloadScripts(repo, manifest: manifest)
        manifests[url] = manifest
        if let index = repos.firstIndex(where: { $0.url == url }) {
            repos[index] = repo
        } else {
            repos.append(repo)
        }
        cache = [:]
        save()
    }

    /// Fetches the manifest again (a SkyStream repository's `repo.json` and its lists) and re-downloads every
    /// provider; the user's switches are kept.
    func update(_ url: String) async throws {
        let data = try await download(url, max: NuvioManifest.maxManifestBytes)
        let repo = try await SkyStream.readRepository(url: url, body: data, fetch: manifestFetch)
        await add(url: url, manifest: repo.manifest, text: repo.text)
    }

    func remove(_ url: String) {
        guard let repo = repos.first(where: { $0.url == url }) else { return }
        for provider in repo.providers {
            try? FileManager.default.removeItem(at: scriptFile(Self.key(repoURL: url, id: provider.id)))
        }
        repos.removeAll { $0.url == url }
        manifests[url] = nil
        cache = [:]
        save()
    }

    func setEnabled(repoURL: String, id: String, _ on: Bool) {
        guard let r = repos.firstIndex(where: { $0.url == repoURL }) else { return }
        if let p = repos[r].providers.firstIndex(where: { $0.id == id }) {
            repos[r].providers[p].enabled = on
        } else {
            repos[r].providers.append(NuvioProviderState(id: id, enabled: on))
        }
        cache = [:]
        save()
    }

    /// Every provider's script, six at a time (a SkyStream provider's `.sky` file, opened to its `plugin.js`). A
    /// provider whose download fails keeps its previous script and records why; providers the manifest no longer
    /// lists are dropped.
    private func downloadScripts(_ repo: NuvioRepoState, manifest: NuvioManifest) async -> [NuvioProviderState] {
        let jobs = manifest.providers.map { entry in
            (entry, NuvioManifest.providerURL(manifestURL: repo.url, filename: entry.filename))
        }
        var fetched: [String: Result<Data, Error>] = [:]
        let transport = transport
        await withTaskGroup(of: (String, Result<Data, Error>).self) { group in
            var next = 0
            func add() {
                let (entry, url) = jobs[next]
                next += 1
                group.addTask {
                    guard let url else {
                        return (entry.id, .failure(NuvioDownloadError("\(entry.filename) is not a usable file name")))
                    }
                    do {
                        let data = try await Self.download(
                            url,
                            max: entry.isSkyStream ? SkyStream.maxSkyBytes : NuvioManifest.maxProviderBytes,
                            transport: transport
                        )
                        guard entry.isSkyStream else { return (entry.id, .success(data)) }
                        return try (entry.id, .success(Data(SkyStreamPlugin.pluginJS(data).utf8)))
                    } catch {
                        return (entry.id, .failure(error))
                    }
                }
            }
            while next < jobs.count, next < 6 {
                add()
            }
            while let (id, result) = await group.next() {
                fetched[id] = result
                if next < jobs.count {
                    add()
                }
            }
        }
        return manifest.providers.map { entry in
            let previous = state(repo, entry.id)
            var row = previous ?? NuvioProviderState(id: entry.id, enabled: Self.usable(entry))
            switch fetched[entry.id] {
            case let .success(data):
                do {
                    try data.write(to: scriptFile(Self.key(repoURL: repo.url, id: entry.id)), options: .atomic)
                    row.sha256 = Self.sha256(data)
                    row.version = entry.version
                    row.error = nil
                } catch {
                    row.error = "The script could not be saved"
                }
            case let .failure(error):
                row.error = error.localizedDescription
            case nil:
                row.error = "Not downloaded"
            }
            return row
        }
    }

    private func download(_ url: String, max: Int) async throws -> Data {
        try await Self.download(url, max: max, transport: transport)
    }

    private nonisolated static func download(
        _ url: String,
        max: Int,
        transport: any MediaHTTPTransport
    ) async throws -> Data {
        let request = MediaHTTPRequest(
            url: url,
            headers: ["Accept": "application/json, application/javascript, text/plain, */*"],
            timeoutMs: 20000
        )
        let exchange = try await transport.send(request)
        let host = URL(string: url)?.host() ?? url
        guard (200 ..< 300).contains(exchange.status) else {
            throw NuvioDownloadError("HTTP \(exchange.status) from \(host)")
        }
        guard exchange.body.count <= max else {
            throw NuvioDownloadError("\(host) sent more than \(max / 1024) KB")
        }
        return exchange.body
    }

    private func scriptFile(_ key: String) -> URL {
        scriptsDirectory.appendingPathComponent(Self.sha256(Data(key.utf8)) + ".js")
    }

    private nonisolated static func sha256(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    private func save() {
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            try JSONEncoder().encode(repos).write(to: stateFile, options: .atomic)
        } catch {
            Self.logger.error("plugins.json: \(error.localizedDescription, privacy: .public)")
        }
    }

    // MARK: Streams

    /// Every enabled plugin's streams for `request`: remembered answers first (10 min, errors 1 min), the rest run in
    /// parallel under the overall deadline. SkyStream plugins search for `title` (`YORIN_TITLE`); Nuvio ones don't
    /// get it.
    func answers(_ request: NuvioStreamRequest, title: SkyStreamTitle? = nil) async -> [NuvioAnswer] {
        let list = runnable(request.mediaType)
        guard !list.isEmpty else { return [] }
        let now = Date()
        cache = cache.filter { _, value in
            now.timeIntervalSince(value.0) < ((try? value.1.get()) != nil ? Self.resultTTL : Self.errorTTL)
        }
        let globals = NuvioRunGlobals(tmdbAPIKey: tmdbKey)
        var done: [String: Result<[NuvioStream], NuvioRunError>] = [:]
        var toRun: [(NuvioProvider, NuvioRunGlobals)] = []
        for (repo, entry) in list {
            let key = Self.key(repoURL: repo.url, id: entry.id)
            if let hit = cache[cacheKey(key, request)] {
                done[key] = hit.1
                continue
            }
            // The stored script must still be the one that was downloaded.
            guard let data = try? Data(contentsOf: scriptFile(key)),
                  Self.sha256(data) == state(repo, entry.id)?.sha256 else {
                done[key] = .failure(.load("the script changed since it was downloaded: update the repository"))
                continue
            }
            let provider = NuvioProvider(id: key, entry: entry, script: String(decoding: data, as: UTF8.self))
            var own = globals
            if entry.isSkyStream {
                own.title = title
            }
            toRun.append((provider, own))
        }
        if !toRun.isEmpty {
            let outcomes = await NuvioHost.runAll(toRun, request: request, transport: transport)
            for outcome in outcomes {
                cache[cacheKey(outcome.providerID, request)] = (Date(), outcome.result)
                done[outcome.providerID] = outcome.result
            }
        }
        return list.compactMap { repo, entry in
            let key = Self.key(repoURL: repo.url, id: entry.id)
            return done[key].map { NuvioAnswer(key: key, name: entry.name, result: $0) }
        }
    }

    /// The plugins that would run for `type`, in order: their keys and names (the live stream list's rows).
    func providers(_ type: NuvioMediaType) -> [(key: String, name: String)] {
        runnable(type).map { (Self.key(repoURL: $0.repo.url, id: $0.entry.id), $0.entry.name) }
    }

    /// One plugin's streams for `request`, as an add-on result grouped under its name; remembered like `answers`.
    /// Throws the plugin's error.
    func streams(key: String, request: NuvioStreamRequest, title: SkyStreamTitle? = nil) async throws
        -> StremioStreamResult {
        guard let (repo, entry) = runnable(request.mediaType)
            .first(where: { Self.key(repoURL: $0.repo.url, id: $0.entry.id) == key })
        else { return StremioStreamResult() }
        let result: Result<[NuvioStream], NuvioRunError>
        if let hit = cache[cacheKey(key, request)],
           Date().timeIntervalSince(hit.0) < ((try? hit.1.get()) != nil ? Self.resultTTL : Self.errorTTL) {
            result = hit.1
        } else if let data = try? Data(contentsOf: scriptFile(key)),
                  Self.sha256(data) == state(repo, entry.id)?.sha256 {
            var globals = NuvioRunGlobals(tmdbAPIKey: tmdbKey)
            if entry.isSkyStream {
                globals.title = title
            }
            let provider = NuvioProvider(id: key, entry: entry, script: String(decoding: data, as: UTF8.self))
            result = await NuvioHost.run(provider, request: request, globals: globals, transport: transport)
            if case .failure(.cancelled) = result {
                throw CancellationError()
            }
            cache[cacheKey(key, request)] = (Date(), result)
        } else {
            result = .failure(.load("the script changed since it was downloaded: update the repository"))
        }
        return try NuvioStreams.result(result.get(), providerName: entry.name)
    }

    private func cacheKey(_ key: String, _ request: NuvioStreamRequest) -> String {
        "\(key)|\(request.tmdbID)|\(request.mediaType.rawValue)|\(request.season ?? -1)|\(request.episode ?? -1)"
    }

    /// The plugins' streams for the stream picker, as add-on results (grouped under each provider's name, torrents
    /// kept apart like add-on torrents), with a line for each provider that failed.
    func streamResult(_ request: NuvioStreamRequest, title: SkyStreamTitle? = nil) async -> StremioStreamResult {
        var results: [StremioStreamResult] = []
        var problems: [String] = []
        for answer in await answers(request, title: title) {
            switch answer.result {
            case let .success(streams):
                results.append(NuvioStreams.result(streams, providerName: answer.name))
            case let .failure(error):
                problems.append("\(answer.name): \(error.localizedDescription)")
            }
        }
        var merged = StremioStreams.merge(results)
        merged.problems += problems
        return merged
    }

    // MARK: TMDB ids

    /// TMDB's id for an IMDb id: with the build's TMDB token when it has one, else the user's own key.
    func tmdbID(imdb: String, type: NuvioMediaType) async -> Result<String, NuvioDownloadError> {
        guard imdb.hasPrefix("tt"), imdb.dropFirst(2).allSatisfy(\.isNumber) else {
            return .failure(NuvioDownloadError("This title has no TMDB id"))
        }
        if TMDBClient.isAvailable, let id = await TMDBClient.find(imdbID: imdb, isTV: type == .tv) {
            return .success(String(id))
        }
        guard let key = tmdbKey else {
            return .failure(NuvioDownloadError(
                "This title has no TMDB id. Add your TMDB API key in Plugins so \(Brand.name) can look it up"
            ))
        }
        var components = URLComponents(string: "https://api.themoviedb.org/3/find/\(imdb)")
        components?.queryItems = [.init(name: "api_key", value: key), .init(name: "external_source", value: "imdb_id")]
        guard let url = components?.string else { return .failure(NuvioDownloadError("This title has no TMDB id")) }
        do {
            let exchange = try await transport.send(MediaHTTPRequest(url: url, timeoutMs: 8000))
            if exchange.status == 401 {
                return .failure(NuvioDownloadError("TMDB refused your API key"))
            }
            let root = try JSONSerialization.jsonObject(with: exchange.body) as? [String: Any]
            let list = root?[type == .tv ? "tv_results" : "movie_results"] as? [[String: Any]] ?? []
            guard let id = (list.first?["id"] as? NSNumber)?.intValue else {
                return .failure(NuvioDownloadError("TMDB doesn't know this title"))
            }
            return .success(String(id))
        } catch {
            return .failure(NuvioDownloadError("TMDB could not be reached to look up this title"))
        }
    }

    /// What to ask plugins for a Movies & TV title: its TMDB id (stored, Cinemeta's, else looked up from the IMDb id
    /// and stored), the type, and season/episode for TV. Nil without enabled plugins; a failure says why.
    func request(
        database: AppDatabase,
        mediaID: Int64?,
        cinemetaTMDB: Int?,
        ref: StremioRef,
        season: Int?,
        number: Double
    ) async -> Result<NuvioStreamRequest, NuvioDownloadError>? {
        let type: NuvioMediaType = ref.type == "movie" ? .movie : .tv
        guard anyEnabled(type) else { return nil }
        let parts = ref.id.split(separator: ":").map(String.init)
        var ids: [String: String] = [:]
        if let mediaID {
            ids = await (try? database.externalIDs(mediaID: mediaID)) ?? [:]
        }
        var tmdb = ids["tmdb"].flatMap { Int($0.trimmingCharacters(in: .whitespaces)) != nil ? $0 : nil }
            ?? cinemetaTMDB.map(String.init)
        if tmdb == nil {
            let imdb = ids["imdb"] ?? parts.first.flatMap { $0.hasPrefix("tt") ? $0 : nil }
            guard let imdb else { return .failure(NuvioDownloadError("This title has no TMDB or IMDb id")) }
            switch await tmdbID(imdb: imdb, type: type) {
            case let .success(id):
                tmdb = id
                if let mediaID {
                    try? await database.setExternalIDs(mediaID: mediaID, ["tmdb": id])
                }
            case let .failure(why):
                return .failure(why)
            }
        }
        guard let tmdb else { return nil }
        switch type {
        case .movie:
            return .success(.movie(tmdb))
        case .tv:
            let s = parts.count > 1 ? Int(parts[1]) : nil
            let e = parts.count > 2 ? Int(parts[2]) : nil
            return .success(.episode(tmdb, season: s ?? max(1, season ?? 1), episode: e ?? max(1, Int(number))))
        }
    }
}

struct NuvioDownloadError: Error, LocalizedError, Hashable {
    let message: String

    init(_ message: String) {
        self.message = message
    }

    var errorDescription: String? {
        message
    }
}
