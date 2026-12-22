// swiftlint:disable cyclomatic_complexity function_body_length function_parameter_count type_name
import AixRuntime
import ExtensionRuntime
import Foundation
import MangaData
import MediaCore
import MediaRuntime
import NovelRuntime
import SourceRuntime
import YorinAccount

/// This device's setup, read from the app's stores (`docs/setup-sync.md`). What it writes down never holds a secret:
/// server passwords and tokens stay in the Keychain, media-source secrets are never in `UserDefaults`, and a
/// configured Stremio add-on travels as its `stremio-secret://` placeholder.
@MainActor
final class AppSetupDevice: SetupSyncDevice {
    weak var app: AppModel?

    init(app: AppModel) {
        self.app = app
    }

    // MARK: Collect

    func collect() async -> SetupCollection {
        guard let app, let preferences = app.setup.preferences else {
            return SetupCollection(items: [], covers: { _ in false })
        }
        var gather = Gather()
        await collectManga(app, preferences, &gather)
        await collectMedia(app, &gather)
        await collectNovels(app, &gather)
        collectServers(app, &gather)
        await collectChoices(app, preferences, &gather)
        let covered = gather.covered
        return SetupCollection(
            items: gather.items,
            present: gather.present,
            covers: { key in covered.contains { key.hasPrefix($0) } }
        )
    }

    /// The ids of every installed source, as `source:<id>` writes them.
    func installedSourceIDs() async -> Set<String> {
        guard let app else { return [] }
        var ids = Set(app.sources.map { String($0.id) })
        for source in await app.media.manager.installedSources() {
            ids.insert(String(source.id))
        }
        for plugin in await app.novels.manager.installed().valid {
            ids.insert(String(plugin.id))
        }
        return ids
    }

    private struct Gather {
        var items: [SetupCollection.Item] = []
        var present = Set<String>()
        /// Key prefixes this collection read completely.
        var covered = Set<String>()

        mutating func add(_ key: SetupKey, _ data: [String: CloudJSON]) {
            guard let text = key.string else { return }
            items.append(.init(key: text, data: data))
        }
    }

    private func collectManga(_ app: AppModel, _ preferences: AppPreferences, _ gather: inout Gather) async {
        gather.covered.formUnion(["repo:yorin-js:", "repo:aidoku:", "ext:yorin-js:", "ext:aidoku:"])
        for url in preferences.extensionRepositories {
            gather.add(.repo(format: "yorin-js", url: url), Self.repoData(url: url, kind: "manga"))
        }
        for url in AidokuSourceLists.shared.urls {
            gather.add(.repo(format: "aidoku", url: url), Self.repoData(url: url, kind: "manga"))
        }
        for installed in await app.extensions.installedExtensions() {
            gather.add(.ext(format: "yorin-js", pkg: installed.info.pkg), [
                "repo_url": .string(Self.normalized(installed.repository.absoluteString)),
                "name": .string(installed.info.name),
                "lang": .string(installed.info.lang),
                "version": .string(installed.info.versionName),
            ])
        }
        for broken in await app.extensions.brokenExtensions() {
            if let key = SetupKey.ext(format: "yorin-js", pkg: broken.pkg).string {
                gather.present.insert(key)
            }
        }
        for installed in await app.aidoku.installedSources() {
            guard let list = installed.list else {
                // Installed from a file: nothing to install it from elsewhere.
                if let key = SetupKey.ext(format: "aidoku", pkg: installed.entry.id)
                    .string {
                    gather.present.insert(key)
                }
                continue
            }
            gather.add(.ext(format: "aidoku", pkg: installed.entry.id), [
                "repo_url": .string(Self.normalized(list.absoluteString)),
                "name": .string(installed.entry.name),
                "lang": .string(installed.entry.lang),
                "version": .string(String(installed.entry.version)),
            ])
        }
        for broken in await app.aidoku.brokenSources() {
            if let key = SetupKey.ext(format: "aidoku", pkg: broken.id).string {
                gather.present.insert(key)
            }
        }
    }

