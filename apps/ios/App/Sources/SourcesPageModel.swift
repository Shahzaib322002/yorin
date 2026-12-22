// swiftlint:disable file_length type_body_length function_body_length line_length cyclomatic_complexity
import AixRuntime
import ExtensionRuntime
import Foundation
import MangaCore
import MangaData
import MediaRuntime
import NovelRuntime
import Observation
import SourceRuntime

/// What the Sources page lists: everything installed or set up (one flat list with a kind tab each), what the
/// repos offer, and the repos. Built from the stores that already hold them (manga lists, media and novel
/// catalogs, add-ons, servers); the page re-reads the live ones (add-ons, servers, novel plugins) on every draw.
@MainActor
@Observable
final class SourcesPageModel {
    /// Browse and Settings › Sources share one, so the second screen opens with what the first loaded.
    static let shared = SourcesPageModel()

    /// An installed manga package (JavaScript or Aidoku), read when the page loads.
    private struct MangaPackage {
        let entryID: String
        let name: String
        let lang: String
        let version: String
        let iconURL: URL?
        let sourceIDs: [Int64]
        let repository: String?
        let brokenReason: String?
        let isNSFW: Bool
    }

    private let manga = SourcesModel()
    private let media = MediaExtensionsModel()
    private let novels = NovelSourcesModel()
    private var packages: [MangaPackage] = []
    private(set) var available: [AvailableItem] = []
    private(set) var repos: [SourceRepoItem] = []
    private(set) var libraryCounts: [Int64: Int] = [:]
    private(set) var loading = false
    private(set) var loadedOnce = false
    /// One line per repo that could not be fetched.
    private(set) var failures: [String] = []

    // MARK: Loading

    func load(app: AppModel, preferences: AppPreferences, reload: Bool = false) async {
        #if DEBUG
            if SourcesDebugSample.enabled {
                let empty = SourcesDebugSample.scene == "empty"
                available = empty ? [] : SourcesDebugSample.available
                repos = empty ? [] : SourcesDebugSample.repos
                loadedOnce = true
                return
            }
        #endif
        loading = true
        defer {
            loading = false
            loadedOnce = true
        }
        await manga.refresh(
            app: app,
            repositories: preferences.extensionRepositories,
            lists: AidokuSourceLists.shared.urls,
            reload: reload
        )
        await media.refresh(hub: app.media, reload: reload)
        await novels.load(app: app)
        await app.media.stremio.start()
        await readPackages(app: app)
        buildAvailable(app: app)
        buildRepos(app: app, preferences: preferences)
        failures = manga.errors + media.failures + novels.failures
            .map { "\(AppModel.repositoryLabel(URL(string: $0.key) ?? URL(fileURLWithPath: "/"))): \($0.value)" }
        let mangaLibrary = await (try? app.database.library()) ?? []
        let mediaLibrary = await (try? app.database.mediaLibrary()) ?? []
        var counts = Dictionary(grouping: mangaLibrary, by: \.manga.source).mapValues(\.count)
        counts.merge(Dictionary(grouping: mediaLibrary, by: \.media.sourceID).mapValues(\.count)) { $0 + $1 }
        counts.merge(novels.libraryCounts) { $0 + $1 }
        libraryCounts = counts
    }

    /// Re-reads what is installed, after installs or removals.
    func reloadInstalled(app: AppModel, preferences: AppPreferences) async {
        #if DEBUG
            if SourcesDebugSample.enabled {
                return
            }
        #endif
        await media.refresh(hub: app.media, reload: false)
        await novels.load(app: app)
        await readPackages(app: app)
        await manga.refresh(
            app: app,
            repositories: preferences.extensionRepositories,
            lists: AidokuSourceLists.shared.urls,
            reload: false
        )
        buildAvailable(app: app)
        buildRepos(app: app, preferences: preferences)
    }

