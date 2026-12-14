import MangaData
import NovelCore
import Observation

/// The catalog details of one title page: loads them (cache, link, auto-match), unlinks and changes the match.
/// The database row of the novel is never touched; the page fills gaps at display time (`NovelDetailsPage`).
@MainActor
@Observable
final class NovelCatalogDetailsModel {
    enum Phase {
        case loading
        case linked(NovelCatalogDetails, manual: Bool)
        case none
        case unlinked
        case error(String)
    }

    private(set) var phase: Phase = .loading

    var details: NovelCatalogDetails? {
        if case let .linked(details, _) = phase {
            details
        } else {
            nil
        }
    }

    var manual: Bool {
        if case let .linked(_, manual) = phase {
            manual
        } else {
            false
        }
    }

    var isLinked: Bool {
        details != nil
    }

    /// Once per page: from the cache when fresh; a stale copy shows at once and refreshes in the background.
    func load(_ novel: NovelRecord, app: AppModel) async {
        let service = NovelDetailsService(app: app)
        let status = await service.view(novel, force: false)
        apply(status)
        if case let .linked(_, _, stale) = status, stale {
            // A failed refresh keeps the copy that is shown.
            let fresh = await service.view(novel, force: true)
            if case .linked = fresh {
                apply(fresh)
            }
        }
    }

    /// The quiet "Retry" after an error.
    func retry(_ novel: NovelRecord, app: AppModel) async {
        phase = .loading
        await apply(NovelDetailsService(app: app).view(novel, force: true))
    }

    func unlink(_ novel: NovelRecord, app: AppModel) async {
        await NovelDetailsService(app: app).unlink(novel)
        phase = .unlinked
    }

    /// A manual choice from the sheet; throws when the catalog could not be asked (the sheet says so).
    func choose(_ novel: NovelRecord, _ pick: NovelCatalogDetails, app: AppModel) async throws {
        let status = try await NovelDetailsService(app: app).choose(novel, catalog: pick.catalog, id: pick.id)
        apply(status)
    }

    private func apply(_ status: NovelDetailsStatus) {
        switch status {
        case let .linked(details, manual, _): phase = .linked(details, manual: manual)
        case .none: phase = .none
        case .unlinked: phase = .unlinked
        case let .error(message): phase = .error(message)
        }
    }
}
