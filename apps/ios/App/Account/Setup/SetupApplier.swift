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

/// What carrying out one planned row ended in.
private enum Outcome {
    case done
    case needsUser(String)
    case failed(String)
}

/// Applies the plan (`docs/setup-sync.md`, "Applying setup"). Everything installs through the managers the
/// Sources screens use, so their checks still run: SHA-256 of the script or package, the repo's signing key,
/// trust on first use for Zangetsu. Nothing here asks the user; what needs them is listed instead.
extension AppSetupDevice {
    func apply(mirror: SetupMirror) async -> SetupSyncReport {
        await apply(mirror: mirror, only: nil)
    }

    func apply(mirror: SetupMirror, only: Set<String>?) async -> SetupSyncReport {
        var report = SetupSyncReport()
        guard let app else { return report }
        let rows = await mirror.toPlan(including: app.setup.retrying, skipping: app.setup.skipped, only: only)
        guard !rows.isEmpty else { return report }

        let collection = await collect()
        let installed = Set(
            collection.items.map(\.key).filter(Self.hasInstalledKind) + collection.present.filter(Self.hasInstalledKind)
        )
        let local = await SetupLocal(installed: installed, sources: installedSourceIDs())
        let plan = SetupPlan.plan(rows: rows, local: local, platform: .ios)
        let byKey = Dictionary(rows.map { ($0.key, $0) }, uniquingKeysWith: { first, _ in first })
        let mirrorRows = await mirror.entries.mapValues(\.row)

        for entry in plan
            .unavailable {
            await mirror.record(key: entry.key, status: .unavailable, reason: entry.reason)
        }
        for entry in plan.failed {
            await mirror.record(key: entry.key, status: .failed, reason: entry.reason)
        }
        for entry in plan.needsUser {
            await mirror.record(key: entry.key, status: .needsUser, reason: entry.reason)
        }
        for key in plan.later {
            await mirror.record(key: key, status: .later, applied: false)
        }

        // Removals first, then repos before what comes from them, then the rest.
        for key in plan.remove {
            guard let row = byKey[key] else { continue }
            if await remove(row, app) {
                await mirror.recordRemoved(key: key)
                report.removed += 1
            } else {
                await mirror.record(key: key, status: .failed, reason: "Couldn't remove it", applied: false)
            }
        }
        let order = ["repo", "ext", "media", "plugin", "nuvio", "addon", "server", "langs", "source"]
        let work = (plan.install + plan.update).sorted {
            let lhs = order.firstIndex(of: byKey[$0]?.kind ?? "") ?? order.count
            let rhs = order.firstIndex(of: byKey[$1]?.kind ?? "") ?? order.count
            return lhs == rhs ? $0 < $1 : lhs < rhs
        }
        let updating = Set(plan.update)
        for key in work {
            guard let row = byKey[key] else { continue }
            switch await install(row, app, mirrorRows: mirrorRows, updating: updating.contains(key)) {
            case .done:
                await mirror.record(key: key, status: .done)
                if !updating.contains(key) {
                    report.installed += 1
                }
            case let .needsUser(reason):
                await mirror.record(key: key, status: .needsUser, reason: reason)
            case let .failed(reason):
                await mirror.record(key: key, status: .failed, reason: reason)
            }
        }
        await app.refreshSources()
        await app.media.refresh()
        await app.novels.refresh()
        let overview = await SetupOverview.build(mirror.entries, skipped: app.setup.skipped)
        report.needsUser = overview.needsYou.count
        report.failed = overview.failed.count
        return report
    }

    private static func hasInstalledKind(_ key: String) -> Bool {
        ["repo:", "ext:", "media:", "plugin:", "nuvio:", "addon:", "server:"].contains { key.hasPrefix($0) }
    }

    // MARK: Install and update

    private func install(
        _ row: SetupRow,
        _ app: AppModel,
        mirrorRows: [String: SetupRow],
        updating: Bool
    ) async -> Outcome {
        guard case let .key(key) = SetupKey.parse(row.key) else { return .failed("invalid") }
        do {
            switch key {
            case let .repo(format, _): return try await addRepo(format: format, row: row, app)
            case let .ext(format, pkg): return updating ? .done : try await installExtension(
                    format,
                    pkg,
                    row,
                    app,
                    mirrorRows
                )
            case let .media(repoURL, id): return try await installMedia(
                    repoURL,
                    id,
                    row,
                    app,
                    mirrorRows,
                    updating: updating
                )
            case let .plugin(_, id): return updating ? .done : try await installPlugin(id, row, app, mirrorRows)
            case let .nuvio(repoURL, id): return await setNuvio(repoURL, id, row, app, mirrorRows)
            case let .addon(_, url): return await setAddon(url, row, app, updating: updating)
            case let .server(server, url, user): return await addServer(server, url, user, row, app, updating: updating)
            case let .source(id): return applySource(id, row, app)
            case .langs: return applyLanguages(row)
            }
        } catch {
            return .failed(Self.reason(error))
        }
    }

