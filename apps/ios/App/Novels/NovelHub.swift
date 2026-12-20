import Foundation
import MangaData
import NovelCore
import NovelRuntime
import Observation

/// The app's novel side: the plugin manager and its installed plugins. Nothing starts (no files, no JavaScript)
/// until a Novels screen asks.
@MainActor
@Observable
final class NovelHub {
    private(set) var installed: [InstalledNovelPlugin] = []
    /// Plugins whose file changed since install: listed as broken, never run.
    private(set) var corrupt: [InstalledNovelPlugin] = []
    private(set) var started = false
    private var settingDefinitionsBySource: [Int64: [NovelSettingDefinition]] = [:]
    private var bookFilesBySource: [Int64: Bool] = [:]

    @ObservationIgnored let database: AppDatabase
    @ObservationIgnored let books = NovelBookCache()
    /// The saved book servers (OPDS catalogs).
    let servers = BookServerStore()
    @ObservationIgnored private let directory: URL?
    @ObservationIgnored private var managerStorage: NovelSourceManager?

    init(database: AppDatabase, directory: URL? = nil) {
        self.database = database
        self.directory = directory
        // Temporary book-file downloads a crash or an exit left behind.
        Task.detached(priority: .background) { NovelBookFileDownloader.removeStaleFiles() }
    }

    /// Browser mode (docs/NOVELS_PLAN.md): the hidden web views, with the user's book servers left out.
    nonisolated static let browserSupport = NovelBrowserSupport(
        hosts: .shared,
        fetcher: WebViewNovelBrowser.shared,
        downloader: WebViewNovelBrowser.shared,
        settler: WebViewNovelBrowser.shared,
        excluded: { host in BookServerStore.hosts().contains(host.lowercased()) }
    )

    /// The manager, created on first use.
    var manager: NovelSourceManager {
        if let managerStorage {
            return managerStorage
        }
        let folder = directory ?? (try? NovelPluginStore.defaultDirectory())
            ?? FileManager.default.temporaryDirectory.appendingPathComponent("novel-plugins")
        let manager = NovelSourceManager(
            database: database,
            store: NovelPluginStore(directory: folder),
            browser: Self.browserSupport
        )
        managerStorage = manager
        return manager
    }

    /// Re-reads the installed plugins (after an install, update or removal).
    func refresh() async {
        let scan = await manager.installed()
        installed = scan.valid.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
        corrupt = scan.corrupt
        started = true
    }

    func plugin(sourceID: Int64) async throws -> NovelPlugin {
        try await manager.plugin(sourceID: sourceID)
    }

    /// The settings a plugin declares (empty: no Settings entry). Loads the plugin once per source and keeps the
    /// answer.
    func settingDefinitions(sourceID: Int64) async -> [NovelSettingDefinition] {
        if let known = settingDefinitionsBySource[sourceID] {
            return known
        }
        guard let plugin = try? await manager.plugin(sourceID: sourceID) else { return [] }
        let definitions = NovelPluginSettings.definitions(from: plugin.description.pluginSettings)
        bookFilesBySource[sourceID] = plugin.description.bookFiles
        settingDefinitionsBySource[sourceID] = definitions
        return definitions
    }

    /// Whether the plugin offers book files rather than web novels; nil until it has been loaded once.
    func offersBookFiles(sourceID: Int64) -> Bool? {
        bookFilesBySource[sourceID]
    }

    /// The cached answer of `settingDefinitions`, for menus that must not wait. Every loaded plugin has a Settings
    /// screen, since "Load through browser" is there even when the plugin declares no settings.
    func hasSettings(sourceID: Int64) -> Bool {
        settingDefinitionsBySource[sourceID] != nil
    }

    /// The hosts the source's switch "Load through browser" is offered for: the ones it requested, and its site.
    func browserHosts(sourceID: Int64) -> [String] {
        guard let plugin = source(id: sourceID) else { return [] }
        var hosts = Self.browserSupport.hosts.usedHosts(plugin: plugin.pluginID)
        if let site = URL(string: effectiveSite(sourceID: sourceID) ?? plugin.site)?.host(percentEncoded: false)?
            .lowercased(), !hosts.contains(site) {
            hosts.insert(site, at: 0)
        }
        return hosts.filter { !BookServerStore.hosts().contains($0) }
    }

    /// The site the source's addresses really belong to: its declared site unless that is a placeholder, then the first
    /// real address in `known` (the novel's, a file's), else a host the plugin used (`NovelEffectiveSite`).
    func effectiveSite(sourceID: Int64, known: [String] = []) -> String? {
        source(id: sourceID).map { Self.effectiveSite(declared: $0.site, pluginID: $0.pluginID, known: known) }
    }