    private func readPackages(app: AppModel) async {
        var found: [MangaPackage] = []
        for installed in await app.extensions.installedExtensions() {
            found.append(MangaPackage(
                entryID: "js:\(installed.info.pkg)",
                name: installed.info.name,
                lang: installed.info.lang,
                version: installed.info.versionName,
                iconURL: installed.iconURL,
                sourceIDs: installed.sources.map(\.id),
                repository: installed.repository.absoluteString,
                brokenReason: nil,
                isNSFW: installed.info.nsfw
            ))
        }
        for broken in await app.extensions.brokenExtensions() {
            found.append(MangaPackage(
                entryID: "js:\(broken.pkg)", name: broken.pkg, lang: "", version: "", iconURL: nil,
                sourceIDs: [], repository: nil, brokenReason: broken.reason, isNSFW: false
            ))
        }
        for installed in await app.aidoku.installedSources() {
            found.append(MangaPackage(
                entryID: "aix:\(installed.entry.id)",
                name: installed.entry.name,
                lang: installed.entry.lang,
                version: "v\(installed.entry.version)",
                iconURL: installed.source.iconURL,
                sourceIDs: [installed.source.id],
                repository: installed.list?.absoluteString,
                brokenReason: nil,
                isNSFW: installed.entry.isNSFW
            ))
        }
        for broken in await app.aidoku.brokenSources() {
            found.append(MangaPackage(
                entryID: "aix:\(broken.id)", name: broken.id, lang: "", version: "", iconURL: nil,
                sourceIDs: [], repository: nil, brokenReason: broken.reason, isNSFW: false
            ))
        }
        packages = found
    }

    private func buildAvailable(app: AppModel) {
        let installedManga = Set(manga.installed.map(\.id))
        let updates = Set(manga.updates.map(\.id))
        var items = manga.available.map {
            AvailableItem($0, installed: installedManga.contains($0.id), hasUpdate: updates.contains($0.id))
        }
        items += media.rows.map { AvailableItem($0.entry, installed: $0.installed, hasUpdate: $0.hasUpdate) }
        let installedNovels = Set(app.novels.installed.map(\.pluginID))
        var seen = Set<String>()
        for entry in novels.indexes.flatMap(\.entries) where seen.insert(entry.pluginID).inserted {
            items.append(AvailableItem(
                entry,
                installed: installedNovels.contains(entry.pluginID),
                hasUpdate: novels.updates[entry.pluginID] != nil
            ))
        }
        items += localAvailable(app: app)
        available = items
    }

    /// What the Mihon and Aniyomi repositories added for this iPhone offer.
    private func localAvailable(app: AppModel) -> [AvailableItem] {
        let hub = app.localExtensions
        guard hub.enabled, hub.isInBuild else { return [] }
        return hub.repositories.flatMap { repo in
            repo.extensions.map { ext in
                let record = hub.installedRecord(ext.pkg)
                return AvailableItem(
                    ext, repository: repo.url,
                    installed: record != nil,
                    hasUpdate: record.map { ext.versionCode > $0.info.versionCode } ?? false
                )
            }
        }
    }

    private func buildRepos(app: AppModel, preferences: AppPreferences) {
        var byRepo: [String: [AvailableItem]] = [:]
        for item in available {
            byRepo[Self.key(item.repository), default: []].append(item)
        }
        func make(_ url: String, name: String, kind: SourceLinkKind, signed: Bool?) -> SourceRepoItem {
            let items = byRepo[Self.key(url)] ?? []
            return SourceRepoItem(
                url: url, name: name, kind: kind, offered: items.count,
                installed: items.count { $0.installed }, signed: signed
            )
        }
        func label(_ url: String) -> String {
            URL(string: url).map(AppModel.repositoryLabel) ?? url
        }
        var found: [SourceRepoItem] = []
        for url in preferences.extensionRepositories {
            found.append(make(url, name: label(url), kind: .mangaRepo, signed: true))
        }
        for url in AidokuSourceLists.shared.urls {
            found.append(make(url, name: manga.listNames[url] ?? label(url), kind: .aidokuList, signed: nil))
        }
        for repo in media.repoRecords {
            let name = repo.name.isEmpty ? label(repo.url) : repo.name
            found.append(make(
                repo.url,
                name: name,
                kind: .mediaRepo,
                signed: repo.kind != MediaRepoFormat.zangetsu.rawValue
            ))
        }
        for repo in novels.repos {
            let name = novels.indexes.first { $0.repository.absoluteString == repo.url }?.name
            found.append(make(
                repo.url,
                name: name?.isEmpty == false ? name ?? "" : label(repo.url),
                kind: .novelRepo,
                signed: nil
            ))
        }
        for repo in app.media.plugins.repos {
            let manifest = app.media.plugins.manifest(repo)
            let kind: SourceLinkKind = manifest?.format == "skystream" ? .skystreamRepo : .nuvioRepo
            var item = make(repo.url, name: manifest?.name ?? label(repo.url), kind: kind, signed: nil)
            item.offered = repo.providers.count
            item.installed = repo.providers.count { $0.enabled }
            found.append(item)
        }
        let hub = app.localExtensions
        if hub.enabled, hub.isInBuild {
            for repo in hub.repositories {
                let anime = repo.extensions.contains(where: \.isAnime) && !repo.extensions.contains { !$0.isAnime }
                var item = make(
                    repo.url, name: repo.name.isEmpty ? label(repo.url) : repo.name,
                    kind: anime ? .mediaRepo : .mangaRepo, signed: nil
                )
                item.onDevice = anime ? .anime : .manga
                found.append(item)
            }
        }
        repos = found
    }