    private func collectMedia(_ app: AppModel, _ gather: inout Gather) async {
        if let repos = try? await app.database.mediaSourceRepos() {
            gather.covered.formUnion(["repo:shiori:", "repo:zangetsu:"])
            for repo in repos {
                var data = Self.repoData(url: repo.url, kind: "media")
                data["name"] = .string(repo.name)
                if let key = repo.signingKey, !key.isEmpty {
                    data["signing_key"] = .string(key)
                }
                gather.add(.repo(format: repo.kind, url: repo.url), data)
            }
        }
        await app.media.start()
        // A source that is installed but won't load can't be keyed, so with one around nothing is judged removed.
        if app.media.started, app.media.broken.isEmpty {
            gather.covered.insert("media:")
        }
        if app.media.started {
            for installed in await app.media.manager.installedSources() {
                let entry = installed.entry
                var data: [String: CloudJSON] = [
                    "repo_url": .string(Self.normalized(entry.repository.absoluteString)),
                    "key": .string(entry.scriptID),
                    "name": .string(entry.name),
                ]
                data["settings"] = .object(Self.mediaSettings(sourceID: installed.id))
                gather.add(.media(repoURL: entry.repository.absoluteString, id: entry.scriptID), data)
            }
        }
        // Stremio add-ons, by transport URL; the built-in ones every device seeds are not setup.
        await app.media.stremio.start()
        gather.covered.insert("addon:stremio:")
        // The engine on this iPhone is per app and per port; its add-on links never leave the device.
        for addon in app.media.stremio.addons
            where !addon.isBuiltIn && !YorinServerEnginePort.isEngineLoopback(addon.key) {
            let secret = StremioSecrets.isPlaceholder(addon.key)
            var data: [String: CloudJSON] = [
                "transport_url": .string(addon.key),
                "position": .number(Double(addon.ref.position)),
                "enabled": .bool(addon.ref.enabled),
                "needs_secret": .bool(secret),
                "name": .string(addon.name),
            ]
            let manifest = addon.manifest.raw
            if manifest.utf8.count < 200_000 {
                data["manifest_json"] = .string(manifest)
            }
            gather.add(.addon(format: "stremio", url: addon.key), data)
        }
        // Nuvio repos and their providers.
        gather.covered.formUnion(["repo:nuvio:", "nuvio:"])
        for repo in app.media.plugins.repos {
            var data = Self.repoData(url: repo.url, kind: "media")
            if let name = app.media.plugins.manifest(repo)?.name {
                data["name"] = .string(name)
            }
            gather.add(.repo(format: "nuvio", url: repo.url), data)
            for provider in repo.providers {
                gather.add(.nuvio(repoURL: repo.url, id: provider.id), [
                    "repo_url": .string(Self.normalized(repo.url)),
                    "id": .string(provider.id),
                    "name": .string(provider.id),
                    "version": .string(provider.version ?? ""),
                    "enabled": .bool(provider.enabled),
                ])
            }
        }
    }

    private func collectNovels(_ app: AppModel, _ gather: inout Gather) async {
        if let repos = try? await app.database.novelSourceRepos() {
            gather.covered.insert("repo:lnreader:")
            for repo in repos {
                var data = Self.repoData(url: repo.url, kind: "novel")
                data["name"] = .string(repo.name)
                gather.add(.repo(format: "lnreader", url: repo.url), data)
            }
        }
        let scan = await app.novels.manager.installed()
        gather.covered.insert("plugin:lnreader:")
        for plugin in scan.valid {
            gather.add(.plugin(format: "lnreader", id: plugin.pluginID), [
                "repo_url": .string(Self.normalized(plugin.repository)),
                "name": .string(plugin.name),
                "version": .string(plugin.version),
            ])
        }
        for plugin in scan.corrupt {
            if let key = SetupKey.plugin(format: "lnreader", id: plugin.pluginID).string {
                gather.present.insert(key)
            }
        }
    }

