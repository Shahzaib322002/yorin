import AixRuntime
import ExtensionRuntime
import Foundation
import Observation

/// Which runtime a source runs on, as the sources pages label it.
enum SourceRuntimeKind: String, Hashable {
    case javaScript = "JS"
    case aidoku = "Aidoku"
}

/// A source a repository or source list offers, from either runtime.
struct SourceEntry: Identifiable, Hashable {
    enum Origin: Hashable {
        case javaScript(ExtensionInfo, repository: URL)
        case aidoku(AixSourceList.Entry, list: URL)
    }

    let origin: Origin

    /// Unique across runtimes: a JavaScript package and an Aidoku ID never clash.
    var id: String {
        switch origin {
        case let .javaScript(info, _): "js:\(info.pkg)"
        case let .aidoku(entry, _): "aix:\(entry.id)"
        }
    }

    var name: String {
        switch origin {
        case let .javaScript(info, _): info.name
        case let .aidoku(entry, _): entry.name
        }
    }

    var lang: String {
        switch origin {
        case let .javaScript(info, _): info.lang
        case let .aidoku(entry, _): entry.lang
        }
    }

    var version: Int {
        switch origin {
        case let .javaScript(info, _): info.versionCode
        case let .aidoku(entry, _): entry.version
        }
    }

    var versionName: String {
        switch origin {
        case let .javaScript(info, _): info.versionName
        case let .aidoku(entry, _): "v\(entry.version)"
        }
    }

    var iconURL: URL? {
        switch origin {
        case let .javaScript(info, repository): info.iconURL(in: repository)
        case let .aidoku(entry, list): entry.iconURL(in: list)
        }
    }

    var isNSFW: Bool {
        switch origin {
        case let .javaScript(info, _): info.nsfw
        case let .aidoku(entry, _): entry.isNSFW
        }
    }

    /// Some adult content, without being mostly adult (Aidoku's content rating 1).
    var containsNSFW: Bool {
        switch origin {
        case .javaScript: false
        case let .aidoku(entry, _): entry.containsNSFW && !entry.isNSFW
        }
    }

    var runtime: SourceRuntimeKind {
        switch origin {
        case .javaScript: .javaScript
        case .aidoku: .aidoku
        }
    }

    /// The repository or source list that offers it.
    var repositoryURL: URL {
        switch origin {
        case let .javaScript(_, repository): repository
        case let .aidoku(_, list): list
        }
    }
}

/// An installed source package, from either runtime.
struct InstalledEntry: Identifiable, Hashable {
    let id: String
    let name: String
    let lang: String
    let version: Int
    let versionName: String
    let iconURL: URL?
    let isNSFW: Bool
    let runtime: SourceRuntimeKind

    init(_ installed: ExtensionManager.Installed) {
        id = "js:\(installed.info.pkg)"
        name = installed.info.name
        lang = installed.info.lang
        version = installed.info.versionCode
        versionName = installed.info.versionName
        iconURL = installed.iconURL
        isNSFW = installed.info.nsfw
        runtime = .javaScript
    }

    init(_ installed: AixSourceManager.Installed) {
        id = "aix:\(installed.entry.id)"
        name = installed.entry.name
        lang = installed.entry.lang
        version = installed.entry.version
        versionName = "v\(installed.entry.version)"
        iconURL = installed.source.iconURL
        isNSFW = installed.entry.isNSFW
        runtime = .aidoku
    }
}

/// An install that could not be loaded, so it can be removed.
struct BrokenEntry: Identifiable, Hashable {
    let id: String
    let name: String
    let reason: String
    let runtime: SourceRuntimeKind
}

/// State of the sources page: what repositories and source lists offer, what is installed,
/// updates, and installs in progress. Covers JavaScript extensions and Aidoku sources alike.
@MainActor
@Observable
final class SourcesModel {
    private(set) var available: [SourceEntry] = []
    private(set) var installed: [InstalledEntry] = []
    private(set) var broken: [BrokenEntry] = []
    /// Entry IDs with an install, update or removal running.
    private(set) var working: Set<String> = []
    /// Download progress of Aidoku installs, from 0 to 1.
    private(set) var progress: [String: Double] = [:]
    private(set) var loading = false
    /// The names Aidoku source lists give themselves, by list address (the Sources page's repo rows).
    private(set) var listNames: [String: String] = [:]
    /// One line per list that could not be fetched, or per failed install.
    var errors: [String] = []

