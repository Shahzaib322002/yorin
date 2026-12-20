import Foundation
import MangaCore
import MediaCore
import Observation
import os
import SourceRuntime

/// A connected Yorin server as stored in `UserDefaults`. The access key is not here: it lives in the Keychain
/// (this device only), so it never reaches backups, sync or logs.
struct YorinServerRecord: Codable, Hashable, Identifiable, Sendable {
    /// `md5("yorin/<url>")`; the server's own UUID is `remoteID`.
    var serverID: Int64
    var remoteID: String?
    var name: String
    /// Token-free base, `http://host:4610`.
    var url: String
    var addedAt: Int64
    var version: String?
    /// The state of the last check (`YorinServerRules.State.rawValue`).
    var state: String
    /// Engines that were usable at the last good check, in `yorin.json` order.
    var engines: [String]
    var cloudStreamExtensions: Int64?
    /// Each known engine's line from the last check ("Running", "Downloading (183 MB)"), by engine id.
    var engineText: [String: String] = [:]
    /// Managed add-on key (`yorin-server://<serverId>/<internalName>`) -> the add-on's row key in `stremio_addon`.
    var addons: [String: String] = [:]
    /// The Suwayomi record's id (`md5("suwayomi/<url>/suwayomi/")`) once Suwayomi runs.
    var suwayomiServerID: Int64?

    var id: Int64 {
        serverID
    }

    /// Yorin Server's CloudStream engine in this iPhone's own extension runtime (the beta), not another computer.
    var isOnThisIPhone: Bool {
        url.hasPrefix(LocalExtensionsHub.cloudStreamURL)
    }

    var parsedState: YorinServerRules.State {
        YorinServerRules.State(rawValue: state) ?? .unreachable
    }

    var isPaused: Bool {
        parsedState.paused
    }

    /// `host:port`.
    var location: String {
        url.range(of: "://").map { String(url[$0.upperBound...]) } ?? url
    }
}

/// An address with its access key, ready to connect.
struct YorinServerPairing: Equatable {
    let baseUrl: String
    let token: String
    let remoteID: String?
}

enum YorinServerConnectError: LocalizedError, Equatable {
    case state(YorinServerRules.State)
    case pairing(YorinServerRules.PairingError)

    var errorDescription: String? {
        switch self {
        case let .state(state): YorinServerText.state(state)
        case let .pairing(error): YorinServerText.pairing(error)
        }
    }
}

/// Yorin Server connections (`docs/yorin-server.md`): one record per server, the Suwayomi source list it runs
/// (the existing Suwayomi client, base `<url>/<token>/suwayomi`) and each CloudStream extension as a managed
/// Stremio add-on. A server that stops answering keeps its sources and add-ons, shown as Paused.
@MainActor
@Observable
final class YorinServerHub {
    private enum Keys {
        static let servers = "yorin.servers"
        static let repoCache = "yorin.repoCache"
    }

    private(set) var servers: [YorinServerRecord] = []
    /// The CloudStream repositories each server listed last, by server: Browse lists them, the repository page
    /// reads them before it asks again.
    private(set) var repoCache: [Int64: [YorinServerRepo]] = [:]
    /// What each extension row is doing (`progressKey`), kept here so leaving the page doesn't lose an install.
    private(set) var progress: [String: CloudStreamRepoLogic.Progress] = [:]
    /// Servers being checked now, for "Starting extensions on this iPhone…".
    private(set) var checking: Set<Int64> = []
    /// Debug seeds show a state without asking a server.
    @ObservationIgnored var frozen = false

    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let client: YorinServerClient
    @ObservationIgnored private weak var suwayomi: SuwayomiHub?
    @ObservationIgnored private var stremioProvider: (@MainActor () -> StremioHub)?
    private static let logger = Logger(subsystem: "Tachiyomi", category: "yorin-server")

