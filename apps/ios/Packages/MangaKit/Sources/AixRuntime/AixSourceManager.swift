import Foundation
import MangaCore
import SourceRuntime

/// Installs, updates and removes Aidoku sources, and keeps the installed ones loaded. The Aidoku
/// counterpart of `ExtensionManager`.
///
/// Each source lives in `directory/<id>/`: the package as downloaded (`source.aix`), its icon
/// (`icon.png`), and `manifest.json` with the list entry it came from and what the module exports.
public actor AixSourceManager {
    /// An installed source.
    public struct Installed: Sendable, Identifiable {
        public let entry: AixSourceList.Entry
        /// The list it was installed from; nil when side-loaded.
        public let list: URL?
        public let source: AixSource

        public var id: String {
            entry.id
        }
    }

    /// A source that is installed but could not be loaded, so the user can see it and remove it.
    public struct Broken: Sendable, Identifiable {
        public let id: String
        public let reason: String
    }

    struct Manifest: Codable {
        let entry: AixSourceList.Entry
        let list: URL?
        let exports: [String]
        /// From `get_settings`, read once on install, since showing settings must not run the source.
        let dynamicSettingsJSON: Data?
    }

    private let directory: URL
    private let environment: SourceEnvironment
    private let session: URLSession
    private var installed: [String: Installed] = [:]
    private var broken: [String: Broken] = [:]
    private let log: @Sendable (String) -> Void

    public init(
        directory: URL,
        environment: SourceEnvironment = .live,
        session: URLSession = .shared,
        log: @escaping @Sendable (String) -> Void = { _ in }
    ) {
        self.directory = directory
        self.environment = environment
        self.session = session
        self.log = log
    }

    /// `Application Support/AidokuSources`.
    public static func defaultDirectory() throws -> URL {
        try FileManager.default
            .url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
            .appendingPathComponent("AidokuSources", isDirectory: true)
    }

    // MARK: Installed

    /// Loads every installed source from disk. Call once at launch. Modules are only parsed when a
    /// source is first used.
    public func loadInstalled() {
        installed = [:]
        broken = [:]
        let folders = (try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)) ??
            []
        for folder in folders where folder.hasDirectoryPath {
            let id = folder.lastPathComponent
            do {
                let manifest = try JSONDecoder().decode(
                    Manifest.self,
                    from: Data(contentsOf: folder.appendingPathComponent("manifest.json"))
                )
                let package = try AixPackage(data: Data(contentsOf: folder.appendingPathComponent("source.aix")))
                installed[id] = try load(package, manifest: manifest, folder: folder)
            } catch {
                broken[id] = Broken(id: id, reason: error.localizedDescription)
            }
        }
    }

    public func installedSources() -> [Installed] {
        installed.values.sorted { $0.entry.name.localizedCaseInsensitiveCompare($1.entry.name) == .orderedAscending }
    }

    public func brokenSources() -> [Broken] {
        broken.values.sorted { $0.id < $1.id }
    }

    public func sources() -> [AixSource] {
        installedSources().map(\.source)
    }

    public func source(id: Int64) -> AixSource? {
        installed.values.first { $0.source.id == id }?.source
    }

    // MARK: Lists

    /// The sources a list offers.
    ///
    /// - Parameter reload: skips the HTTP cache, for an explicit "check for updates".
    public func fetchList(_ url: URL, reload: Bool = false) async throws -> AixSourceList {
        var request = URLRequest(url: url)
        if reload {
            request.cachePolicy = .reloadIgnoringLocalCacheData
        }
        let (data, response) = try await session.data(for: request)
        if let http = response as? HTTPURLResponse, !(200 ..< 300).contains(http.statusCode) {
            throw HTTPError.status(http.statusCode, url: url)
        }
        return try AixSourceList(data: data, url: url)
    }

    /// Entries of `list` newer than what is installed.
    public func updates(in entries: [AixSourceList.Entry]) -> [AixSourceList.Entry] {
        entries.filter { entry in installed[entry.id].map { entry.version > $0.entry.version } ?? false }
    }

    // MARK: Install

    /// Downloads and installs a source, replacing any installed version.
    ///
    /// - Parameter progress: the download's progress, from 0 to 1.
    @discardableResult
    public func install(
        _ entry: AixSourceList.Entry,
        from list: URL,
        progress: (@Sendable (Double) -> Void)? = nil
    ) async throws -> Installed {
        guard let url = entry.packageURL(in: list) else { throw SourceError.invalidURL(entry.downloadURL) }
        let data = try await download(url, progress: progress)
        return try await install(package: data, entry: entry, list: list)
    }

    private func download(_ url: URL, progress: (@Sendable (Double) -> Void)?) async throws -> Data {
        let (bytes, response) = try await session.bytes(from: url)
        if let http = response as? HTTPURLResponse, !(200 ..< 300).contains(http.statusCode) {
            throw HTTPError.status(http.statusCode, url: url)
        }
        let expected = response.expectedContentLength
        var data = Data()
        if expected > 0 {
            data.reserveCapacity(Int(expected))
        }
        var lastReported = 0.0
        for try await byte in bytes {
            data.append(byte)
            if expected > 0, data.count % 16384 == 0 {
                let fraction = min(Double(data.count) / Double(expected), 1)
                if fraction - lastReported >= 0.02 {
                    lastReported = fraction
                    progress?(fraction)
                }
            }
        }
        progress?(1)
        return data
    }

    /// Installs a package already downloaded. Exposed for tests and side-loading.
    ///
    /// Nothing is written unless the package parses, its module loads, and its ID matches.
    @discardableResult
    public func install(package data: Data, entry: AixSourceList.Entry? = nil, list: URL? = nil) async throws
        -> Installed {
        let package = try AixPackage(data: data)
        if let entry, entry.id != package.info.id {
            throw AixPackage.Failure.invalid("source.json", reason: "ID \(package.info.id) does not match \(entry.id)")
        }
        let entry = entry ?? AixSourceList.Entry(
            id: package.info.id,
            name: package.info.name,
            version: package.info.version,
            downloadURL: "",
            languages: package.info.languages,
            contentRating: package.info.contentRating,
            baseURL: package.info.baseURL
        )
        let exports = try AixRuntime.exports(of: package.wasm)
        var manifest = Manifest(entry: entry, list: list, exports: exports.sorted(), dynamicSettingsJSON: nil)
        let folder = directory.appendingPathComponent(package.info.id, isDirectory: true)
        // Load the module once now (running its `start`), so a package this host cannot run is
        // refused instead of installed, and read its dynamic settings.
        let probe = try load(package, manifest: manifest, folder: folder)
        try await probe.source.runtime.run { _ in () }
        if exports.contains("get_settings"),
           let settings = try? await probe.source.runtime.run({ try $0.dynamicSettings() }) {
            manifest = Manifest(
                entry: entry,
                list: list,
                exports: manifest.exports,
                dynamicSettingsJSON: try? JSONEncoder().encode(settings)
            )
        }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try data.write(to: folder.appendingPathComponent("source.aix"), options: .atomic)
        try JSONEncoder().encode(manifest).write(to: folder.appendingPathComponent("manifest.json"), options: .atomic)
        let iconFile = folder.appendingPathComponent("icon.png")
        if let icon = package.icon {
            try icon.write(to: iconFile, options: .atomic)
        } else {
            try? FileManager.default.removeItem(at: iconFile)
        }
        let loaded = try load(package, manifest: manifest, folder: folder)
        installed[entry.id] = loaded
        broken[entry.id] = nil
        return loaded
    }

    public func uninstall(id: String) throws {
        let folder = directory.appendingPathComponent(id, isDirectory: true)
        if FileManager.default.fileExists(atPath: folder.path) {
            try FileManager.default.removeItem(at: folder)
        }
        installed[id] = nil
        broken[id] = nil
    }

    // MARK: Loading

    private func load(_ package: AixPackage, manifest: Manifest, folder: URL) throws -> Installed {
        let dynamic = manifest.dynamicSettingsJSON
            .flatMap { try? JSONDecoder().decode([AixSetting].self, from: $0) } ?? []
        let icon = folder.appendingPathComponent("icon.png")
        let source = AixSource(
            package: package,
            exports: Set(manifest.exports),
            extraSettings: dynamic,
            iconURL: FileManager.default.fileExists(atPath: icon.path) ? icon : manifest.list
                .flatMap { manifest.entry.iconURL(in: $0) },
            environment: environment,
            log: log
        )
        return Installed(entry: manifest.entry, list: manifest.list, source: source)
    }
}