    /// The same address written two ways is one repo.
    nonisolated static func key(_ url: String) -> String {
        var value = url.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        while value.hasSuffix("/") {
            value.removeLast()
        }
        return value.replacingOccurrences(of: "http://", with: "https://")
    }

    // MARK: Reading

    var updates: [AvailableItem] {
        #if DEBUG
            if SourcesDebugSample
                .enabled {
                return SourcesDebugSample.scene == "empty" ? [] : SourcesDebugSample.updates
            }
        #endif
        return available.filter { $0.installed && $0.hasUpdate }
    }

    /// What one repo offers (its installed sources too).
    func items(of repo: SourceRepoItem) -> [AvailableItem] {
        available.filter { Self.key($0.repository) == Self.key(repo.url) }
    }

    /// Everything installed or set up, live: the stores this reads are observable.
    func installedItems(app: AppModel) -> [SourceListItem] {
        #if DEBUG
            if SourcesDebugSample.enabled {
                return SourcesDebugSample.installed
            }
        #endif
        var items = mangaItems(app: app)
        items += mediaItems(app: app)
        items += localItems(app: app)
        items += novelItems(app: app)
        items += addonItems(app: app)
        items += serverItems(app: app)
        return items
    }

    private static func health(ids: [Int64], facts: SourceHealthWords.Facts = .init()) -> SourceHealthLine {
        var facts = facts
        let monitor = SourceHealthMonitor.shared
        let worst = ids.map { monitor.status($0) }.max() ?? .unknown
        facts.status = worst
        if worst != .healthy, worst != .unknown {
            facts.reason = ids.lazy.compactMap { SourceHealthLogic.errorSummary(monitor.records[$0]) }.first
        }
        return SourceHealthWords.line(facts)
    }

    private func mangaItems(app _: AppModel) -> [SourceListItem] {
        let updates = Set(manga.updates.map(\.id))
        return packages.map { package in
            let language = package.lang.isEmpty ? "" : SourceSections.languageName(package.lang)
            return SourceListItem(
                id: package.entryID,
                target: .manga(entryID: package.entryID),
                name: package.name,
                detail: ([language] + (package.isNSFW ? ["18+"] : [])).filter { !$0.isEmpty }.joined(separator: " · "),
                badge: "MANGA",
                iconURL: package.iconURL,
                tabs: [.manga],
                health: Self.health(ids: package.sourceIDs, facts: .init(
                    hasUpdate: updates.contains(package.entryID),
                    brokenReason: package.brokenReason
                )),
                sourceIDs: package.sourceIDs,
                repository: package.repository,
                version: package.version
            )
        }
    }

    /// The extensions installed on this iPhone: Mihon ones in Manga, Aniyomi ones in Anime.
    private func localItems(app: AppModel) -> [SourceListItem] {
        let hub = app.localExtensions
        guard hub.enabled, hub.isInBuild else { return [] }
        let updates = Set(available.filter { $0.installed && $0.hasUpdate }.map(\.id))
        return hub.installed.map { record in
            let ext = record.info
            let language = ext.lang.isEmpty ? "" : SourceSections.languageName(ext.lang)
            return SourceListItem(
                id: "local:\(ext.pkgName)",
                target: .local(pkg: ext.pkgName),
                name: ext.displayName,
                detail: [language, "On this iPhone"].filter { !$0.isEmpty }.joined(separator: " · "),
                badge: ext.isAnime ? "ANIME" : "MANGA",
                iconURL: hub.iconURL(pkg: ext.pkgName),
                tabs: [ext.isAnime ? .anime : .manga],
                health: Self.health(ids: ext.sources.compactMap { Int64($0.id) }, facts: .init(
                    hasUpdate: updates.contains("local:\(ext.pkgName)")
                )),
                sourceIDs: ext.sources.compactMap { Int64($0.id) },
                repository: record.repository,
                version: "v\(ext.versionName)"
            )
        }
    }