    init(defaults: UserDefaults = .standard, client: YorinServerClient = YorinServerClient()) {
        self.defaults = defaults
        self.client = client
        if let data = defaults.data(forKey: Keys.servers),
           let list = try? JSONDecoder().decode([YorinServerRecord].self, from: data) {
            servers = list
        }
        if let data = defaults.data(forKey: Keys.repoCache) {
            repoCache = CloudStreamRepoLogic.decodeCache(data)
        }
    }

    /// Hands the hub the two it feeds, and checks every saved server once.
    func attach(suwayomi: SuwayomiHub, stremio: @escaping @MainActor () -> StremioHub) {
        self.suwayomi = suwayomi
        stremioProvider = stremio
        suwayomi.managedBase = { [weak self] record in
            guard let self, let id = record.managedBy, let server = server(id),
                  let token = Self.token(server.serverID) else { return nil }
            return YorinServerRules.Urls(baseUrl: server.url, token: token).suwayomiBase
        }
        guard !servers.isEmpty else { return }
        Task {
            // The on-iPhone engine answers only once the runtime runs it.
            if servers.contains(where: \.isOnThisIPhone) {
                _ = await connectOnThisIPhone()
            }
            await refreshAll()
        }
    }

    /// Starts Yorin Server's CloudStream engine in this iPhone's extension runtime (LocalExtensionsHub), set by the
    /// app; nil when the beta is off or the runtime can't run it.
    @ObservationIgnored var startOnThisIPhone: (@MainActor () async -> (url: String, token: String)?)?

    /// The CloudStream engine on this iPhone as a connected server ("This iPhone"): started and paired on first use.
    func connectOnThisIPhone() async -> YorinServerRecord? {
        // The add sheet starts the engine as soon as a CloudStream link is recognised and Add waits for the same
        // start: one start, however many ask.
        if let connectingThisIPhone {
            return await connectingThisIPhone.value
        }
        let task = Task { await self.startAndConnectOnThisIPhone() }
        connectingThisIPhone = task
        defer { connectingThisIPhone = nil }
        return await task.value
    }

    @ObservationIgnored private var connectingThisIPhone: Task<YorinServerRecord?, Never>?

    private func startAndConnectOnThisIPhone() async -> YorinServerRecord? {
        guard let startOnThisIPhone, let started = await startOnThisIPhone() else { return nil }
        do {
            return try await connect(baseUrl: started.url, token: started.token, remoteID: nil)
        } catch {
            Self.logger.error("CloudStream on this iPhone: \(error.localizedDescription, privacy: .public)")
            return nil
        }
    }

    // MARK: Keychain

    static func tokenKey(_ serverID: Int64) -> String {
        "yorinserver.token.\(serverID)"
    }

    static func token(_ serverID: Int64) -> String? {
        Keychain.get(tokenKey(serverID))
    }

    // MARK: Records

    func server(_ serverID: Int64) -> YorinServerRecord? {
        servers.first { $0.serverID == serverID }
    }

    /// The connection a Suwayomi record belongs to, if any.
    func connection(forSuwayomi id: Int64) -> YorinServerRecord? {
        servers.first { $0.suwayomiServerID == id }
    }

    private func save() {
        if let data = try? JSONEncoder().encode(servers) {
            defaults.set(data, forKey: Keys.servers)
        }
    }

    private func update(_ serverID: Int64, _ change: (inout YorinServerRecord) -> Void) {
        guard let index = servers.firstIndex(where: { $0.serverID == serverID }) else { return }
        change(&servers[index])
        save()
    }

    private static func engineText(_ info: YorinServerRules.Info) -> [String: String] {
        Dictionary(uniqueKeysWithValues: info.engines.map { ($0.id, YorinServerText.engine($0)) })
    }

    // MARK: Checking

