import Foundation
import MangaCore
import MangaData
import MediaCore
import MediaRuntime

/// What a Receive from iPhone payload brings besides the backup: Stremio add-ons (into `stremio_addon`, as iOS
/// stores them), media repositories and the sources installed from them (with their settings), and tracker logins
/// (into the same Keychain items and preferences iOS reads).
struct TVTransferImportResult: Equatable {
    var addons = 0
    var sources = 0
    var sourceFailures: [String] = []
    var trackers = 0
}

@MainActor
enum TVTransferImport {
    static func run(
        _ payload: TVTransferPayload,
        database: AppDatabase,
        media: TVMedia
    ) async -> TVTransferImportResult {
        var result = TVTransferImportResult()
        for (index, addon) in payload.addons.enumerated() {
            guard StremioManifest.parse(addon.manifest) != nil else { continue }
            let record = StremioAddonRecord(
                transportURL: addon.url,
                manifestJSON: addon.manifest,
                position: index,
                enabled: addon.enabled,
                addedAt: .now
            )
            if await (try? database.saveStremioAddon(record)) != nil {
                result.addons += 1
            }
        }
        await importSources(payload, database: database, media: media, into: &result)
        result.trackers = TVTrackerLogins.store(payload.trackers)
        return result
    }

    private static func importSources(
        _ payload: TVTransferPayload,
        database: AppDatabase,
        media: TVMedia,
        into result: inout TVTransferImportResult
    ) async {
        guard !payload.mediaSourceRepos.isEmpty || !payload.mediaSources.isEmpty else { return }
        for repo in payload.mediaSourceRepos {
            let record = MediaSourceRepoRecord(
                url: repo.url,
                name: repo.name,
                kind: repo.kind,
                signingKey: repo.signingKey
            )
            try? await database.saveMediaSourceRepo(record)
        }
        let manager = media.manager
        var indexes: [String: MediaRepoIndex] = [:]
        for source in payload.mediaSources {
            do {
                guard let url = URL(string: source.repoUrl)
                else { throw MediaRuntimeError.notInstalled(source.sourceId) }
                if indexes[source.repoUrl] == nil {
                    indexes[source.repoUrl] = try await manager.fetchIndex(url, reload: true)
                }
                guard let entry = indexes[source.repoUrl]?.entries.first(where: { $0.scriptID == source.key }) else {
                    throw MediaRuntimeError.notInstalled(source.sourceId)
                }
                let installed = try await manager.install(entry)
                for setting in source.settings {
                    guard let data = setting.value.data(using: .utf8),
                          let value = try? JSONDecoder().decode(JSONValue.self, from: data) else { continue }
                    try? await manager.setSetting(value, key: setting.key, for: installed.id)
                }
                result.sources += 1
            } catch {
                result.sourceFailures.append("\(source.name): \(error.localizedDescription)")
            }
        }
        await media.refresh()
    }
}
