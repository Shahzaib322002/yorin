import Foundation
import MangaCore
import MediaCore
import MediaRuntime
import Observation
import os
import SourceRuntime

/// A Mihon repository added for extensions on this iPhone, remembered with its last listing.
struct LocalRepositoryRecord: Codable, Hashable, Identifiable, Sendable {
    /// The link the person added.
    var url: String
    var name: String
    var signingKey: String?
    var extensions: [LocalAvailableExtension]

    var id: String {
        url
    }

    /// Host and path, without the scheme.
    var location: String {
        url.range(of: "://").map { String(url[$0.upperBound...]) } ?? url
    }
}

/// An installed extension and the repository it came from.
struct LocalInstalledRecord: Codable, Hashable, Identifiable, Sendable {
    var info: LocalInstalledExtension
    var repository: String

    var id: String {
        info.pkgName
    }
}

/// Extensions on this iPhone (beta, docs/ios-on-device-extensions.md): Mihon extensions run in the app's own Java
/// VM (`LocalExtensionJVM`), and each installed source joins `AppModel.sources` as a `LocalExtensionSource`. Off by
/// default; the runtime starts on first use, not at launch. The app ships no repositories: people add their own.
@MainActor
@Observable
final class LocalExtensionsHub {
    enum RuntimeState: Equatable {
        /// This build has no VM (every build but Yorin Dev so far).
        case notInBuild
        case off
        /// On, but the runtime's files aren't here: they're downloading (`download.state`), or the download failed.
        case needsRuntime
        /// On, not started yet: it starts when a source is opened.
        case ready
        case starting
        case running(LocalExtensionJVM.StartTimes?)
        case failed(String)
    }

    private enum Keys {
        static let enabled = "manga.localExtensions.enabled"
        static let repositories = "manga.localExtensions.repositories"
        static let installed = "manga.localExtensions.installed"
        static let unsupported = "manga.localExtensions.unsupported"
    }