    /// The novel's own page on the site: the plugin's `resolveUrl(path, true)` (else site + path), never the site's
    /// home page. An address that is already absolute stays as it is.
    func novelPageURL(_ novel: NovelRecord) async -> URL? {
        if let direct = URL(string: novel.url), direct.scheme?.hasPrefix("http") == true {
            return direct
        }
        if let plugin = try? await plugin(sourceID: novel.sourceID),
           let resolved = try? await plugin.resolveURL(path: novel.url, isNovel: true),
           let url = URL(string: resolved), url.scheme?.hasPrefix("http") == true {
            return url
        }
        guard let site = effectiveSite(sourceID: novel.sourceID, known: [novel.url]) else { return nil }
        let base = site.hasSuffix("/") ? String(site.dropLast()) : site
        let path = novel.url.hasPrefix("/") ? novel.url : "/" + novel.url
        return URL(string: base + path)
    }

    /// The chapter's own page on the site (`resolveUrl(path, false)`, else site + path), for "Open in web view". nil
    /// for
    /// a book file or a local file: they have no page.
    func chapterPageURL(_ novel: NovelRecord, chapter: NovelChapterRecord) async -> URL? {
        guard novel.filePath == nil, !isFileBook(novel), novel.sourceID != NovelIDs.localSourceID else { return nil }
        if let direct = URL(string: chapter.url), direct.scheme?.hasPrefix("http") == true {
            return direct
        }
        if let plugin = try? await plugin(sourceID: novel.sourceID),
           let resolved = try? await plugin.resolveURL(path: chapter.url, isNovel: false),
           let url = URL(string: resolved), url.scheme?.hasPrefix("http") == true {
            return url
        }
        guard let site = effectiveSite(sourceID: novel.sourceID, known: [novel.url, chapter.url]) else { return nil }
        let base = site.hasSuffix("/") ? String(site.dropLast()) : site
        let path = chapter.url.hasPrefix("/") ? chapter.url : "/" + chapter.url
        guard let url = URL(string: base + path), url.scheme?.hasPrefix("http") == true else { return nil }
        return url
    }

    nonisolated static func effectiveSite(declared: String, pluginID: String, known: [String]) -> String {
        NovelEffectiveSite.site(
            declared: declared,
            known: known,
            usedHosts: NovelBrowserHosts.shared.usedHosts(plugin: pluginID)
        )
    }

    func settingsStore(sourceID: Int64) -> NovelPluginSettingsStore? {
        source(id: sourceID).map { manager.settings(pluginID: $0.pluginID) }
    }

    /// After a setting changed: the plugin loads again and reads its settings afresh.
    func reloadPlugin(sourceID: Int64) async {
        await manager.reloadPlugin(sourceID: sourceID)
    }

    #if DEBUG
        /// Debug seed: keeps a plugin script as installed (no network), then re-reads the list.
        func installDebugPlugin(script: Data, pluginID: String, name: String) async -> Int64? {
            let folder = directory ?? (try? NovelPluginStore.defaultDirectory())
                ?? FileManager.default.temporaryDirectory.appendingPathComponent("novel-plugins")
            let entry = NovelRepoEntry(
                repository: URL(fileURLWithPath: "/debug"),
                pluginID: pluginID,
                name: name,
                site: "https://novels.example",
                lang: "en",
                version: "1.0.0",
                scriptURL: URL(fileURLWithPath: "/debug/plugin.js"),
                iconURL: nil
            )
            let record = try? NovelPluginStore(directory: folder).install(entry, script: script)
            await refresh()
            return record?.id
        }
    #endif

    func source(id: Int64) -> InstalledNovelPlugin? {
        installed.first { $0.id == id } ?? corrupt.first { $0.id == id }
    }

    /// Whether the novel is a whole book on this device (or was added from a file or a book server) rather than a
    /// plugin novel: it has no source to refresh or download chapters from.
    func isFileBook(_ novel: NovelRecord) -> Bool {
        NovelFiles.fileFormat(of: novel) != nil || NovelBookSources.contains(novel.sourceID)
    }

    func isBroken(_ id: Int64) -> Bool {
        corrupt.contains { $0.id == id }
    }

    func sourceName(id: Int64) -> String {
        if id == NovelIDs.localSourceID {
            return "Imported books"
        }
        if id == NovelIDs.gutenbergSourceID {
            return "Project Gutenberg"
        }
        if let server = servers.server(id) {
            return server.name
        }
        return source(id: id)?.name ?? "Source not installed"
    }
}