    /// Reads what the user scanned, pasted or typed, with the access key typed next to it when the address has none.
    static func pairing(
        address: String,
        key: String
    ) -> Result<YorinServerPairing, YorinServerConnectError> {
        switch YorinServerRules.parsePairing(address) {
        case let .invalid(error):
            return .failure(.pairing(error))
        case let .address(baseUrl, token, remoteID):
            let typed = key.trimmingCharacters(in: .whitespacesAndNewlines)
            if let token {
                return .success(YorinServerPairing(baseUrl: baseUrl, token: token, remoteID: remoteID))
            }
            if typed.isEmpty {
                return .failure(.state(.needsToken))
            }
            guard let valid = YorinServerRules.token(typed) else { return .failure(.pairing(.badToken)) }
            return .success(YorinServerPairing(baseUrl: baseUrl, token: valid, remoteID: remoteID))
        }
    }

    /// Checks the server and, when it answers right, saves the connection and adds what it runs.
    @discardableResult
    func connect(baseUrl: String, token: String, remoteID: String?) async throws -> YorinServerRecord {
        let check = await client.check(baseUrl: baseUrl, token: token, savedRemoteId: remoteID)
        guard check.state == .connected, let info = check.info else { throw YorinServerConnectError.state(check.state) }
        let urls = YorinServerRules.Urls(baseUrl: baseUrl, token: token)
        Keychain.set(token, for: Self.tokenKey(urls.serverID), thisDeviceOnly: true)
        let existing = server(urls.serverID)
        var record = YorinServerRecord(
            serverID: urls.serverID, remoteID: info.remoteId ?? remoteID, name: info.name, url: urls.baseUrl,
            addedAt: existing?.addedAt ?? Int64(Date().timeIntervalSince1970 * 1000), version: info.version,
            state: check.state.rawValue, engines: check.readyEngines,
            cloudStreamExtensions: info.engines.first { $0.id == YorinServerRules.cloudstream }?.extensions,
            engineText: Self.engineText(info)
        )
        record.addons = existing?.addons ?? [:]
        record.suwayomiServerID = existing?.suwayomiServerID
        if let index = servers.firstIndex(where: { $0.serverID == record.serverID }) {
            servers[index] = record
        } else {
            servers.append(record)
        }
        save()
        await syncEngines(record.serverID, urls: urls, ready: check.readyEngines)
        Self.logger.info("Connected a Yorin server with engines \(check.readyEngines.joined(separator: ","))")
        return server(record.serverID) ?? record
    }

    func refreshAll() async {
        for server in servers {
            await refresh(server.serverID)
        }
    }

    /// Checks one server again; a server that doesn't answer keeps its sources and add-ons, shown as Paused.
    func refresh(_ serverID: Int64) async {
        guard !frozen, let record = server(serverID) else { return }
        checking.insert(serverID)
        defer { checking.remove(serverID) }
        let token = Self.token(serverID)
        var check = await client.check(baseUrl: record.url, token: token, savedRemoteId: record.remoteID)
        // The engine on this iPhone runs only while the app does: start it (a no-op when it runs) and ask again.
        if check.state != .connected, record.isOnThisIPhone, let startOnThisIPhone, await startOnThisIPhone() != nil {
            check = await client.check(baseUrl: record.url, token: token, savedRemoteId: record.remoteID)
        }
        let newState: YorinServerRules.State = token == nil ? .needsToken : check.state
        update(serverID) {
            $0.state = newState.rawValue
            if check.state == .connected, let info = check.info {
                $0.name = info.name
                $0.version = info.version
                $0.engines = check.readyEngines
                $0.remoteID = $0.remoteID ?? info.remoteId
                $0.cloudStreamExtensions = info.engines.first { $0.id == YorinServerRules.cloudstream }?.extensions
                $0.engineText = Self.engineText(info)
            }
        }
        guard check.state == .connected, let token else { return }
        await syncEngines(
            serverID,
            urls: YorinServerRules.Urls(baseUrl: record.url, token: token),
            ready: check.readyEngines
        )
    }

    private func syncEngines(_ serverID: Int64, urls: YorinServerRules.Urls, ready: [String]) async {
        if ready.contains(YorinServerRules.suwayomi) {
            await syncSuwayomi(serverID, urls: urls)
        }
        if ready.contains(YorinServerRules.cloudstream) {
            await syncAddons(serverID, urls: urls)
            if let record = server(serverID) {
                _ = try? await repos(record)
            }
        }
    }