    /// A short, plain reason for the Failed group.
    static func reason(_ error: any Error) -> String {
        if case ExtensionError.integrity = error {
            return "Download didn't match its checksum"
        }
        return error.localizedDescription
    }

    /// The URL to fetch: the repo row's own text when the mirror has one for this normalised URL.
    private func repoURL(_ format: String, _ normalized: String, _ mirrorRows: [String: SetupRow]) -> URL? {
        let key = SetupKey.repo(format: format, url: normalized).string ?? ""
        let text = mirrorRows[key]?.data["url"]?.string ?? normalized
        return URL(string: text) ?? URL(string: normalized)
    }

    private func addRepo(format: String, row: SetupRow, _ app: AppModel) async throws -> Outcome {
        guard case let .key(.repo(_, normalized)) = SetupKey.parse(row.key) else { return .failed("invalid") }
        let url = row.text("url").isEmpty ? normalized : row.text("url")
        let known = { (urls: [String]) in urls.contains { SetupURL.normalize($0) == normalized } }
        switch format {
        case "yorin-js":
            guard let preferences = app.setup.preferences else { return .failed("Not ready") }
            if !known(preferences.extensionRepositories) {
                preferences.extensionRepositories.append(url)
            }
        case "aidoku":
            let lists = AidokuSourceLists.shared
            if !known(lists.urls) {
                lists.urls.append(url)
            }
        case "shiori", "zangetsu":
            let repos = try await app.database.mediaSourceRepos()
            if !known(repos.map(\.url)) {
                try await app.database.saveMediaSourceRepo(MediaSourceRepoRecord(
                    url: url,
                    name: row.text("name"),
                    kind: format,
                    signingKey: row.data["signing_key"]?.string
                ))
            }
        case "lnreader":
            let repos = try await app.database.novelSourceRepos()
            if !known(repos.map(\.url)) {
                _ = try await app.database.saveNovelSourceRepo(
                    NovelSourceRepoRecord(url: url, name: row.text("name"), kind: "lnreader", addedAt: .now)
                )
            }
        case "nuvio":
            if !known(app.media.plugins.repos.map(\.url)) {
                let preview = try await app.media.plugins.preview(url)
                await app.media.plugins.add(url: preview.url, manifest: preview.manifest, text: preview.text)
            }
        default:
            return .failed("unknown")
        }
        return .done
    }

    private func installExtension(
        _ format: String,
        _ pkg: String,
        _ row: SetupRow,
        _ app: AppModel,
        _ mirrorRows: [String: SetupRow]
    ) async throws -> Outcome {
        guard let repository = repoURL(format, SetupURL.normalize(row.text("repo_url")) ?? "", mirrorRows) else {
            return .failed("The repo address is not valid")
        }
        if format == "yorin-js" {
            let index = try await app.extensions.fetchIndex(from: repository)
            guard let info = index.first(where: { $0.pkg == pkg })
            else { return .failed("It is no longer in its repo") }
            try await app.extensions.install(info, from: repository)
        } else {
            let list = try await app.aidoku.fetchList(repository)
            guard let entry = list.sources.first(where: { $0.id == pkg }) else {
                return .failed("It is no longer in its source list")
            }
            try await app.aidoku.install(entry, from: repository)
        }
        return .done
    }

    private func installMedia(
        _ repoURL: String,
        _ id: String,
        _ row: SetupRow,
        _ app: AppModel,
        _ mirrorRows: [String: SetupRow],
        updating: Bool
    ) async throws -> Outcome {
        let manager = app.media.manager
        await app.media.start()
        var sourceID: Int64?
        if updating {
            sourceID = await manager.installedSources()
                .first { $0.entry.scriptID == id && Self.normalized($0.entry.repository.absoluteString) == repoURL }?.id
        } else {
            let format = ["shiori", "zangetsu"].first {
                mirrorRows[SetupKey.repo(format: $0, url: repoURL).string ?? ""] != nil
            } ?? "shiori"
            guard let url = self.repoURL(format, repoURL, mirrorRows)
            else { return .failed("The repo address is not valid") }
            let index = try await manager.fetchIndex(url)
            guard let entry = index.entries.first(where: { $0.scriptID == id }) else {
                return .failed("It is no longer in its repo")
            }
            sourceID = try await manager.install(entry).id
        }
        if let sourceID, let settings = row.data["settings"]?.object {
            for (key, value) in SetupSecrets.filter(settings) {
                guard let text = try? String(data: JSONEncoder().encode(value), encoding: .utf8),
                      let json = try? JSONValue.parse(text) else { continue }
                // Secret settings are never in a row, and `setSetting` keeps any that is marked secret in the Keychain.
                try? await manager.setSetting(json, key: key, for: sourceID)
            }
        }
        return .done
    }

