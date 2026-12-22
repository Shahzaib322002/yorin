import MangaData
import MediaCore
import SwiftUI

/// Modern Browse in Movies & TV: search, the top rated carousel, Continue watching, add-ons, Trakt's picks, a shelf
/// per add-on catalog, genres, then the add-ons grid.
struct ModernTVBrowseView: View {
    @Environment(AppModel.self) private var app
    @Environment(AppPreferences.self) private var preferences
    @Environment(\.navigate) private var navigate
    @State private var customizing = false
    @State private var showingExtensions = false
    @State private var heroCurrent: String?
    @State private var playback: PresentedPlayback?
    @State private var searchQuery: String?
    private let model = ModernMediaModels.tv
    private var store = BrowseStyleStore.shared
    private var modes = MediaModeStore.shared

    private var layout: BrowseLayout {
        store.layout(for: .moviesTV)
    }

    private var sectionIDs: [String] {
        BrowseLayoutLogic.visible(
            layout: layout,
            available: BrowseSection.fixed(for: .moviesTV) + model.catalogRows.map(\.id),
            defaults: BrowseSection.defaultOrder(for: .moviesTV)
        ) { _ in true }
    }

    var body: some View {
        ModernMediaPage(
            mode: .moviesTV,
            heroState: heroState,
            heroCurrent: $heroCurrent,
            customizing: $customizing,
            showingExtensions: $showingExtensions,
            refresh: { await model.reload(app: app) },
            ids: sectionIDs,
            section: { id in section(id) }
        )
        .task(id: modes.libraryVersion) { await model.start(app: app) }
        .mediaPlayback($playback)
        .navigationDestination(item: $searchQuery) { query in
            ModernMediaSearchPage(mode: .moviesTV, query: query)
        }
    }

    private var heroState: HeroState {
        switch model.featured {
        case .loading: .loading
        case .failed: .none
        case let .ready(items): .ready(items.map(heroEntry))
        }
    }

    private func heroEntry(_ preview: StremioMetaPreview) -> HeroEntry {
        HeroEntry(
            item: item(preview),
            eyebrow: (preview.genres.prefix(2) + [preview.year.map(String.init)].compactMap(\.self))
                .joined(separator: " · "),
            primaryTitle: "Watch",
            primaryImage: "play.fill",
            primary: { navigate(.mediaDetail(TVDiscoverModel.target(preview))) },
            secondaryImage: "plus",
            secondaryLabel: "Add to library",
            secondary: {
                Task {
                    let added = await TVDiscoverModel.addToLibrary(preview, database: app.database)
                    Haptics.play(added ? .success : .failure)
                    app.mediaTracking.toasts.show(
                        added ? "Added \(preview.name) to your library" : "Couldn't add \(preview.name)",
                        style: added ? .success : .failure
                    )
                }
            }
        )
    }

    private static func itemID(_ preview: StremioMetaPreview) -> String {
        "\(preview.type)/\(preview.id)"
    }

    private func item(_ preview: StremioMetaPreview) -> ShelfItem {
        ShelfItem(
            id: Self.itemID(preview),
            title: preview.name,
            subtitle: TVDiscoverModel.caption(preview),
            cover: preview.poster,
            art: preview.background
        )
    }

    @ViewBuilder
    // swiftlint:disable:next cyclomatic_complexity function_body_length
    private func section(_ id: String) -> some View {
        let addons = app.media.stremio.addons.filter { app.yorinServer.modes(forAddon: $0.key).moviesTV }
        switch id {
        case BrowseSection.search:
            ModernSearchField(prompt: "Search movies & shows", history: preferences.searchHistory) { query in
                preferences.recordSearch(query)
                searchQuery = query
            }
        case BrowseSection.continueReading:
            if !ContinueWatchingStore.shared.visible(model.continueWatching).isEmpty {
                ModernContinueWatching(
                    items: ContinueWatchingStore.shared.visible(model.continueWatching),
                    playback: $playback
                )
            }
        case BrowseSection.pinnedSources:
            if !addons.isEmpty {
                SourceQuickStrip(
                    title: "Your add-ons",
                    sources: ModernMediaSources.quick(
                        addons.map { ModernMediaSources.tile(
                            $0,
                            pinned: [],
                            icon: app.yorinServer.iconURL(forAddon: $0.key)
                        ) },
                        pinned: layout.pinned
                    ),
                    open: { navigate(.stremioAddon(key: $0.id)) },
                    manage: { showingExtensions = true },
                    itemMenu: { ModernMediaSources.pinMenu($0, mode: .moviesTV) }
                )
            }
        case BrowseSection.allSources:
            ModernServerGrids()
            if !addons.isEmpty {
                SourcesGridSection(
                    title: "All add-ons",
                    sources: addons.map { ModernMediaSources.tile(
                        $0,
                        pinned: layout.pinned,
                        icon: app.yorinServer.iconURL(forAddon: $0.key)
                    ) },
                    open: { navigate(.stremioAddon(key: $0.id)) },
                    itemMenu: { ModernMediaSources.pinMenu($0, mode: .moviesTV) }
                )
            }
        case TvDiscoverRows.recommended:
            if !model.recommended.isEmpty {
                shelf(id, title: model.title(id), caption: "Trakt", state: .ready(model.recommended))
            }
        case TvDiscoverRows.genres:
            if !model.genres.isEmpty {
                VStack(alignment: .leading, spacing: 12) {
                    ModernSectionHeader(title: "Genres")
                    TVGenreChips(genres: model.genres) { genre in
                        if let row = model.catalogRows.first(where: { $0.fixed == .popularMovies }) {
                            navigate(.tvCatalog(TVCatalogQuery(
                                title: genre,
                                addonKey: row.addon.manifestURL,
                                type: row.catalog.type,
                                catalogID: row.catalog.id,
                                genre: genre
                            )))
                        }
                    }
                }
            }
        default:
            if let state = model.rows[id] {
                shelf(id, title: model.title(id), caption: model.caption(id), state: state, seeAll: seeAll(id))
            }
        }
    }

    private func shelf(
        _ id: String,
        title: String,
        caption: String?,
        state: Loadable<[StremioMetaPreview]>,
        seeAll: (() -> Void)? = nil
    ) -> some View {
        let items = state.value ?? []
        let shelfState: Loadable<[ShelfItem]> = switch state {
        case .loading: .loading
        case let .failed(message): .failed(message)
        case let .ready(list): .ready(list.map(item))
        }
        let find = { (shelf: ShelfItem) in items.first { Self.itemID($0) == shelf.id } }
        return ModernShelf(
            title: title,
            state: shelfState,
            style: layout.cardStyle,
            size: layout.coverSize,
            retry: { model.loadRow(id) },
            open: { shelf in
                if let preview = find(shelf) {
                    navigate(.mediaDetail(TVDiscoverModel.target(preview)))
                }
            },
            header: { ModernSectionHeader(title: title, caption: caption, seeAll: seeAll) },
            itemMenu: { _ in EmptyView() }
        )
    }

    /// See all, when the catalog pages with `skip` or the row has 10+ items (as Traditional's Discover).
    private func seeAll(_ id: String) -> (() -> Void)? {
        guard let row = model.row(id), row.catalog.pagesWithSkip || (model.rows[id]?.value?.count ?? 0) >= 10 else {
            return nil
        }
        return {
            navigate(.tvCatalog(TVCatalogQuery(
                title: model.title(id),
                addonKey: row.addon.manifestURL,
                type: row.catalog.type,
                catalogID: row.catalog.id,
                genre: row.extras["genre"]
            )))
        }
    }
}
