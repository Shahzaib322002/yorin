import Foundation
import MangaData
import MediaCore
import MediaRuntime
import Observation

/// What the Sources screen lists and does: the Stremio add-ons (`stremio_addon`), the repositories
/// (`media_source_repo`) and, through `TVMedia`, the installed video sources. Installs, updates and removals run on
/// the same `MediaSourceManager` iOS uses; adding is by address (typed with the tvOS keyboard).
@MainActor
@Observable
final class TVSourcesModel {
    enum Phase: Equatable {
        case loading
        case loaded
        case failed(String)
    }

    struct AddonPreview: Equatable {
        let url: String
        let manifest: StremioManifest
        /// An installed add-on with the same id: installing replaces it.
        let replaces: Bool
    }

    private(set) var phase = Phase.loading
    private(set) var addons: [StremioAddonRecord] = []
    private(set) var repos: [MediaSourceRepoRecord] = []
    /// Installed source ids a repository has a newer version of.
    private(set) var updates: Set<Int64> = []
    private(set) var busy: Set<Int64> = []
    var notice: String?

    func load(_ app: TVModel) async {
        phase = .loading
        do {
            #if DEBUG
                if TVSeed.enabled {
                    try await TVSeed.gate()
                }
            #endif
            await app.media.start()
            addons = try await Self.seededAddons(app.database)
            repos = try await app.media.manager.repositories()
            #if DEBUG
                if TVSeed.sourcesSeeded {
                    repos = [TVSeed.repoRecord]
                    updates = [9001]
                }
            #endif
            phase = .loaded
            Task { await checkUpdates(app) }
        } catch {
            phase = .failed(TVPlayerModel.text(error))
        }
    }

    /// Cinemeta and OpenSubtitles v3 are what a TV with no add-ons yet uses; they're stored so they can be turned off.
    private static func seededAddons(_ database: AppDatabase) async throws -> [StremioAddonRecord] {
        var list = try await database.stremioAddons()
        if list.isEmpty {
            for snapshot in StremioDefaults.snapshots {
                try await database.saveStremioAddon(StremioAddonRecord(
                    transportURL: snapshot.manifestURL,
                    manifestJSON: snapshot.manifestJSON,
                    position: snapshot.position,
                    enabled: true,
                    addedAt: Millis.now
                ))
            }
            list = try await database.stremioAddons()
        }
        return list.sorted { $0.position < $1.position }
    }

    /// Which installed sources have an update in their repositories (a quiet check; failures are ignored).
    func checkUpdates(_ app: TVModel) async {
        #if DEBUG
            if TVSeed.sourcesSeeded {
                return
            }
        #endif
        guard !repos.isEmpty, let catalog = try? await app.media.manager.catalog(reload: false) else { return }
        updates = Set(catalog.updates.map(\.id))
    }

    // MARK: Add-ons

    func previewAddon(_ input: String, app: TVModel) async throws -> AddonPreview {
        guard let url = StremioRoutes.normalizeInstallLink(input) else { throw TVSourcesError.badAddress }
        let manifest = try await TVCatalogService.shared.stremio.manifest(url: url)
        return AddonPreview(url: url, manifest: manifest, replaces: addons.contains {
            StremioManifest.parse($0.manifestJSON)?.id == manifest.id
        })
    }

    func install(_ preview: AddonPreview, app: TVModel) async throws {
        let same = addons.first { StremioManifest.parse($0.manifestJSON)?.id == preview.manifest.id }
        if let same, same.transportURL != preview.url {
            try await app.database.removeStremioAddon(transportURL: same.transportURL)
        }
        try await app.database.saveStremioAddon(StremioAddonRecord(
            transportURL: preview.url,
            manifestJSON: preview.manifest.raw,
            position: same?.position ?? ((addons.map(\.position).max() ?? -1) + 1),
            enabled: same?.enabled ?? true,
            addedAt: .now
        ))
        addons = try await app.database.stremioAddons().sorted { $0.position < $1.position }
    }

    func setEnabled(_ record: StremioAddonRecord, _ enabled: Bool, app: TVModel) async {
        var next = record
        next.enabled = enabled
        try? await app.database.saveStremioAddon(next)
        addons = await ((try? app.database.stremioAddons()) ?? addons).sorted { $0.position < $1.position }
    }

    func remove(_ record: StremioAddonRecord, app: TVModel) async {
        try? await app.database.removeStremioAddon(transportURL: record.transportURL)
        addons.removeAll { $0.transportURL == record.transportURL }
    }

    // MARK: Repositories

    func addRepository(_ input: String, app: TVModel) async throws -> MediaRepoIndex {
        let result = MediaRepoInput.validate(input, existing: repos.map(\.url))
        switch result {
        case let .failure(problem):
            throw TVSourcesError.message(MediaRepoInput.message(problem))
        case let .success(url):
            let index = try await app.media.manager.addRepository(url)
            repos = try await app.media.manager.repositories()
            await checkUpdates(app)
            return index
        }
    }

    func removeRepository(_ repo: MediaSourceRepoRecord, app: TVModel) async {
        guard let url = URL(string: repo.url) else { return }
        try? await app.media.manager.removeRepository(url)
        repos.removeAll { $0.url == repo.url }
    }

    func install(_ entry: MediaRepoEntry, app: TVModel) async throws {
        busy.insert(entry.id)
        defer { busy.remove(entry.id) }
        try await app.media.manager.install(entry)
        await app.media.refresh()
        updates.remove(entry.id)
    }

    func uninstall(_ id: Int64, app: TVModel) async throws {
        try await app.media.uninstall(id)
    }
}

enum TVSourcesError: LocalizedError {
    case badAddress
    case message(String)

    var errorDescription: String? {
        switch self {
        case .badAddress: "That doesn't look like an add-on address. It ends in manifest.json."
        case let .message(text): text
        }
    }
}