    private func installPlugin(
        _ id: String,
        _ row: SetupRow,
        _ app: AppModel,
        _ mirrorRows: [String: SetupRow]
    ) async throws -> Outcome {
        let normalized = SetupURL.normalize(row.text("repo_url")) ?? ""
        guard let url = repoURL("lnreader", normalized, mirrorRows)
        else { return .failed("The repo address is not valid") }
        let index = try await app.novels.manager.fetchIndex(url)
        guard let entry = index.entries.first(where: { $0.pluginID == id }) else {
            return .failed("It is no longer in its repo")
        }
        _ = try await app.novels.manager.install(entry)
        return .done
    }

    private func setNuvio(
        _ repoURL: String,
        _ id: String,
        _ row: SetupRow,
        _ app: AppModel,
        _ mirrorRows: [String: SetupRow]
    ) async -> Outcome {
        let plugins = app.media.plugins
        if !plugins.repos.contains(where: { SetupURL.normalize($0.url) == repoURL }) {
            let text = SetupKey.repo(format: "nuvio", url: repoURL).string
                .flatMap { mirrorRows[$0]?.text("url") } ?? repoURL
            do {
                let preview = try await plugins.preview(text.isEmpty ? repoURL : text)
                await plugins.add(url: preview.url, manifest: preview.manifest, text: preview.text)
            } catch {
                return .failed(Self.reason(error))
            }
        }
        guard let stored = plugins.repos.first(where: { SetupURL.normalize($0.url) == repoURL }) else {
            return .failed("Its repo didn't add")
        }
        guard stored.providers.contains(where: { $0.id == id }) else { return .failed("It is no longer in its repo") }
        plugins.setEnabled(repoURL: stored.url, id: id, row.data["enabled"]?.bool ?? true)
        return .done
    }

    private func setAddon(_ url: String, _ row: SetupRow, _ app: AppModel, updating: Bool) async -> Outcome {
        let stremio = app.media.stremio
        let link = row.text("transport_url").isEmpty ? url : row.text("transport_url")
        // Another device's own engine address means nothing here.
        if YorinServerEnginePort.isEngineLoopback(link) {
            return .done
        }
        await stremio.start()
        let enabled = row.data["enabled"]?.bool ?? true
        if updating {
            if let addon = stremio.addons.first(where: { SetupURL.normalize($0.key) == url }),
               addon.ref.enabled != enabled {
                await stremio.setEnabled(addon, enabled)
            }
            return .done
        }
        do {
            try await stremio
                .install(stremio.preview(row.text("transport_url").isEmpty ? url : row.text("transport_url")))
            if !enabled, let addon = stremio.addons.first(where: { SetupURL.normalize($0.key) == url }) {
                await stremio.setEnabled(addon, false)
            }
            return .done
        } catch {
            return .failed(Self.reason(error))
        }
    }

    private func addServer(
        _ server: String,
        _ url: String,
        _ user: String,
        _ row: SetupRow,
        _ app: AppModel,
        updating: Bool
    ) async -> Outcome {
        if updating {
            return .done
        }
        let name = row.text("name")
        switch server {
        case "opds":
            let preset = BookServer.Preset(rawValue: row.text("preset")) ?? .other
            // Kavita's API key is part of its address, so it is asked for on this device.
            if preset == .kavita {
                return .needsUser("sign_in")
            }
            app.novels.servers.save(
                preset: preset,
                name: name,
                address: row.text("url").isEmpty ? url : row.text("url"),
                user: "",
                secret: ""
            )
            return .done
        case "suwayomi":
            do {
                try await app.suwayomi.add(
                    name: name,
                    address: row.text("url").isEmpty ? url : row.text("url"),
                    username: "",
                    password: ""
                )
                return .done
            } catch {
                return .failed(Self.reason(error))
            }
        default:
            return .needsUser("sign_in")
        }
    }