    // MARK: Mihon (through Suwayomi)

    private func syncSuwayomi(_ serverID: Int64, urls: YorinServerRules.Urls) async {
        guard let suwayomi, let record = server(serverID) else { return }
        do {
            if suwayomi.server(urls.suwayomiServerID) == nil {
                try await suwayomi.addManaged(
                    serverID: urls.suwayomiServerID, name: record.name, url: "\(urls.baseUrl)/suwayomi",
                    base: urls.suwayomiBase, managedBy: serverID
                )
            } else {
                try await suwayomi.refreshSources(urls.suwayomiServerID)
            }
            update(serverID) { $0.suwayomiServerID = urls.suwayomiServerID }
        } catch {
            Self.logger.error("Suwayomi on a Yorin server didn't answer: \(error.localizedDescription)")
        }
    }

    // MARK: CloudStream (as Stremio add-ons)

    /// Each extension that loaded becomes a managed add-on; the ones the server no longer lists are removed.
    private func syncAddons(_ serverID: Int64, urls: YorinServerRules.Urls) async {
        guard let stremio = stremioProvider?(), let record = server(serverID),
              let list = try? await client.addons(urls) else { return }
        await stremio.start()
        var map = record.addons
        for item in list {
            let manifestURL = urls.manifestUrl(item.internalName)
            guard let manifest = try? await stremio.client.manifest(url: manifestURL) else { continue }
            do {
                try await stremio.install(StremioAddonPreview(url: manifestURL, manifest: manifest))
            } catch {
                continue
            }
            map[urls.addonKey(item.internalName)] = StremioSecrets.isSecret(
                manifestURL: manifestURL, configurable: manifest.configurable
            ) ? StremioSecrets.placeholderKey(for: manifestURL) : manifestURL
        }
        let wanted = Set(list.map { urls.addonKey($0.internalName) })
        for (key, rowKey) in map where !wanted.contains(key) {
            await removeAddon(rowKey)
            map[key] = nil
        }
        update(serverID) { $0.addons = map }
    }

    private func removeAddon(_ rowKey: String) async {
        guard let stremio = stremioProvider?(),
              let addon = stremio.addons.first(where: { $0.key == rowKey }) else { return }
        await stremio.remove(addon)
    }

    // MARK: Removing

    /// Removes everything the connection added: its Suwayomi record, its add-ons and its access key.
    func disconnect(_ serverID: Int64) async {
        guard let record = server(serverID) else { return }
        for rowKey in record.addons.values {
            await removeAddon(rowKey)
        }
        if let suwayomi, let id = record.suwayomiServerID, let managed = suwayomi.server(id) {
            await suwayomi.remove(managed)
        }
        Keychain.set(nil, for: Self.tokenKey(serverID))
        servers.removeAll { $0.serverID == serverID }
        setRepos(serverID, nil)
        save()
    }

    // MARK: Repositories and extensions (the CloudStream engine's Bridge)

    func urls(_ record: YorinServerRecord) -> YorinServerRules.Urls? {
        Self.token(record.serverID).map { YorinServerRules.Urls(baseUrl: record.url, token: $0) }
    }

    func repos(_ record: YorinServerRecord) async throws -> [YorinServerRepo] {
        guard let urls = urls(record) else { throw YorinServerConnectError.state(.needsToken) }
        let list = try await client.repos(urls)
        setRepos(record.serverID, list)
        return list
    }

    private func setRepos(_ serverID: Int64, _ list: [YorinServerRepo]?) {
        repoCache[serverID] = list
        if let data = CloudStreamRepoLogic.encodeCache(repoCache) {
            defaults.set(data, forKey: Keys.repoCache)
        }
    }

    /// Removes a repository and, as the engine does, the extensions installed from it; their add-ons go with them.
    func removeRepo(serverID: Int64, url: String) async throws {
        guard let record = server(serverID), let urls = urls(record) else {
            throw YorinServerConnectError.state(.needsToken)
        }
        try await client.removeRepo(urls, url: url)
        await syncAddons(serverID, urls: urls)
        _ = try? await repos(record)
    }