    private func mediaItems(app: AppModel) -> [SourceListItem] {
        let hub = app.media
        let updates = Set(available.filter { $0.installed && $0.hasUpdate }.map(\.id))
        // Aniyomi extensions on this iPhone are listed once, by `localItems`, like the Mihon ones.
        let onDevice = app.localExtensions.sourceIDs
        var items: [SourceListItem] = hub.installed.filter { !onDevice.contains($0.id) }.map { source in
            var tabs: Set<ExtensionsTab> = []
            if source.serves(.anime) {
                tabs.insert(.anime)
            }
            if source.serves(.moviesTV) {
                tabs.insert(.moviesTV)
            }
            let isAnime = tabs.contains(.anime)
            return SourceListItem(
                id: "media:\(source.id)",
                target: .media(source.id),
                name: source.name,
                detail: SourceSections.languageName(source.lang),
                badge: isAnime ? "ANIME" : "MOVIES & TV",
                iconURL: source.iconURL,
                tabs: tabs,
                health: Self.health(ids: [source.id], facts: .init(
                    hasUpdate: updates.contains("media:\(source.id)"),
                    unverified: !source.isVerified
                )),
                sourceIDs: [source.id],
                repository: source.repository.absoluteString,
                version: "v\(source.version)"
            )
        }
        items += hub.broken.map { broken in
            SourceListItem(
                id: "media:\(broken.id)", target: .media(broken.id), name: broken.name, detail: "",
                badge: "ANIME", iconURL: nil, tabs: [.anime, .moviesTV],
                health: SourceHealthWords.line(.init(brokenReason: broken.reason))
            )
        }
        return items
    }

    private func novelItems(app: AppModel) -> [SourceListItem] {
        let state = NovelSourceState.shared
        var items: [SourceListItem] = app.novels.installed.map { plugin in
            var facts = SourceHealthWords.Facts(hasUpdate: novels.updates[plugin.pluginID] != nil)
            if state.needsCheck(plugin.id) != nil {
                facts.status = .needsCloudflare
            }
            var tabs: Set<ExtensionsTab> = [.novels]
            if app.novels.offersBookFiles(sourceID: plugin.id) == true {
                tabs.insert(.books)
            }
            return SourceListItem(
                id: "novel:\(plugin.pluginID)",
                target: .novel(sourceID: plugin.id, pluginID: plugin.pluginID),
                name: plugin.name,
                detail: SourceSections.languageName(plugin.lang),
                badge: "NOVEL",
                iconURL: plugin.iconURL.flatMap(URL.init(string:)),
                tabs: tabs,
                health: SourceHealthWords.line(facts),
                sourceIDs: [plugin.id],
                repository: plugin.repository,
                version: "v\(plugin.version)"
            )
        }
        items += app.novels.corrupt.map { plugin in
            SourceListItem(
                id: "novel:\(plugin.pluginID)",
                target: .novel(sourceID: plugin.id, pluginID: plugin.pluginID),
                name: plugin.name, detail: "", badge: "NOVEL", iconURL: nil, tabs: [.novels],
                health: SourceHealthWords.line(.init(brokenReason: "The file changed since install"))
            )
        }
        return items
    }