    private(set) var enabled: Bool
    private(set) var runtime: RuntimeState = .off
    private(set) var repositories: [LocalRepositoryRecord] = []
    private(set) var installed: [LocalInstalledRecord] = []
    /// Package → why it can't run here (an install the host refused as not supported), shown as a badge.
    private(set) var unsupported: [String: String] = [:]
    /// Packages being downloaded and converted.
    private(set) var installing: Set<String> = []
    /// The last Measure run (LocalExtensionsCheck.swift).
    var lastCheck: CheckReport?
    /// Called after the installed sources change (the app re-reads its sources).
    @ObservationIgnored var onChange: (@MainActor () async -> Void)?
    #if DEBUG
        /// Simulator reviews (`-local-extensions-demo <link> manga|search|global|detail|reader`), set by the app.
        @ObservationIgnored var onDemo: (@MainActor ([String]) async -> Void)?
    #endif

    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored let jvm = LocalExtensionJVM.shared
    /// The signed runtime download (LocalRuntimeDownload.swift).
    let download = LocalRuntimeDownload()
    private static let logger = Logger(subsystem: "Tachiyomi", category: "local-extensions")

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        enabled = defaults.bool(forKey: Keys.enabled)
        repositories = Self.decode([LocalRepositoryRecord].self, defaults.data(forKey: Keys.repositories)) ?? []
        installed = Self.decode([LocalInstalledRecord].self, defaults.data(forKey: Keys.installed)) ?? []
        unsupported = Self.decode([String: String].self, defaults.data(forKey: Keys.unsupported)) ?? [:]
        // Extensions the JVM verifier rejected load now (YorinJVM.m skips it for app classes): offer them again.
        let verified = unsupported.filter { !$0.value.contains("VerifyError") }
        if verified.count != unsupported.count {
            unsupported = verified
            defaults.set(try? JSONEncoder().encode(verified), forKey: Keys.unsupported)
        }
        jvm.use(runtimeFiles)
        LocalAniyomiBridge.shared.configure(host: TrackedHost(hub: self, jvm: jvm))
        publishAnime()
        runtime = !jvm.hasVM ? .notInBuild : !enabled ? .off : runtimeFiles == nil ? .needsRuntime : .ready
        let arguments = ProcessInfo.processInfo.arguments
        if let index = arguments.firstIndex(of: "-local-extensions-demo"), index + 1 < arguments.count, jvm.hasVM {
            let link = arguments[index + 1]
            Task { @MainActor in
                try? await Task.sleep(for: .seconds(3))
                await self.setEnabled(true)
                while self.download.isBusy {
                    try? await Task.sleep(for: .milliseconds(250))
                }
                self.lastCheck = await self.runCheck(repositoryLink: link)
                #if DEBUG
                    // `-local-extensions-demo <link> source-settings`: then the first source's settings (Simulator
                    // reviews).
                    if arguments.contains("source-settings"), let id = self.sourceIDs.sorted().first {
                        MediaTabSwitch.request(.settings)
                        try? await Task.sleep(for: .milliseconds(600))
                        MediaTabSwitch.shared.requestedRoute = .sourceSettings(id: id)
                    }
                    // `anime`: then the first anime extension's first catalog in Anime; `anime-detail` its first title
                    // (with `-uitest-media-play`, which then plays).
                    await self.onDemo?(arguments)
                    if arguments.contains("anime") || arguments.contains("anime-detail") || arguments
                        .contains("anime-list") {
                        await self.openAnimeDemo(detail: arguments.contains("anime-detail"))
                    }
                #endif
            }
        }
    }

    #if DEBUG
        private func openAnimeDemo(detail: Bool) async {
            // Straight to the screen under review: no first-run intro or coach mark over it.
            DiscoverPreferences.shared.onboarded = true
            DiscoverPreferences.shared.chipCoachShown = true
            MediaModeStore.shared.featureEnabled = true
            MediaModeStore.shared.select(.anime)
            MediaTabSwitch.request(.browse)
            // `anime-list`: stay on Browse › Anime's source list.
            if ProcessInfo.processInfo.arguments.contains("anime-list") {
                return
            }
            guard let ref = LocalAniyomiBridge.shared.addonRefs(after: 0).first,
                  let catalog = ref.manifest.catalogs.first else { return }
            try? await Task.sleep(for: .milliseconds(800))
            guard detail else {
                MediaTabSwitch.shared.requestedRoute = .tvCatalog(TVCatalogQuery(
                    title: catalog.name, addonKey: ref.manifestURL, type: catalog.type, catalogID: catalog.id
                ))
                return
            }
            let client = StremioClient(
                http: LocalAniyomiHTTP(inner: URLSessionMediaHTTP(session: .shared)), cacheDirectory: nil
            )
            guard let first = try? await client.catalog(manifestURL: ref.manifestURL, catalog: catalog).first else {
                return
            }
            MediaTabSwitch.shared.requestedRoute = .mediaDetail(TVDiscoverModel.target(first))
        }
    #endif

    var isInBuild: Bool {
        jvm.hasVM
    }

    /// The runtime's files: the downloaded ones, else (Yorin Dev) the bundled ones.
    var runtimeFiles: LocalExtensionJVM.Files? {
        if let installed = download.installed {
            return LocalExtensionJVM.Files(
                home: installed.directory.appendingPathComponent("home"),
                jars: installed.directory.appendingPathComponent("jars"),
                wasm: installed.directory.appendingPathComponent("wasm"),
                bundled: false
            )
        }
        return LocalExtensionJVM.bundledFiles
    }

    /// The runtime's size on this iPhone, or the download's when it isn't here yet.
    var runtimeBytes: Int64? {
        if let installed = download.installed {
            return installed.bytes
        }
        if let bundled = Self.bundledBytes {
            return bundled
        }
        return download.announcedBytes
    }

    private static let bundledBytes: Int64? = LocalExtensionJVM.bundledFiles?.bytes

    /// Installed extensions wait for the runtime: it failed to start, or isn't on this iPhone (Browse's banner,
    /// board ios-ExtPaused).
    var isPaused: Bool {
        guard enabled, !installed.isEmpty else { return false }
        switch runtime {
        case .failed: return true
        case .needsRuntime: return !download.isBusy
        default: return false
        }
    }

    /// The ids of the sources from extensions installed here.
    var sourceIDs: Set<Int64> {
        Set(installed.flatMap { $0.info.sources.compactMap { Int64($0.id) } })
    }

    /// Whether an installed extension's source lists its latest titles.
    func supportsLatest(sourceID: Int64) -> Bool {
        installed.contains { $0.info.sources.contains { Int64($0.id) == sourceID && $0.supportsLatest } }
    }

    func setEnabled(_ on: Bool) async {
        guard isInBuild else { return }
        enabled = on
        defaults.set(on, forKey: Keys.enabled)
        publishAnime()
        if on {
            if case .off = runtime {
                runtime = jvm.isStarted ? .running(jvm.startTimes) : runtimeFiles == nil ? .needsRuntime : .ready
            }
            if case .needsRuntime = runtime {
                downloadRuntime()
            }
        } else {
            download.cancel()
            runtime = .off
        }
        await onChange?()
    }

    /// At launch: with the beta on, a runtime older than the minimum downloads again without waiting for a source.
    func resumeRuntimeUpdate() {
        guard enabled, isInBuild, LocalExtensionJVM.bundledFiles == nil, download.isConfigured,
              download.isOutdated, !download.isBusy else { return }
        runtime = .needsRuntime
        downloadRuntime()
    }

    /// Downloads the runtime (the switch, Retry, or "Download the runtime again").
    func downloadRuntime() {
        download.start { [weak self] in
            guard let self else { return }
            jvm.use(runtimeFiles)
            if enabled, !jvm.isStarted {
                runtime = .ready
            }
        }
    }

    /// Deletes the downloaded runtime and fetches it again (the Failed board's second button).
    func redownloadRuntime() {
        download.remove()
        jvm.use(runtimeFiles)
        if enabled, !jvm.isStarted {
            runtime = runtimeFiles == nil ? .needsRuntime : .ready
        }
        downloadRuntime()
    }

    /// Every installed source, from the remembered lists (no runtime needed until one is used).
    func sources() -> [any InstalledSource] {
        guard enabled, isInBuild else { return [] }
        // Anime extensions are Anime sources instead (animeSources).
        return installed.filter { !$0.info.isAnime }.flatMap { record in
            let icon = iconURL(pkg: record.info.pkgName)
            return record.info.sources.map {
                LocalExtensionSource(info: $0, host: TrackedHost(hub: self, jvm: jvm), iconURL: icon)
            }
        }
    }

    /// The icon its repository lists for an extension.
    func iconURL(pkg: String) -> URL? {
        let repository = installedRecord(pkg)?.repository
        let lists = repositories.filter { repository == nil || $0.url == repository } + repositories
        for repo in lists {
            if let icon = repo.extensions.first(where: { $0.pkg == pkg })?.iconUrl, let url = URL(string: icon) {
                return url
            }
        }
        return nil
    }

    /// Every installed Aniyomi source as an Anime source (Browse › Anime, search, the player): the same
    /// `MediaSourceHost` calls as a script source, answered by the extension host.
    func animeSources() -> [(summary: MediaHub.SourceSummary, host: MediaSourceHost)] {
        guard enabled, isInBuild else { return [] }
        return installed.filter(\.info.isAnime).flatMap { record in
            record.info.sources.compactMap { info -> (MediaHub.SourceSummary, MediaSourceHost)? in
                guard let id = Int64(info.id) else { return nil }
                let backend = LocalAnimeBackend(info: info, host: TrackedHost(hub: self, jvm: jvm))
                let host = MediaSourceHost(
                    native: backend,
                    scriptID: info.id,
                    description: LocalAnimeBackend.description(of: info, version: record.info.versionName)
                )
                let summary = MediaHub.SourceSummary(
                    id: id, name: info.name, lang: info.lang, iconURL: iconURL(pkg: record.info.pkgName),
                    version: "v\(record.info.versionName)",
                    repository: URL(string: record.repository) ?? URL(string: "https://localhost")!
                )
                return (summary, host)
            }
        }
    }

    /// Starts the runtime now (Try again, or before a repository is read).
    func start() async {
        guard enabled, isInBuild else { return }
        if case .running = runtime {
            return
        }
        jvm.use(runtimeFiles)
        guard runtimeFiles != nil || jvm.isStarted else {
            runtime = .needsRuntime
            if !download.isBusy {
                downloadRuntime()
            }
            return
        }
        runtime = .starting
        let jvm = jvm
        // The caller's priority: the early start at launch runs at utility, a tap on Install at its own.
        let result = await Task.detached(priority: Task.currentPriority) { () -> Result<Void, Error> in
            Result { try jvm.start() }
        }.value
        switch result {
        case .success:
            runtime = .running(jvm.startTimes)
            await reconcileInstalled()
        case let .failure(error):
            runtime = .failed(error.localizedDescription)
        }
    }

    /// Yorin Server's CloudStream engine in this iPhone's runtime (IosServer in the host jars), bound to 127.0.0.1:
    /// the app connects to it like to any Yorin Server. Nil when the beta is off, the runtime can't start or has no
    /// CloudStream engine (a runtime older than version 2).
    func startCloudStream() async -> (url: String, token: String)? {
        await start()
        guard case .running = runtime else { return nil }
        let folder = LocalExtensionJVM.dataDirectory.appendingPathComponent("cloudstream-server", isDirectory: true)
        let args: [String: Any] = ["dataDir": folder.path, "port": Self.cloudStreamPort, "name": "This iPhone"]
        do {
            let answer = try await jvm.call("server.start", json: JSONSerialization.data(withJSONObject: args))
            guard let object = try JSONSerialization.jsonObject(with: answer) as? [String: Any],
                  let url = object["url"] as? String, let token = object["token"] as? String
            else { throw LocalExtensionError(code: "failed", message: "CloudStream gave no address") }
            cloudStreamError = nil
            return (url, token)
        } catch {
            cloudStreamError = error.localizedDescription
            Logger(subsystem: "Tachiyomi", category: "local-extensions")
                .error("CloudStream engine: \(error.localizedDescription, privacy: .public)")
            return nil
        }
    }

    /// The engine's own status (runtime 7 and newer); nil on an older runtime or when the VM isn't up.
    func engineStatus() async -> LocalEngineLiveness.Status? {
        guard case .running = runtime,
              let data = try? await jvm.call("server.status", json: Data("{}".utf8)) else { return nil }
        return LocalEngineLiveness.Status.parse(data)
    }

    /// Stops the engine and starts it again (it can die while the app is in the background, with the runtime still
    /// up). The stop is best effort: an older runtime may not know it.
    func restartCloudStream() async -> (url: String, token: String)? {
        if case .running = runtime {
            _ = try? await jvm.call("server.stop", json: Data("{}".utf8))
        }
        return await startCloudStream()
    }

    /// Where the engine stands, for the message when it doesn't answer (YorinServerNoAnswer).
    var noAnswerEngine: YorinServerNoAnswer.Engine {
        guard enabled else { return .off }
        if download.isBusy {
            return .updating
        }
        if let cloudStreamError {
            return .engineFailed(cloudStreamError)
        }
        switch runtime {
        case let .failed(error): return .runtimeFailed(error)
        case .running: return .running
        default: return .starting
        }
    }

    /// Why the on-iPhone CloudStream engine last failed to start, if it did.
    private(set) var cloudStreamError: String?

    /// The fixed port of the on-iPhone CloudStream engine, so its add-on links stay the same between launches. Each
    /// app has its own: Yorin, Yorin Friends and Yorin Dev can be on one phone, and a second engine on a port in use
    /// fails with "Address already in use".
    nonisolated static let cloudStreamPort = port(forBundle: Bundle.main.bundleIdentifier)

    nonisolated static func port(forBundle id: String?) -> Int {
        switch id {
        case "app.yorin.ios.friends": 46105
        case let id? where id.hasPrefix("app.yorin.ios.dev"): 46106
        default: 46104
        }
    }

    nonisolated static let cloudStreamURL = "http://127.0.0.1:\(cloudStreamPort)"

    /// A source call started the runtime (the first use).
    fileprivate func noteStarted() {
        if case .running = runtime {
            return
        }
        runtime = jvm.isStarted ? .running(jvm.startTimes) : runtime
    }

    fileprivate func noteFailure(_ error: LocalExtensionError) {
        if error.code == "startFailed" || error.code == "unavailable" {
            runtime = .failed(error.message)
        } else if error.code == "noRuntime" {
            runtime = .needsRuntime
        }
    }

    // MARK: Repositories

    @discardableResult
    func addRepository(_ link: String) async throws -> LocalRepositoryRecord {
        let url = link.trimmingCharacters(in: .whitespacesAndNewlines)
        guard URL(string: url)?.scheme?.hasPrefix("http") == true else {
            throw LocalExtensionError(code: "badRequest", message: "That isn't a repository link.")
        }
        await start()
        let repo: LocalRepository = try await jvm.call("repo", ["url": url], as: LocalRepository.self)
        let record = LocalRepositoryRecord(
            url: url, name: repo.store.name, signingKey: repo.store.signingKey, extensions: repo.extensions
        )
        if let index = repositories.firstIndex(where: { $0.url == url }) {
            repositories[index] = record
        } else {
            repositories.append(record)
        }
        save()
        Self.logger.info("Added a Mihon repository with \(repo.extensions.count) extensions")
        return record
    }

    func refresh(_ repository: LocalRepositoryRecord) async throws {
        try await addRepository(repository.url)
    }

    func removeRepository(_ repository: LocalRepositoryRecord) {
        repositories.removeAll { $0.url == repository.url }
        save()
    }

    func repository(_ url: String) -> LocalRepositoryRecord? {
        repositories.first { $0.url == url }
    }

    // MARK: Extensions

    func installedRecord(_ pkg: String) -> LocalInstalledRecord? {
        installed.first { $0.info.pkgName == pkg }
    }

    func install(_ ext: LocalAvailableExtension, from repository: LocalRepositoryRecord) async throws {
        installing.insert(ext.pkg)
        defer { installing.remove(ext.pkg) }
        await start()
        var args: [String: any Sendable] = ["apkUrl": ext.apkUrl, "pkgName": ext.pkg]
        if let key = repository.signingKey {
            args["signingKeys"] = [key]
        }
        do {
            let info: LocalInstalledExtension = try await jvm.call("install", args, as: LocalInstalledExtension.self)
            installed.removeAll { $0.info.pkgName == info.pkgName }
            installed.append(LocalInstalledRecord(info: info, repository: repository.url))
            unsupported[ext.pkg] = nil
            save()
            await onChange?()
        } catch let error as LocalExtensionError where ["unsupportedLibVersion", "failed"].contains(error.code) {
            unsupported[ext.pkg] = error.message
            save()
            throw error
        }
    }

    func uninstall(_ pkg: String) async throws {
        do {
            _ = try await jvm.call("uninstall", ["pkgName": pkg], as: Bool.self)
        } catch let error as LocalExtensionError where error.code == "notInstalled" {
            // Already gone from the host.
        }
        installed.removeAll { $0.info.pkgName == pkg }
        save()
        await onChange?()
    }

    /// After a start: the host's list wins (an extension it could no longer load is dropped from the sources).
    private func reconcileInstalled() async {
        guard let list = try? await jvm.call("installed", as: [LocalInstalledExtension].self) else { return }
        let known = Dictionary(installed.map { ($0.info.pkgName, $0.repository) }, uniquingKeysWith: { a, _ in a })
        let fresh = list.map { LocalInstalledRecord(info: $0, repository: known[$0.pkgName] ?? "") }
        if fresh != installed {
            installed = fresh
            save()
            await onChange?()
        }
    }

    private func save() {
        publishAnime()
        defaults.set(try? JSONEncoder().encode(repositories), forKey: Keys.repositories)
        defaults.set(try? JSONEncoder().encode(installed), forKey: Keys.installed)
        defaults.set(try? JSONEncoder().encode(unsupported), forKey: Keys.unsupported)
    }

    /// The installed anime extensions, for the add-on pipeline (only while the beta is on).
    func publishAnime() {
        LocalAniyomiBridge.shared.setExtensions(enabled && isInBuild ? installed.map(\.info) : [])
    }

    private static func decode<T: Decodable>(_: T.Type, _ data: Data?) -> T? {
        data.flatMap { try? JSONDecoder().decode(T.self, from: $0) }
    }
}

/// The VM, telling the hub when the first use started it or it failed to.
private final class TrackedHost: LocalExtensionHost, @unchecked Sendable {
    weak var hub: LocalExtensionsHub?
    let jvm: LocalExtensionJVM

    init(hub: LocalExtensionsHub, jvm: LocalExtensionJVM) {
        self.hub = hub
        self.jvm = jvm
    }

    func call(_ method: String, json: Data) async throws -> Data {
        do {
            let data = try await jvm.call(method, json: json)
            await hub?.noteStarted()
            return data
        } catch let error as LocalExtensionError {
            await hub?.noteFailure(error)
            throw error
        }
    }
}