    // MARK: Routing and progress

    static func progressKey(_ serverID: Int64, _ internalName: String) -> String {
        "\(serverID)|\(internalName)"
    }

    func progress(_ serverID: Int64, _ internalName: String) -> CloudStreamRepoLogic.Progress {
        progress[Self.progressKey(serverID, internalName)] ?? .idle
    }

    /// The server that hosts a CloudStream repository link (this iPhone's engine when it has it).
    func server(hostingRepo url: String) -> YorinServerRecord? {
        let hosts = servers.map {
            CloudStreamRepoLogic.Host(
                serverID: $0.serverID, isOnThisIPhone: $0.isOnThisIPhone, isConnected: $0.parsedState == .connected,
                repoURLs: (repoCache[$0.serverID] ?? []).map(\.url)
            )
        }
        return CloudStreamRepoLogic.server(hosting: url, in: hosts).flatMap(server)
    }

    /// Installs, updates or removes one extension with its progress on the row; failures stay on the row.
    func run(
        _ action: CloudStreamRepoLogic.Action, serverID: Int64, repoUrl: String, extension ext: YorinServerExtension
    ) async {
        guard let record = server(serverID) else { return }
        let key = Self.progressKey(serverID, ext.internalName)
        progress[key] = .working(action)
        do {
            if action == .remove {
                try await uninstall(record, extension: ext)
            } else {
                try await install(record, repoUrl: repoUrl, extension: ext)
            }
            progress[key] = nil
            let addonKey = action == .remove ? nil : addonKey(serverID: serverID, internalName: ext.internalName)
            notice = CloudStreamNotice(id: UUID(), name: ext.name, action: action, addonKey: addonKey)
        } catch {
            progress[key] = .failed(error.localizedDescription)
        }
        _ = try? await repos(record)
    }

    /// Marks the row busy at once (before any await), so a second tap finds it busy, then runs the action.
    func start(
        _ action: CloudStreamRepoLogic.Action, serverID: Int64, repoUrl: String, extension ext: YorinServerExtension
    ) {
        let key = Self.progressKey(serverID, ext.internalName)
        guard progress[key]?.workingText == nil else { return }
        progress[key] = .working(action)
        Task { await run(action, serverID: serverID, repoUrl: repoUrl, extension: ext) }
    }

    /// The repository an installed CloudStream add-on (by its `stremio_addon` row key) comes from.
    func repoName(forAddon rowKey: String) -> String? {
        guard let server = owner(ofAddon: rowKey),
              let managedKey = server.addons.first(where: { $0.value == rowKey })?.key,
              let internalName = managedKey.split(separator: "/").last.map(String.init) else { return nil }
        return repoCache[server.serverID]?.first { repo in
            repo.extensions.contains { $0.internalName == internalName && $0.isInstalled }
        }?.name
    }

    /// The types (`tvTypes`) of the CloudStream extension behind an installed add-on (by its `stremio_addon` row key).
    func extensionTypes(forAddon rowKey: String) -> [String]? {
        guard let server = owner(ofAddon: rowKey),
              let managedKey = server.addons.first(where: { $0.value == rowKey })?.key,
              let internalName = managedKey.split(separator: "/").last.map(String.init) else { return nil }
        for repo in repoCache[server.serverID] ?? [] {
            if let found = repo.extensions.first(where: { $0.internalName == internalName }) {
                return found.types
            }
        }
        return nil
    }

    /// The icon the repository lists for an installed CloudStream add-on (by its `stremio_addon` row key).
    func iconURL(forAddon rowKey: String) -> String? {
        guard let server = owner(ofAddon: rowKey),
              let managedKey = server.addons.first(where: { $0.value == rowKey })?.key,
              let internalName = managedKey.split(separator: "/").last.map(String.init) else { return nil }
        for repo in repoCache[server.serverID] ?? [] {
            if let icon = repo.extensions.first(where: { $0.internalName == internalName })?.iconURL, !icon.isEmpty {
                return icon
            }
        }
        return nil
    }