    private func addonItems(app: AppModel) -> [SourceListItem] {
        let hub = app.media.stremio
        let animeKeys = Set(hub.animeAddons.map(\.key))
        // Aniyomi extensions on this iPhone are Anime sources; their add-on form only feeds Discover.
        let hub0 = app.yorinServer
        var items: [SourceListItem] = hub.addons.filter { !LocalAniyomiAddons.isLocal($0.ref.manifestURL) }
            .map { addon in
                let status = hub.health(addon)
                let facts = SourceHealthWords.Facts(
                    status: status,
                    reason: SourceHealthLogic
                        .errorSummary(SourceHealthMonitor.shared.records[StremioHub.healthID(addon.manifest.id)]),
                    needsLink: addon.ref.needsSetup
                )
                let owner = app.yorinServer.owner(ofAddon: addon.key)
                return SourceListItem(
                    id: "addon:\(addon.key)",
                    target: .addon(key: addon.key),
                    name: addon.name,
                    detail: addon.servesLine,
                    badge: owner == nil ? "STREMIO" : "CLOUDSTREAM",
                    iconURL: (hub0.iconURL(forAddon: addon.key) ?? addon.manifest.logo).flatMap(URL.init(string:)),
                    tabs: SourcesLogic.addonTabs(
                        servesAnime: animeKeys.contains(addon.key),
                        cloudStream: hub0.modes(forAddon: addon.key).cloudStream
                    ),
                    health: owner?.isPaused == true
                        ? SourceHealthLine(text: "Paused", tone: .warn, action: nil) : SourceHealthWords.line(facts),
                    group: owner == nil ? nil : hub0.repoName(forAddon: addon.key)
                )
            }
        items += app.media.plugins.repos.map { repo in
            let manifest = app.media.plugins.manifest(repo)
            let count = repo.providers.count { $0.enabled }
            return SourceListItem(
                id: "plugins:\(repo.url)",
                target: .pluginRepo(url: repo.url),
                name: manifest?.name ?? AppModel.repositoryLabel(URL(string: repo.url) ?? URL(fileURLWithPath: "/")),
                detail: "\(count) provider\(count == 1 ? "" : "s")",
                badge: manifest?.format == "skystream" ? "SKYSTREAM" : "NUVIO",
                iconURL: nil,
                tabs: [.anime, .moviesTV],
                health: .none,
                repository: repo.url
            )
        }
        for server in app.yorinServer.servers {
            for repo in app.yorinServer.repoCache[server.serverID] ?? [] {
                let installed = repo.extensions.count(where: \.isInstalled)
                let updates = repo.extensions.count(where: CloudStreamRepoLogic.hasUpdate)
                let paused = server.isPaused
                items.append(SourceListItem(
                    id: "cloudstream:\(server.serverID):\(repo.url)",
                    target: .cloudStreamRepo(serverID: server.serverID, url: repo.url),
                    name: repo.name,
                    detail: "\(installed) of \(repo.extensionCount) installed"
                        + (updates > 0 ? " · \(updates) update\(updates == 1 ? "" : "s")" : ""),
                    badge: "CLOUDSTREAM",
                    iconURL: nil,
                    tabs: [.anime, .moviesTV],
                    health: paused ? SourceHealthLine(text: "Paused", tone: .warn, action: nil) : .none,
                    repository: repo.url,
                    group: repo.name
                ))
            }
        }
        return items
    }

    private func serverItems(app: AppModel) -> [SourceListItem] {
        var items: [SourceListItem] = []
        for server in app.media.jellyfin.servers {
            let signedIn = app.media.jellyfin.isSignedIn(server)
            items.append(SourceListItem(
                id: "jellyfin:\(server.sourceID)", target: .jellyfin(server.sourceID), name: server.name,
                detail: server.subtitle, badge: "SERVER", iconURL: nil, tabs: [.anime, .moviesTV],
                health: Self.health(ids: [server.sourceID], facts: .init(signedOut: !signedIn)),
                sourceIDs: [server.sourceID]
            ))
        }
        for share in app.media.shares.shares {
            items.append(SourceListItem(
                id: "share:\(share.sourceID)", target: .share(share.sourceID), name: share.name,
                detail: share.subtitle, badge: "FOLDER", iconURL: nil, tabs: [.anime, .moviesTV],
                health: .none, sourceIDs: [share.sourceID]
            ))
        }
        let suwayomiSources = app.sources.compactMap { $0 as? SuwayomiSource }
        for server in app.suwayomi.servers {
            let ids = suwayomiSources.filter { $0.serverID == server.serverID }.map(\.id)
            let yorin = app.yorinServer.connection(forSuwayomi: server.serverID)
            items.append(SourceListItem(
                id: "suwayomi:\(server.serverID)", target: .suwayomi(server.serverID), name: server.name,
                detail: "Manga · \(yorin == nil ? "Suwayomi" : "Yorin server") · "
                    + "\(ids.count) source\(ids.count == 1 ? "" : "s")",
                badge: "SERVER", iconURL: nil, tabs: [.manga],
                health: yorin?.isPaused == true
                    ? SourceHealthLine(text: "Paused", tone: .warn, action: nil) : Self.health(ids: ids),
                sourceIDs: ids
            ))
        }
        for server in app.novels.servers.servers {
            items.append(SourceListItem(
                id: "book:\(server.sourceID)", target: .bookServer(server.sourceID), name: server.name,
                detail: "Books · OPDS · \(server.preset.title)", badge: "SERVER", iconURL: nil,
                tabs: [.books], health: .none, sourceIDs: [server.sourceID]
            ))
        }
        return items
    }

    // MARK: Changes