    private func applySource(_ id: String, _ row: SetupRow, _ app: AppModel) -> Outcome {
        guard let preferences = app.setup.preferences else { return .failed("Not ready") }
        if let pinned = row.data["pinned"]?.bool {
            if pinned {
                preferences.pinnedSources.insert(id)
            } else {
                preferences.pinnedSources.remove(id)
            }
        }
        if let hidden = row.data["hidden"]?.bool {
            if hidden {
                preferences.hiddenSources.insert(id)
            } else {
                preferences.hiddenSources.remove(id)
            }
        }
        guard let sourceID = Int64(id) else { return .done }
        let defaults = UserDefaults.standard
        for (key, value) in SetupSecrets.filter(row.data["settings"]?.object ?? [:]) {
            let name = "source_\(sourceID)_\(key)"
            switch value {
            case let .bool(flag): defaults.set(flag, forKey: name)
            case let .string(text): defaults.set(text, forKey: name)
            case let .array(items): defaults.set(items.compactMap(\.string).sorted(), forKey: name)
            default: break
            }
        }
        return .done
    }

    private func applyLanguages(_ row: SetupRow) -> Outcome {
        guard let preferences = app?.setup.preferences else { return .failed("Not ready") }
        let codes = (row.data["codes"]?.array ?? []).compactMap(\.string)
        if !codes.isEmpty {
            preferences.enabledLanguages = Set(codes)
        }
        return .done
    }

    // MARK: Remove

    /// Carries out a tombstone for something this device has. False when it couldn't.
    private func remove(_ row: SetupRow, _ app: AppModel) async -> Bool {
        guard case let .key(key) = SetupKey.parse(row.key) else { return true }
        func matches(_ text: String, _ normalized: String) -> Bool {
            SetupURL.normalize(text) == normalized
        }
        do {
            switch key {
            case let .repo(format, url):
                try await removeRepo(format, url, app)
            case let .ext(format, pkg):
                if format == "yorin-js" {
                    try await app.extensions.uninstall(pkg: pkg)
                } else {
                    try await app.aidoku.uninstall(id: pkg)
                }
            case let .media(repoURL, id):
                if let source = await app.media.manager.installedSources().first(where: {
                    $0.entry.scriptID == id && matches($0.entry.repository.absoluteString, repoURL)
                }) {
                    try await app.media.manager.uninstall(source.id)
                }
            case let .plugin(_, id):
                if let plugin = await app.novels.manager.installed().valid.first(where: { $0.pluginID == id }) {
                    try await app.novels.manager.uninstall(plugin)
                }
            case .nuvio:
                break
            case let .addon(_, url):
                if let addon = app.media.stremio.addons.first(where: { matches($0.key, url) }) {
                    await app.media.stremio.remove(addon)
                }
            case let .server(server, url, user):
                await removeServer(server, url, user, app)
            case .source, .langs:
                break
            }
            return true
        } catch {
            return false
        }
    }

    private func removeRepo(_ format: String, _ url: String, _ app: AppModel) async throws {
        let same = { (text: String) in SetupURL.normalize(text) == url }
        switch format {
        case "yorin-js":
            app.setup.preferences?.extensionRepositories.removeAll(where: same)
        case "aidoku":
            AidokuSourceLists.shared.urls.removeAll(where: same)
        case "shiori", "zangetsu":
            for repo in try await app.database.mediaSourceRepos() where same(repo.url) {
                try await app.database.removeMediaSourceRepo(url: repo.url)
            }
        case "lnreader":
            for repo in try await app.database.novelSourceRepos() where same(repo.url) {
                try await app.database.removeNovelSourceRepo(url: repo.url)
            }
        case "nuvio":
            for repo in app.media.plugins.repos where same(repo.url) {
                app.media.plugins.remove(repo.url)
            }
        default:
            break
        }
    }

    private func removeServer(_ server: String, _ url: String, _ user: String, _ app: AppModel) async {
        let same = { (text: String, name: String) in SetupURL.normalize(text) == url && name == user }
        switch server {
        case "opds":
            for item in app.novels.servers.servers where same(
                item.preset == .standardEbooks ? BookServer.standardEbooksStart : item.address,
                item.userName
            ) {
                app.novels.servers.remove(item)
            }
        case "jellyfin":
            for item in app.media.jellyfin.servers
                where same(item.url, item.userName) {
                await app.media.jellyfin.remove(item)
            }
        case "suwayomi":
            for item in app.suwayomi.servers where same(item.url, item.userName) {
                await app.suwayomi.remove(item)
            }
        default:
            break
        }
    }
}