    /// The add-on's key for a CloudStream extension installed on `serverID`, for "Open" after an install.
    func addonKey(serverID: Int64, internalName: String) -> String? {
        guard let record = server(serverID) else { return nil }
        return record.addons.first { $0.key.hasSuffix("/" + internalName) }?.value
    }

    /// The short confirmation shown after an install, update or removal finishes.
    private(set) var notice: CloudStreamNotice?

    func clearNotice() {
        notice = nil
    }

    /// Clears a row's failure (Try again or leaving the page).
    func dismissFailure(_ serverID: Int64, _ internalName: String) {
        let key = Self.progressKey(serverID, internalName)
        if case .failed = progress[key] {
            progress[key] = nil
        }
    }

    func addRepo(_ record: YorinServerRecord, url: String) async throws {
        guard let urls = urls(record) else { throw YorinServerConnectError.state(.needsToken) }
        _ = try await client.addRepo(urls, url: url)
    }

    func install(_ record: YorinServerRecord, repoUrl: String, extension ext: YorinServerExtension) async throws {
        guard let urls = urls(record) else { throw YorinServerConnectError.state(.needsToken) }
        try await client.install(urls, repoUrl: repoUrl, internalName: ext.internalName, update: ext.isInstalled)
        await syncAddons(record.serverID, urls: urls)
    }

    func uninstall(_ record: YorinServerRecord, extension ext: YorinServerExtension) async throws {
        guard let urls = urls(record) else { throw YorinServerConnectError.state(.needsToken) }
        try await client.uninstall(urls, internalName: ext.internalName)
        await syncAddons(record.serverID, urls: urls)
    }

    // MARK: Managed add-ons

    /// The connection that added the Stremio add-on stored under `rowKey`, if one did.
    func owner(ofAddon rowKey: String) -> YorinServerRecord? {
        servers.first { $0.addons.values.contains(rowKey) }
    }

    // MARK: Finding servers

    /// What a server at `baseUrl` says about itself (no access key needed), for the "Found on your network" rows.
    func info(baseUrl: String) async -> YorinServerRules.Info? {
        await client.check(baseUrl: baseUrl, token: nil, savedRemoteId: nil).info
    }

    // MARK: Repositories

    /// A Mihon or CloudStream repository link and where it can be added.
    struct RepoOffer: Equatable {
        let serverID: Int64
        let serverName: String
        let kind: YorinServerRules.RepoKind
        let url: String
    }

    /// Whether a pasted link is a Mihon or CloudStream repository (`YorinServerRules.classifyLink`, then what the
    /// address answers), as the repository URL.
    func classifyRepository(_ text: String) async -> (kind: YorinServerRules.RepoKind, url: String)? {
        let link = YorinServerRules.classifyLink(text)
        switch link.kind {
        case .mihon, .cloudstream:
            return link.repoUrl.map { (link.kind, $0) }
        case .needsBody:
            guard let url = link.repoUrl else { return nil }
            let body = await Self.fetch(url)
            guard let body else {
                // Mihon's `index.pb` is a protobuf store index, not text.
                return url.lowercased().split(separator: "?").first?.hasSuffix(".pb") == true ? (.mihon, url) : nil
            }
            var result = YorinServerRules.classifyBody(url: url, body: body, pluginList: nil)
            if result.kind == .needsPluginList, let list = result.url {
                result = await YorinServerRules.classifyBody(url: url, body: body, pluginList: Self.fetch(list))
            }
            return result.kind == .mihon || result.kind == .cloudstream ? (result.kind, url) : nil
        default:
            return nil
        }
    }

    /// What a pasted CloudStream repository holds, for the add sheet: its name, description and extension names
    /// (`repo.json`: name, description, pluginLists; each list an array of plugins with a name).
    struct RepoPreview: Equatable, Sendable {
        var name: String
        var description: String?
        var extensions: [String]
    }