    /// Adds a repo of the detected kind. Returns an error message, or nil.
    func addRepository(_ url: URL, kind: SourceLinkKind, app: AppModel, preferences: AppPreferences) async -> String? {
        let text = url.absoluteString
        switch kind {
        case .mangaRepo:
            if !preferences.extensionRepositories.contains(where: { Self.key($0) == Self.key(text) }) {
                preferences.extensionRepositories.append(text)
            }
        case .aidokuList:
            if !AidokuSourceLists.shared.urls.contains(where: { Self.key($0) == Self.key(text) }) {
                AidokuSourceLists.shared.urls.append(text)
            }
        case .mediaRepo:
            do { _ = try await app.media.manager.addRepository(url) } catch { return error.localizedDescription }
        case .novelRepo:
            do { _ = try await app.novels.manager.addRepository(url) } catch { return error.localizedDescription }
        default:
            break
        }
        await load(app: app, preferences: preferences)
        return nil
    }

    func removeRepository(_ repo: SourceRepoItem, withSources: Bool, app: AppModel, preferences: AppPreferences) async {
        if repo.onDevice != nil {
            let hub = app.localExtensions
            if withSources {
                for item in available where item.installed && Self.key(item.repository) == Self.key(repo.url) {
                    if case let .local(ext, _) = item.origin {
                        try? await hub.uninstall(ext.pkg)
                    }
                }
            }
            if let record = hub.repository(repo.url) {
                hub.removeRepository(record)
            }
            await load(app: app, preferences: preferences)
            return
        }
        let store = ManageSourcesStore()
        var plan: [ManagedSourceItem] = []
        if withSources {
            for item in available where item.installed && Self.key(item.repository) == Self.key(repo.url) {
                plan.append(contentsOf: removalItem(for: item))
            }
        }
        switch repo.kind {
        case .mangaRepo: plan.append(.init(
                kind: .mangaRepository(url: repo.url, aidoku: false),
                section: .repositories,
                title: repo.name
            ))
        case .aidokuList: plan.append(.init(
                kind: .mangaRepository(url: repo.url, aidoku: true),
                section: .repositories,
                title: repo.name
            ))
        case .mediaRepo: plan.append(.init(
                kind: .mediaRepository(url: repo.url),
                section: .repositories,
                title: repo.name
            ))
        case .novelRepo:
            if let url = URL(string: repo.url) {
                try? await app.novels.manager.removeRepository(url)
            }
        case .nuvioRepo, .skystreamRepo: plan.append(.init(
                kind: .pluginRepository(url: repo.url),
                section: .repositories,
                title: repo.name
            ))
        default: break
        }
        await store.remove(plan, mode: .manga, app: app, preferences: preferences)
        await load(app: app, preferences: preferences)
    }

    private func removalItem(for item: AvailableItem) -> [ManagedSourceItem] {
        switch item.origin {
        case let .manga(entry): [.init(kind: .mangaPackage(entryID: entry.id), section: .sources, title: item.name)]
        case let .media(entry): [.init(kind: .mediaSource(entry.id), section: .sources, title: item.name)]
        case .novel, .provider, .local: []
        }
    }

    /// Removes one installed thing (a source, add-on, plugin repo or server).
    func remove(_ item: SourceListItem, app: AppModel, preferences: AppPreferences) async {
        switch item.target {
        case let .novel(sourceID, _):
            if let plugin = app.novels.source(id: sourceID) {
                try? await app.novels.manager.uninstall(plugin)
                await app.novels.refresh()
            }
        case let .local(pkg):
            try? await app.localExtensions.uninstall(pkg)
            await app.media.refresh()
        case let .bookServer(sourceID):
            if let server = app.novels.servers.server(sourceID) {
                app.novels.servers.remove(server)
            }
        default:
            let kind: ManagedSourceItem.Kind? = switch item.target {
            case let .manga(entryID): .mangaPackage(entryID: entryID)
            case let .media(id): .mediaSource(id)
            case let .addon(key): .stremioAddon(key: key)
            case let .pluginRepo(url): .pluginRepository(url: url)
            case let .jellyfin(id): .jellyfinServer(id)
            case let .share(id): .share(id)
            case let .suwayomi(id): .suwayomiServer(id)
            default: nil
            }
            if let kind {
                await ManageSourcesStore().remove(
                    [.init(kind: kind, section: .sources, title: item.name)],
                    mode: .manga, app: app, preferences: preferences
                )
            }
        }
        await reloadInstalled(app: app, preferences: preferences)
    }
}
