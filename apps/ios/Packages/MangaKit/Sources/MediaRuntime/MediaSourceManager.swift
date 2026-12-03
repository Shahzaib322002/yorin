import Foundation
import MangaData

/// Where media repositories are remembered: the `media_source_repo` table.
public protocol MediaRepoStore: Sendable {
    func mediaSourceRepos() async throws -> [MediaSourceRepoRecord]
    func saveMediaSourceRepo(_ repo: MediaSourceRepoRecord) async throws
    func removeMediaSourceRepo(url: String) async throws
}

extension AppDatabase: MediaRepoStore {}

/// Media repositories and installed media sources: add/remove repositories, list what they offer,
/// install, update and remove sources, keep installed ones loaded, and their settings. The media
/// counterpart of the manga `ExtensionManager`.
///
/// Installed sources live in `directory/<source id>/` as `source.js` plus `source.json` (the
/// repository entry it was installed from and the script's SHA-256).
public actor MediaSourceManager {
    /// An installed, loaded source.
    public struct Installed: Sendable, Identifiable {
        public let entry: MediaRepoEntry
        /// SHA-256 of the installed script: the repository's (ours) or the one trusted on first
        /// use (Zangetsu).
        public let sha256: String
        public let host: MediaSourceHost

        public var id: Int64 {
            entry.id
        }

        /// False for Zangetsu-format sources: show an "unverified" badge.
        public var isVerified: Bool {
            entry.isVerified
        }

        public var description: MediaSourceDescription {
            host.description
        }
    }

    /// Installed but not loadable (a changed file, an app downgrade), so the user can remove it.
    public struct Broken: Sendable, Identifiable {
        public let id: Int64
        public let name: String
        public let reason: String
    }

    /// A source a repository offers, with what is installed of it.
    public struct Available: Sendable, Identifiable {
        public let entry: MediaRepoEntry
        public let installed: MediaRepoEntry?

        public var id: Int64 {
            entry.id
        }

        public var hasUpdate: Bool {
            installed.map { entry.isNewer(than: $0) } ?? false
        }
    }

    /// Everything the repositories offer, and the repositories that could not be read.
    public struct Catalog: Sendable {
        public var available: [Available]
        public var failures: [(repository: URL, message: String)]

        public var updates: [Available] {
            available.filter(\.hasUpdate)
        }
    }

    private struct Manifest: Codable {
        let entry: MediaRepoEntry
        let sha256: String
    }

    private static let scriptFile = "source.js"
    private static let manifestFile = "source.json"

    private let directory: URL
    private let store: any MediaRepoStore
    private let settings: MediaSettingsStore
    private let session: URLSession
    private let transport: any MediaHTTPTransport
    private let hostConfiguration: MediaSourceHost.Configuration
    private var installed: [Int64: Installed] = [:]
    private var broken: [Int64: Broken] = [:]

    public init(
        directory: URL,
        store: any MediaRepoStore,
        settings: MediaSettingsStore = MediaSettingsStore(),
        session: URLSession = .shared,
        transport: any MediaHTTPTransport = URLSessionMediaTransport(),
        hostConfiguration: MediaSourceHost.Configuration = MediaSourceHost.Configuration()
    ) {
        self.directory = directory
        self.store = store
        self.settings = settings
        self.session = session
        self.transport = transport
        self.hostConfiguration = hostConfiguration
    }

    /// `Application Support/MediaSources`.
    public static func defaultDirectory() throws -> URL {
        try FileManager.default
            .url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
            .appendingPathComponent("MediaSources", isDirectory: true)
    }

    /// `url` with `v=<token>` added, so caches treat it as a new file (GitHub's CDN keeps raw
    /// files for 5 minutes). Same rule as the manga `ExtensionManager.cacheBusting`.
    public static func cacheBusting(_ url: URL, token: String) -> URL {
        guard var components = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return url }
        components.queryItems = (components.queryItems ?? []) + [URLQueryItem(name: "v", value: token)]
        return components.url ?? url
    }

    // MARK: Repositories

    public func repositories() async throws -> [MediaSourceRepoRecord] {
        try await store.mediaSourceRepos()
    }

    /// Fetches `url`, detects its format and remembers it. Throws when it is neither format.
    @discardableResult
    public func addRepository(_ url: URL) async throws -> MediaRepoIndex {
        let index = try await fetchIndex(url, reload: true)
        try await store.saveMediaSourceRepo(MediaSourceRepoRecord(
            url: url.absoluteString,
            name: index.name,
            kind: index.format.rawValue
        ))
        return index
    }

    /// Forgets a repository. Its installed sources stay installed (and keep their ids).
    public func removeRepository(_ url: URL) async throws {
        try await store.removeMediaSourceRepo(url: url.absoluteString)
    }

    /// The sources a repository offers.
    ///
    /// - Parameter reload: skips every cache, for an explicit "check for updates".
    public func fetchIndex(_ repository: URL, reload: Bool = false) async throws -> MediaRepoIndex {
        var request = URLRequest(url: repository)
        if reload {
            request = URLRequest(
                url: Self.cacheBusting(repository, token: String(Int(Date().timeIntervalSince1970))),
                cachePolicy: .reloadIgnoringLocalCacheData
            )
        }
        let data = try await download(request, url: repository)
        return try MediaRepoParser.parse(data, repository: repository)
    }

    /// What every remembered repository offers. A repository that fails is reported in
    /// `failures` and does not hide the others.
    public func catalog(reload: Bool = false) async throws -> Catalog {
        var catalog = Catalog(available: [], failures: [])
        for record in try await store.mediaSourceRepos() {
            guard let url = URL(string: record.url) else { continue }
            do {
                let index = try await fetchIndex(url, reload: reload)
                catalog.available += index.entries.map { Available(entry: $0, installed: installed[$0.id]?.entry) }
            } catch {
                catalog.failures.append((url, error.localizedDescription))
            }
        }
        return catalog
    }

    private func download(_ request: URLRequest, url: URL) async throws -> Data {
        let (data, response) = try await session.data(for: request)
        if let http = response as? HTTPURLResponse, !(200 ..< 300).contains(http.statusCode) {
            throw MediaRuntimeError.repository("\(url.absoluteString) answered HTTP \(http.statusCode).")
        }
        return data
    }

    // MARK: Installed

    /// Loads every installed source from disk. Call once at launch.
    public func loadInstalled() async {
        installed = [:]
        broken = [:]
        let folders = (try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)) ??
            []
        for folder in folders where folder.hasDirectoryPath {
            guard let id = Int64(folder.lastPathComponent) else { continue }
            var name = folder.lastPathComponent
            do {
                let manifest = try JSONDecoder().decode(
                    Manifest.self,
                    from: Data(contentsOf: folder.appendingPathComponent(Self.manifestFile))
                )
                name = manifest.entry.name
                let data = try Data(contentsOf: folder.appendingPathComponent(Self.scriptFile))
                let digest = MediaPrelude.sha256Hex(data)
                guard digest == manifest.sha256 else {
                    throw MediaRuntimeError.integrity(expected: manifest.sha256, actual: digest)
                }
                installed[id] = try await load(data, entry: manifest.entry, sha256: digest)
            } catch {
                broken[id] = Broken(id: id, name: name, reason: error.localizedDescription)
            }
        }
    }

    public func installedSources() -> [Installed] {
        installed.values.sorted { $0.entry.name.localizedCaseInsensitiveCompare($1.entry.name) == .orderedAscending }
    }

    public func brokenSources() -> [Broken] {
        broken.values.sorted { $0.name < $1.name }
    }

    public func host(for id: Int64) -> MediaSourceHost? {
        installed[id]?.host
    }

    public func installedSource(_ id: Int64) -> Installed? {
        installed[id]
    }

    /// Downloads, verifies and loads `entry`, replacing an installed version.
    @discardableResult
    public func install(_ entry: MediaRepoEntry) async throws -> Installed {
        guard entry.isSupported else {
            throw MediaRuntimeError.unsupportedAPI(required: entry.mediaApi, available: MediaPrelude.mediaApi)
        }
        // Keyed by the expected hash (or version), so a CDN can't hand back the previous file.
        let token = entry.sha256.map { String(
            $0.prefix(16)
        ) } ?? "\(entry.version)-\(Int(Date().timeIntervalSince1970))"
        let request = URLRequest(
            url: Self.cacheBusting(entry.scriptURL, token: token),
            cachePolicy: .reloadIgnoringLocalCacheData
        )
        return try await install(script: download(request, url: entry.scriptURL), entry: entry)
    }

    /// Installs a script already downloaded. Nothing is written unless the script passes the
    /// integrity rule and loads.
    ///
    /// - Ours: the SHA-256 must equal the entry's.
    /// - Zangetsu: a listed `sha256` must match too; otherwise the first script seen for a version
    ///   is trusted, and a different script under the same version is refused.
    @discardableResult
    public func install(script data: Data, entry: MediaRepoEntry) async throws -> Installed {
        guard entry.isSupported else {
            throw MediaRuntimeError.unsupportedAPI(required: entry.mediaApi, available: MediaPrelude.mediaApi)
        }
        let digest = MediaPrelude.sha256Hex(data)
        if let expected = entry.sha256 {
            guard digest == expected else { throw MediaRuntimeError.integrity(expected: expected, actual: digest) }
        } else if entry.format == .shiori {
            throw MediaRuntimeError.integrity(expected: "", actual: digest)
        } else if let current = installed[entry.id],
                  SemanticVersion(current.entry.version) == SemanticVersion(entry.version),
                  current.sha256 != digest {
            throw MediaRuntimeError.integrity(expected: current.sha256, actual: digest)
        }
        let loaded = try await load(data, entry: entry, sha256: digest)
        let folder = directory.appendingPathComponent(String(entry.id), isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try data.write(to: folder.appendingPathComponent(Self.scriptFile), options: .atomic)
        try JSONEncoder().encode(Manifest(entry: entry, sha256: digest))
            .write(to: folder.appendingPathComponent(Self.manifestFile), options: .atomic)
        installed[entry.id] = loaded
        broken[entry.id] = nil
        return loaded
    }

    /// Removes a source, its files and its settings (secrets included).
    public func uninstall(_ id: Int64) throws {
        let definitions = installed[id]?.description.settings ?? []
        let folder = directory.appendingPathComponent(String(id), isDirectory: true)
        if FileManager.default.fileExists(atPath: folder.path) {
            try FileManager.default.removeItem(at: folder)
        }
        settings.removeAll(for: id, definitions: definitions)
        installed[id] = nil
        broken[id] = nil
    }

    private func load(_ data: Data, entry: MediaRepoEntry, sha256: String) async throws -> Installed {
        guard let script = String(data: data, encoding: .utf8)
        else { throw MediaRuntimeError.load("The script is not UTF-8") }
        // Secrets need the declared settings, known only once the script ran: load with the plain
        // values, then inject the full set.
        let previous = installed[entry.id]?.description.settings ?? []
        let host = try MediaSourceHost(
            script: script,
            scriptID: entry.scriptID,
            name: entry.pkg ?? entry.scriptID,
            settings: settings.values(for: entry.id, definitions: previous),
            transport: transport,
            configuration: hostConfiguration
        )
        let values = settings.values(for: entry.id, definitions: host.description.settings)
        if await values != host.currentSettings {
            await host.updateSettings(values)
        }
        return Installed(entry: entry, sha256: sha256, host: host)
    }

    // MARK: Settings

    /// The settings a source declares (from `describe()` at load).
    public func settingDefinitions(for id: Int64) -> [MediaSettingDef] {
        installed[id]?.description.settings ?? []
    }

    /// The stored values, secrets included.
    public func settingValues(for id: Int64) -> [String: JSONValue] {
        settings.values(for: id, definitions: settingDefinitions(for: id))
    }

    /// Stores one value (secrets in the Keychain) and hands the new `__settings` to the script.
    public func setSetting(_ value: JSONValue?, key: String, for id: Int64) async throws {
        guard let source = installed[id] else { throw MediaRuntimeError.notInstalled(id) }
        let definition = source.description.settings.first { $0.key == key }
        settings.set(value, key: key, secret: definition?.isSecret ?? false, for: id)
        await source.host.updateSettings(settingValues(for: id))
    }
}