    nonisolated static func cloudStreamPreview(_ url: String) async -> RepoPreview? {
        guard let body = await fetch(url), let data = body.data(using: .utf8),
              let repo = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        // The plugin lists load together, kept in the repository's order.
        let lists = Array((repo["pluginLists"] as? [String] ?? []).prefix(8))
        let found = await withTaskGroup(of: (Int, [String]).self) { group in
            for (index, list) in lists.enumerated() {
                group.addTask {
                    guard let text = await fetch(list), let listData = text.data(using: .utf8),
                          let plugins = try? JSONSerialization.jsonObject(with: listData) as? [[String: Any]]
                    else { return (index, []) }
                    return (index, plugins.compactMap { ($0["name"] as? String) ?? ($0["internalName"] as? String) })
                }
            }
            var byIndex: [Int: [String]] = [:]
            for await (index, names) in group {
                byIndex[index] = names
            }
            return byIndex
        }
        let names = lists.indices.flatMap { found[$0] ?? [] }
        let name = (repo["name"] as? String).flatMap { $0.isEmpty ? nil : $0 }
            ?? URL(string: url)?.host ?? "CloudStream repository"
        let description = (repo["description"] as? String).flatMap { $0.isEmpty ? nil : $0 }
        return RepoPreview(name: name, description: description, extensions: names)
    }

    /// Where a pasted repository link could be added: a connected server whose engine can take it.
    func offer(for text: String) async -> RepoOffer? {
        let usable = servers.filter { $0.parsedState == .connected }
        guard !usable.isEmpty || startOnThisIPhone != nil,
              let found = await classifyRepository(text) else { return nil }
        let engine = found.kind == .mihon ? YorinServerRules.suwayomi : YorinServerRules.cloudstream
        var server = usable.first(where: { $0.engines.contains(engine) })
        if server == nil, found.kind == .cloudstream {
            // No server runs CloudStream: this iPhone's extension runtime can (the beta).
            server = await connectOnThisIPhone()
        }
        guard let server else { return nil }
        return RepoOffer(serverID: server.serverID, serverName: server.name, kind: found.kind, url: found.url)
    }

    /// The server id of a CloudStream offer for this iPhone's engine before the engine has started (`add` starts
    /// it and uses the real record).
    static let thisIPhonePending: Int64 = -1

    /// Where a recognised CloudStream repository goes, without waiting for any engine: a connected server that runs
    /// CloudStream, else this iPhone's engine (`thisIPhonePending`; the caller checks the beta is on).
    func quickCloudStreamOffer(url: String) -> RepoOffer? {
        if let server = servers.first(where: {
            $0.parsedState == .connected && $0.engines.contains(YorinServerRules.cloudstream)
        }) {
            return RepoOffer(serverID: server.serverID, serverName: server.name, kind: .cloudstream, url: url)
        }
        guard startOnThisIPhone != nil else { return nil }
        return RepoOffer(serverID: Self.thisIPhonePending, serverName: "this iPhone", kind: .cloudstream, url: url)
    }

    /// Adds the repository to the server: Mihon through Suwayomi's settings (then its extension list is re-read),
    /// CloudStream through the Bridge. Returns the offer as added (a pending iPhone offer gets the engine's record).
    @discardableResult
    func add(_ offer: RepoOffer) async throws -> RepoOffer {
        var offer = offer
        if offer.serverID == Self.thisIPhonePending {
            guard let started = await connectOnThisIPhone() else { throw YorinServerConnectError.state(.unreachable) }
            offer = RepoOffer(serverID: started.serverID, serverName: started.name, kind: offer.kind, url: offer.url)
        }
        guard let record = server(offer.serverID) else { throw YorinServerConnectError.state(.unreachable) }
        switch offer.kind {
        case .mihon:
            guard let suwayomi, let id = record.suwayomiServerID, let managed = suwayomi.server(id) else {
                throw YorinServerConnectError.state(.engineOff)
            }
            let client = suwayomi.client(managed)
            try await client.addExtensionRepo(offer.url)
            _ = try? await client.extensions(refresh: true)
        default:
            try await addRepo(record, url: offer.url)
            _ = try? await repos(record)
        }
        return offer
    }

