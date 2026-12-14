import MangaData
import NovelCore
import Observation
import SwiftUI

/// What a card needs to ask for its catalog cover: the novel's source, url and what the match query uses.
struct NovelCoverLookup: Hashable {
    var sourceID: Int64
    var url: String
    var title: String
    var author: String?
    var kind: NovelKind?

    /// A card of a source's browse or search grid (no database row yet).
    static func card(sourceID: Int64, path: String, name: String) -> NovelCoverLookup {
        NovelCoverLookup(sourceID: sourceID, url: path, title: name, author: nil, kind: nil)
    }

    var key: String {
        "\(sourceID)|\(url)"
    }
}

/// "Covers: Catalog first" for cards (docs/NOVELS_PLAN.md, "Details from catalogs"). Sources on the default ("Source")
/// never cause a lookup. For the others a card asks when it appears; two lookups at most run at a time, in the order
/// asked; each novel is asked once per session (a miss included) and the answer is cached on disk for 30 days. Until it
/// arrives a card keeps the plugin's cover (or the generated one) at the same size.
@MainActor
@Observable
final class NovelCatalogCovers {
    static let shared = NovelCatalogCovers()

    /// Sources set to "Catalog first".
    private(set) var sources: Set<Int64> = NovelDetailsService.catalogFirstSources()
    /// Answers by `<source id>|<url>`; a nil cover is "no match".
    private(set) var found: [String: String?] = [:]
    @ObservationIgnored private var service: NovelDetailsService?
    @ObservationIgnored private var lookups: [String: NovelCoverLookup] = [:]
    @ObservationIgnored private lazy var queue = LookupQueue<String?>(
        run: { [weak self] key in
            guard let self, let lookup = lookups[key], let service else { throw CancellationError() }
            return try await service.catalogCover(
                sourceID: lookup.sourceID,
                url: lookup.url,
                title: lookup.title,
                author: lookup.author,
                kind: lookup.kind
            )
        },
        done: { [weak self] key, cover in self?.found[key] = .some(cover) }
    )

    func isCatalogFirst(_ sourceID: Int64) -> Bool {
        sources.contains(sourceID)
    }

    func setCatalogFirst(_ on: Bool, sourceID: Int64) {
        NovelDetailsService.setCatalogFirst(on, sourceID: sourceID)
        sources = NovelDetailsService.catalogFirstSources()
        found = [:]
    }

    /// The card appeared: asks for its catalog cover when its source is Catalog first.
    func visible(_ lookup: NovelCoverLookup, app: AppModel) {
        guard sources.contains(lookup.sourceID) else { return }
        if service == nil {
            service = NovelDetailsService(app: app)
        }
        lookups[lookup.key] = lookup
        queue.ask(lookup.key)
    }

    /// `match` (a cover), `none` (answered without one) or `pending`.
    func state(_ lookup: NovelCoverLookup) -> (catalog: NovelCoverPick.Catalog, cover: String?) {
        guard sources.contains(lookup.sourceID), let answer = found[lookup.key] else { return (.pending, nil) }
        if let cover = answer {
            return (.match, cover)
        }
        return (.none, nil)
    }
}
