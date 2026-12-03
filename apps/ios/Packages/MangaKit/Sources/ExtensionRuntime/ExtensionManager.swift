import CryptoKit
import Foundation
import MangaCore
import SourceRuntime

/// Installs, updates and removes extensions, and keeps the installed ones loaded. Mirrors
/// Tachiyomi's `ExtensionManager`, with repositories serving an `index.json` instead of APKs.
///
/// Installed extensions live in `directory/<pkg>/` as `extension.js` plus `extension.json`
/// (the index entry it was installed from, and the repository it came from), and `icon.png`
/// when the repository publishes one.
public actor ExtensionManager {
    /// An installed extension and the sources it provides.
    public struct Installed: Sendable, Identifiable {
        public let info: ExtensionInfo
        public let repository: URL
        public let sources: [JSSource]
        /// The icon saved on install, else the repository's copy; nil when there is none.
        public let iconURL: URL?

        public var id: String {
            info.pkg
        }
    }

    /// An extension that is installed but could not be loaded (for example after an app
    /// downgrade), so the user can see it and remove it.
    public struct Broken: Sendable, Identifiable {
        public let pkg: String
        public let reason: String

        public var id: String {
            pkg
        }
    }

    private struct Manifest: Codable {
        let info: ExtensionInfo
        let repository: URL
    }

    private let directory: URL
    private let environment: SourceEnvironment
    private let session: URLSession
    private(set) var installed: [String: Installed] = [:]
    private(set) var broken: [String: Broken] = [:]

    public init(
        directory: URL,
        environment: SourceEnvironment = .live,
        session: URLSession = .shared
    ) {
        self.directory = directory
        self.environment = environment
        self.session = session
    }

    /// `Application Support/Extensions`.
    public static func defaultDirectory() throws -> URL {
        try FileManager.default
            .url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
            .appendingPathComponent("Extensions", isDirectory: true)
    }

    // MARK: Installed

    /// Loads every installed extension from disk. Call once at launch.
    public func loadInstalled() {
        installed = [:]
        broken = [:]
        let packages = (try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)) ??
            []
        for folder in packages where folder.hasDirectoryPath {
            let pkg = folder.lastPathComponent
            do {
                let manifest = try JSONDecoder().decode(
                    Manifest.self,
                    from: Data(contentsOf: folder.appendingPathComponent("extension.json"))
                )
                let script = try String(contentsOf: folder.appendingPathComponent("extension.js"), encoding: .utf8)
                let saved = directory.appendingPathComponent(pkg, isDirectory: true)
                    .appendingPathComponent(Self.iconFileName)
                installed[pkg] = try load(
                    script: script,
                    info: manifest.info,
                    repository: manifest.repository,
                    iconURL: FileManager.default.fileExists(atPath: saved.path)
                        ? saved
                        // Installed before indexes listed icons: the repository's usual place,
                        // until `refreshIcons` saves a copy.
                        : manifest.info.iconURL(in: manifest.repository)
                        ?? Self.conventionalIconURL(pkg: pkg, repository: manifest.repository)
                )
            } catch {
                broken[pkg] = Broken(pkg: pkg, reason: error.localizedDescription)
            }
        }
    }

    public func installedExtensions() -> [Installed] {
        installed.values.sorted { $0.info.name.localizedCaseInsensitiveCompare($1.info.name) == .orderedAscending }
    }

    public func brokenExtensions() -> [Broken] {
        broken.values.sorted { $0.pkg < $1.pkg }
    }

    /// Every source of every installed extension.
    public func sources() -> [JSSource] {
        installedExtensions().flatMap(\.sources)
    }

    public func source(id: Int64) -> JSSource? {
        installed.values.lazy.flatMap(\.sources).first { $0.id == id }
    }

    // MARK: Repository

    /// `url` with `v=<token>` added, so caches treat it as a new file.
    public static func cacheBusting(_ url: URL, token: String) -> URL {
        guard var components = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return url }
        components.queryItems = (components.queryItems ?? []) + [URLQueryItem(name: "v", value: token)]
        return components.url ?? url
    }

    /// The extensions a repository offers.
    ///
    /// - Parameter reload: skips the HTTP cache, for an explicit "check for updates".
    public func fetchIndex(
        from repository: URL,
        reload: Bool = false
    ) async throws -> [ExtensionInfo] {
        var request = URLRequest(url: repository)
        if reload {
            // GitHub's CDN keeps raw files for 5 minutes; a new query string is a new cache key.
            request = URLRequest(
                url: Self.cacheBusting(repository, token: String(Int(Date().timeIntervalSince1970))),
                cachePolicy: .reloadIgnoringLocalCacheData
            )
        }
        let (data, response) = try await session.data(for: request)
        if let http = response as? HTTPURLResponse, !(200 ..< 300).contains(http.statusCode) {
            throw HTTPError.status(http.statusCode, url: repository)
        }
        return try JSONDecoder().decode([ExtensionInfo].self, from: data)
    }

    /// Entries of `available` that are newer than what is installed.
    public func updates(in available: [ExtensionInfo]) -> [ExtensionInfo] {
        available.filter { entry in
            installed[entry.pkg].map { entry.versionCode > $0.info.versionCode } ?? false
        }
    }

    /// Downloads, verifies and loads an extension, replacing any installed version.
    ///
    /// Nothing is written unless the script matches the index's SHA-256, needs a host API this
    /// app has, and loads without error.
    @discardableResult
    public func install(_ info: ExtensionInfo, from repository: URL) async throws -> Installed {
        guard info.api <= extensionHostAPILevel else {
            throw ExtensionError.unsupportedAPI(required: info.api, available: extensionHostAPILevel)
        }
        let scriptURL = repository.deletingLastPathComponent().appendingPathComponent(info.file)
        // Keyed by the expected hash, so a CDN or local cache can't hand back the previous version.
        let (data, response) = try await session.data(from: Self.cacheBusting(
            scriptURL,
            token: String(info.sha256.prefix(16))
        ))
        if let http = response as? HTTPURLResponse, !(200 ..< 300).contains(http.statusCode) {
            throw HTTPError.status(http.statusCode, url: scriptURL)
        }
        return try await install(script: data, info: info, repository: repository, icon: downloadIcon(info, repository))
    }

    /// Downloads and saves the icon of every installed extension from `repository` that has no
    /// saved icon yet, such as one installed before the repository published icons. Icons are
    /// not part of an extension's version, so this runs on every index refresh instead of
    /// waiting for an update. Returns whether any icon was added.
    @discardableResult
    public func refreshIcons(index: [ExtensionInfo], repository: URL) async -> Bool {
        var changed = false
        for entry in index {
            guard let current = installed[entry.pkg], current.repository == repository else { continue }
            let folder = directory.appendingPathComponent(entry.pkg, isDirectory: true)
            let file = folder.appendingPathComponent(Self.iconFileName)
            guard !FileManager.default.fileExists(atPath: file.path) else { continue }
            var data = await downloadIcon(entry, repository)
            if data == nil {
                data = await downloadIcon(at: Self.conventionalIconURL(pkg: entry.pkg, repository: repository))
            }
            guard let data, (try? data.write(to: file, options: .atomic)) != nil else { continue }
            installed[entry.pkg] = Installed(
                info: current.info,
                repository: current.repository,
                sources: current.sources.map { $0.withIcon(file) },
                iconURL: file
            )
            changed = true
        }
        return changed
    }

    /// Where repositories built by the extension repo's pipeline put an extension's icon.
    static func conventionalIconURL(pkg: String, repository: URL) -> URL? {
        URL(string: "icon/\(pkg).png", relativeTo: repository)?.absoluteURL
    }

    /// The extension's icon, or nil when the index has none or it cannot be fetched: an icon is
    /// never a reason to fail an install.
    private func downloadIcon(_ info: ExtensionInfo, _ repository: URL) async -> Data? {
        await downloadIcon(at: info.iconURL(in: repository))
    }

    private func downloadIcon(at url: URL?) async -> Data? {
        guard let url else { return nil }
        // Never a cached answer: an icon that was missing once must not stay missing.
        let request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData)
        guard let result = try? await session.data(for: request) else { return nil }
        if let http = result.1 as? HTTPURLResponse, !(200 ..< 300).contains(http.statusCode) {
            return nil
        }
        return result.0.isEmpty ? nil : result.0
    }

    /// Installs a script already downloaded. Exposed for tests and for side-loading a local build.
    @discardableResult
    public func install(
        script data: Data,
        info: ExtensionInfo,
        repository: URL,
        icon: Data? = nil
    ) throws -> Installed {
        let digest = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
        guard digest == info.sha256.lowercased() else {
            throw ExtensionError.integrity(expected: info.sha256, actual: digest)
        }
        guard let script = String(data: data, encoding: .utf8) else {
            throw ExtensionError.load("The script is not UTF-8")
        }
        let folder = directory.appendingPathComponent(info.pkg, isDirectory: true)
        let iconFile = folder.appendingPathComponent(Self.iconFileName)
        let loaded = try load(
            script: script,
            info: info,
            repository: repository,
            iconURL: icon == nil ? info.iconURL(in: repository) : iconFile
        )

        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try data.write(to: folder.appendingPathComponent("extension.js"), options: .atomic)
        try JSONEncoder().encode(Manifest(info: info, repository: repository))
            .write(to: folder.appendingPathComponent("extension.json"), options: .atomic)
        if let icon {
            try icon.write(to: iconFile, options: .atomic)
        } else {
            try? FileManager.default.removeItem(at: iconFile)
        }

        installed[info.pkg] = loaded
        broken[info.pkg] = nil
        return loaded
    }

    public func uninstall(pkg: String) throws {
        let folder = directory.appendingPathComponent(pkg, isDirectory: true)
        if FileManager.default.fileExists(atPath: folder.path) {
            try FileManager.default.removeItem(at: folder)
        }
        installed[pkg] = nil
        broken[pkg] = nil
    }

    private static let iconFileName = "icon.png"

    private func load(script: String, info: ExtensionInfo, repository: URL, iconURL: URL?) throws -> Installed {
        let context = try ExtensionContext(script: script, name: info.pkg, environment: environment)
        return Installed(
            info: info,
            repository: repository,
            sources: JSSource.sources(in: context, pkg: info.pkg, iconURL: iconURL),
            iconURL: iconURL
        )
    }
}