    private func collectServers(_ app: AppModel, _ gather: inout Gather) {
        gather.covered.formUnion(["server:opds:", "server:jellyfin:", "server:suwayomi:"])
        for server in app.novels.servers.servers {
            let url = server.preset == .standardEbooks ? BookServer.standardEbooksStart : server.address
            gather.add(.server(server: "opds", url: url, user: server.userName), [
                "url": .string(url), "user": .string(server.userName), "name": .string(server.name),
                "preset": .string(server.preset.rawValue),
            ])
        }
        for server in app.media.jellyfin.servers {
            gather.add(.server(server: "jellyfin", url: server.url, user: server.userName), [
                "url": .string(server.url), "user": .string(server.userName), "name": .string(server.name),
                "flavor": .string(server.kind.rawValue),
            ])
        }
        for server in app.suwayomi.servers {
            gather.add(.server(server: "suwayomi", url: server.url, user: server.userName), [
                "url": .string(server.url), "user": .string(server.userName), "name": .string(server.name),
            ])
        }
    }

    /// Pinned and hidden sources, per-source settings and the enabled languages. Written only for what the user
    /// chose: a new device's default languages must not overwrite the account's.
    private func collectChoices(_ app: AppModel, _ preferences: AppPreferences, _ gather: inout Gather) async {
        let defaults = UserDefaults.standard
        if defaults.object(forKey: AppPreferences.Keys.enabledLanguages) != nil {
            gather.add(.langs, ["codes": .array(preferences.enabledLanguages.sorted().map(CloudJSON.string))])
        }
        let installed = await installedSourceIDs()
        let known = await app.setup.mirror.entries.keys.compactMap { key -> String? in
            guard case let .key(.source(id)) = SetupKey.parse(key) else { return nil }
            return id
        }
        let settings = Self.sourceSettings()
        let ids = preferences.pinnedSources.union(preferences.hiddenSources).union(settings.keys).union(known)
        for id in ids where installed.contains(id) {
            gather.add(.source(id: id), [
                "pinned": .bool(preferences.pinnedSources.contains(id)),
                "hidden": .bool(preferences.hiddenSources.contains(id)),
                "settings": .object(settings[id] ?? [:]),
                "kind": .string("manga"),
            ])
        }
    }

    // MARK: Helpers

    static func normalized(_ url: String) -> String {
        SetupURL.normalize(url) ?? url
    }

    static func repoData(url: String, kind: String) -> [String: CloudJSON] {
        [
            "url": .string(url),
            "name": .string(URL(string: url)?.host ?? url),
            "kind": .string(kind),
        ]
    }

    /// `source_<id>_<key>` values in `UserDefaults` (the manga sources' settings), without anything secret.
    static func sourceSettings(defaults: UserDefaults = .standard) -> [String: [String: CloudJSON]] {
        var result: [String: [String: CloudJSON]] = [:]
        for (name, value) in defaults.dictionaryRepresentation() where name.hasPrefix("source_") {
            let rest = name.dropFirst("source_".count)
            guard let underscore = rest.firstIndex(of: "_") else { continue }
            let id = String(rest[..<underscore])
            let key = String(rest[rest.index(after: underscore)...])
            guard SetupKey.isDecimal(id), !key.isEmpty, !SetupSecrets.isSecretKey(key) else { continue }
            let json: CloudJSON
            switch value {
            case let flag as Bool: json = .bool(flag)
            case let text as String: json = .string(text)
            case let list as [String]: json = .array(list.sorted().map(CloudJSON.string))
            default: continue
            }
            result[id, default: [:]][key] = json
        }
        return result
    }

    /// `media.settings.<id>`: plain values only (secrets live in the Keychain), minus anything that looks secret.
    static func mediaSettings(sourceID: Int64, defaults: UserDefaults = .standard) -> [String: CloudJSON] {
        guard let text = defaults.string(forKey: "media.settings.\(sourceID)"),
              let object = try? JSONDecoder().decode(CloudJSON.self, from: Data(text.utf8)).object else { return [:] }
        return SetupSecrets.filter(object)
    }
}