    /// Installed sources with a newer version on offer.
    var updates: [SourceEntry] {
        let versions = Dictionary(installed.map { ($0.id, $0.version) }, uniquingKeysWith: { first, _ in first })
        return available.filter { entry in versions[entry.id].map { entry.version > $0 } ?? false }
    }

    /// Offered sources not installed yet, in the enabled languages.
    func notInstalled(languages: Set<String>) -> [SourceEntry] {
        let ids = Set(installed.map(\.id))
        return available.filter { !ids.contains($0.id) && languages.contains($0.lang) }
    }

    /// Fetches every repository and source list and compares them with what is installed.
    ///
    /// - Parameter reload: skips the HTTP cache (pull to refresh, the refresh button).
    func refresh(app: AppModel, repositories: [String], lists: [String], reload: Bool = false) async {
        loading = true
        defer { loading = false }
        await reloadInstalled(app: app)
        var found: [SourceEntry] = []
        var failures: [String] = []
        var names: [String: String] = [:]
        for repository in repositories.compactMap(URL.init(string:)) {
            do {
                let index = try await app.extensions.fetchIndex(from: repository, reload: reload)
                found += index.map { SourceEntry(origin: .javaScript($0, repository: repository)) }
                if await app.extensions.refreshIcons(index: index, repository: repository) {
                    await reloadInstalled(app: app)
                    await app.refreshSources()
                }
            } catch {
                failures.append("\(repository.host ?? repository.absoluteString): \(error.localizedDescription)")
            }
        }
        for list in lists.compactMap(URL.init(string:)) {
            do {
                let sourceList = try await app.aidoku.fetchList(list, reload: reload)
                found += sourceList.sources.map { SourceEntry(origin: .aidoku($0, list: list)) }
                names[list.absoluteString] = sourceList.name
            } catch {
                failures.append("\(list.host ?? list.absoluteString): \(error.localizedDescription)")
            }
        }
        // The same source in two lists: keep the newest.
        var newest: [String: SourceEntry] = [:]
        for entry in found where (newest[entry.id]?.version ?? Int.min) < entry.version {
            newest[entry.id] = entry
        }
        available = newest.values.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
        errors = failures
        listNames = names
    }

    private func reloadInstalled(app: AppModel) async {
        let javaScript = await app.extensions.installedExtensions().map(InstalledEntry.init)
        let aidoku = await app.aidoku.installedSources().map(InstalledEntry.init)
        installed = (javaScript + aidoku).sorted {
            $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending
        }
        let brokenJS = await app.extensions.brokenExtensions().map {
            BrokenEntry(id: "js:\($0.pkg)", name: $0.pkg, reason: $0.reason, runtime: .javaScript)
        }
        let brokenAix = await app.aidoku.brokenSources().map {
            BrokenEntry(id: "aix:\($0.id)", name: $0.id, reason: $0.reason, runtime: .aidoku)
        }
        broken = brokenJS + brokenAix
    }

    func install(_ entry: SourceEntry, app: AppModel) async {
        working.insert(entry.id)
        defer {
            working.remove(entry.id)
            progress[entry.id] = nil
        }
        do {
            switch entry.origin {
            case let .javaScript(info, repository):
                try await app.extensions.install(info, from: repository)
            case let .aidoku(aidokuEntry, list):
                let id = entry.id
                progress[id] = 0
                try await app.aidoku.install(aidokuEntry, from: list) { fraction in
                    Task { @MainActor [weak self] in
                        guard let self, working.contains(id) else { return }
                        progress[id] = fraction
                    }
                }
            }
            await reloadInstalled(app: app)
            await app.refreshSources()
        } catch {
            errors.append("\(entry.name): \(error.localizedDescription)")
        }
    }

    func installAll(_ entries: [SourceEntry], app: AppModel) async {
        for entry in entries {
            await install(entry, app: app)
        }
    }

    /// Removes an installed or broken source by its entry ID (`js:…` or `aix:…`).
    func uninstall(id: String, app: AppModel) async {
        working.insert(id)
        defer { working.remove(id) }
        do {
            if id.hasPrefix("js:") {
                try await app.extensions.uninstall(pkg: String(id.dropFirst(3)))
            } else if id.hasPrefix("aix:") {
                try await app.aidoku.uninstall(id: String(id.dropFirst(4)))
            }
            await reloadInstalled(app: app)
            await app.refreshSources()
        } catch {
            errors.append(error.localizedDescription)
        }
    }
}