    /// The Mihon repository links the server's Suwayomi reads.
    func mihonRepos(_ record: YorinServerRecord) async -> [String] {
        guard let suwayomi, let id = record.suwayomiServerID, let managed = suwayomi.server(id) else { return [] }
        return await (try? suwayomi.client(managed).extensionRepos()) ?? []
    }

    /// A repository index as text; nil when it can't be fetched.
    nonisolated static func fetch(_ link: String) async -> String? {
        guard let url = URL(string: link) else { return nil }
        var request = URLRequest(url: url, timeoutInterval: 12)
        request.setValue("application/json, */*", forHTTPHeaderField: "Accept")
        guard let (data, response) = try? await RepositoryRedirects.data(for: request),
              (response as? HTTPURLResponse).map({ (200 ..< 300).contains($0.statusCode) }) ?? true,
              data.count < 8_000_000 else { return nil }
        return String(data: data, encoding: .utf8)
    }

    #if DEBUG
        /// `-uitest-yorin-server`: a connection as if made, without asking a server.
        func debugSeed(_ record: YorinServerRecord) {
            frozen = true
            servers = [record]
        }
    #endif
}

/// The English text behind each message key of the fixtures (`yorinServer.state.*`, `yorinServer.engine.*`).
enum YorinServerText {
    static func state(_ state: YorinServerRules.State) -> String {
        switch state {
        case .connected: "Connected"
        case .unreachable: "Can't reach the server. Check the address, and that it's on and on this network."
        case .notYorinServer: "That address isn't a Yorin server."
        case .updateYorin: "This server is newer than your Yorin. Update Yorin to connect."
        case .differentServer: "A different server answers at this address."
        case .needsToken: "Enter the access key shown under the QR code."
        case .wrongToken: "That access key isn't right."
        case .engineOff: "The server's engines are off. Turn one on in Settings › Yorin server on the computer."
        case .starting: "The server is still starting. Try again in a moment."
        case .serverError: "The server ran into a problem. Try again in a moment."
        }
    }

    static func pairing(_ error: YorinServerRules.PairingError) -> String {
        switch error {
        case .empty: "Enter the server's address."
        case .notServerLink: "That link isn't a Yorin server link."
        case .missingUrl: "The link has no server address."
        case .missingToken: "The link has no access key."
        case .badToken: "The access key isn't right. It is 43 letters and numbers."
        case .badPort: "The port isn't right. Yorin servers use 4610 unless changed."
        case .badUrl: "That doesn't look like a server address."
        case .badScheme: "Use an http or https address."
        }
    }

    static func engine(_ engine: YorinServerRules.Engine) -> String {
        switch engine.status {
        case "running":
            switch engine.id {
            case YorinServerRules.cloudstream:
                engine.extensions.map { "\($0) extension\($0 == 1 ? "" : "s")" } ?? "Running"
            case YorinServerRules.suwayomi: engine.version.map { "Suwayomi \($0)" } ?? "Running"
            default: "Running"
            }
        case "downloading":
            engine.downloadBytes.map {
                "Downloading (\(ByteCountFormatter.string(fromByteCount: $0, countStyle: .file)))"
            } ?? "Downloading"
        case "starting": "Starting"
        case "off": "Off"
        case "failed": engine.error.map { "Failed: \($0)" } ?? "Failed"
        default: "Unknown"
        }
    }
}

/// "AllMovieLand installed": what the repository page tells after an action finishes, with Open when the add-on exists.
struct CloudStreamNotice: Equatable, Identifiable {
    let id: UUID
    let name: String
    let action: CloudStreamRepoLogic.Action
    let addonKey: String?

    var text: String {
        switch action {
        case .install: "\(name) installed. Find it in Browse."
        case .update: "\(name) updated."
        case .remove: "\(name) removed."
        }
    }
}
