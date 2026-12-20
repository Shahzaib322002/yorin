import MediaCore
import SwiftUI

/// Browsing one installed add-on, like opening a manga source: a shelf per catalog, and search when the add-on has a
/// searching catalog. A title opens the same show page as the Movies & TV catalogs. The gear opens its settings.
struct StremioAddonBrowseView: View {
    let key: String

    @Environment(AppModel.self) private var app
    @Environment(\.navigate) private var navigate
    @Environment(\.palette) private var palette
    @State private var rows: [String: Loadable<[StremioMetaPreview]>] = [:]
    @State private var text = ""
    @State private var submitted = ""
    @State private var results: Loadable<[StremioMetaPreview]> = .loading

    private var addon: InstalledStremioAddon? {
        app.media.stremio.addons.first { $0.key == key }
    }

    var body: some View {
        Group {
            if let addon {
                content(addon)
            } else {
                ContentUnavailableView("Add-on removed", systemImage: "puzzlepiece.extension")
            }
        }
        .themedBackground()
        .navigationTitle(addon?.name ?? "Add-on")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .principal) {
                if let addon {
                    HStack(spacing: 8) {
                        StremioAddonLogo(
                            url: app.yorinServer.iconURL(forAddon: addon.key) ?? addon.manifest.logo, size: 24
                        )
                        Text(addon.name).font(.headline).lineLimit(1)
                    }
                }
            }
            ToolbarItem(placement: .topBarTrailing) {
                Button("Add-on settings", systemImage: "info.circle") {
                    navigate(.stremioAddon(key: key))
                }
            }
        }
    }

    // MARK: Catalogs

    /// A catalog with its extras filled in when it needs none the reader must type: the first genre for a required one.
    private struct Shelf: Identifiable {
        let catalog: StremioCatalog
        let extras: [StremioExtraValue]
        var id: String {
            catalog.key
        }
    }

    private func shelves(_ addon: InstalledStremioAddon) -> [Shelf] {
        addon.manifest.catalogs.compactMap { catalog in
            let required = catalog.required()
            if required.isEmpty {
                return Shelf(catalog: catalog, extras: [])
            }
            guard required.count == 1, let genre = required.first, genre.name == "genre",
                  let first = genre.options.first else { return nil }
            return Shelf(catalog: catalog, extras: [(name: "genre", value: first)])
        }
    }

    private func searchCatalogs(_ addon: InstalledStremioAddon) -> [StremioCatalog] {
        addon.manifest.catalogs.filter(\.supportsSearch)
    }

    private func content(_ addon: InstalledStremioAddon) -> some View {
        let list = shelves(addon)
        let searchable = !searchCatalogs(addon).isEmpty
        return ScrollView {
            if searchable, !submitted.isEmpty {
                searchResults(addon)
            } else {
                LazyVStack(alignment: .leading, spacing: ModernMetrics.sectionSpacing) {
                    ForEach(list) { shelf in
                        ModernShelf(
                            title: shelf.catalog.name,
                            state: shelfState(shelf),
                            style: .coverTitle,
                            size: .regular,
                            emptyText: "Nothing here yet.",
                            retry: { Task { await load(shelf, addon) } },
                            open: { item in open(item, in: shelf) },
                            header: {
                                ModernSectionHeader(title: shelf.catalog.name, caption: shelf.catalog.type.capitalized)
                            },
                            itemMenu: { _ in EmptyView() }
                        )
                        .task(id: shelf.id) { await load(shelf, addon) }
                    }
                }
                .padding(.vertical, 12)
            }
        }
        .modifier(AddonSearch(enabled: searchable, text: $text, submitted: $submitted, name: addon.name))
        .onChange(of: submitted) { _, query in
            if !query.isEmpty {
                Task { await search(query, addon) }
            }
        }
    }

    private func shelfState(_ shelf: Shelf) -> Loadable<[ShelfItem]> {
        switch rows[shelf.id] ?? .loading {
        case .loading: .loading
        case let .failed(message): .failed(message)
        case let .ready(list): .ready(list.map(shelfItem))
        }
    }

    private func shelfItem(_ preview: StremioMetaPreview) -> ShelfItem {
        ShelfItem(
            id: "\(preview.type)/\(preview.id)",
            title: preview.name,
            subtitle: TVDiscoverModel.caption(preview),
            cover: preview.poster,
            art: preview.background
        )
    }

    private func open(_ item: ShelfItem, in shelf: Shelf) {
        if let preview = rows[shelf.id]?.value?.first(where: { item.id == "\($0.type)/\($0.id)" }) {
            navigate(.mediaDetail(TVDiscoverModel.target(preview)))
        }
    }

    private func load(_ shelf: Shelf, _ addon: InstalledStremioAddon) async {
        rows[shelf.id] = .loading
        do {
            let items = try await app.media.stremio.catalog(addon.ref, shelf.catalog, extras: shelf.extras)
            rows[shelf.id] = .ready(items)
        } catch {
            rows[shelf.id] = .failed(error.localizedDescription)
        }
    }

    // MARK: Search

    @ViewBuilder
    private func searchResults(_ addon: InstalledStremioAddon) -> some View {
        switch results {
        case .loading:
            LazyVGrid(columns: Self.columns, spacing: 16) {
                ForEach(0 ..< 9, id: \.self) { _ in
                    SkeletonShape(cornerRadius: 8).aspectRatio(2 / 3, contentMode: .fit)
                }
            }
            .padding(16)
        case let .failed(message):
            ContentUnavailableView {
                Label("Couldn't search", systemImage: "exclamationmark.triangle")
            } description: {
                Text(message)
            } actions: {
                Button("Try again") { Task { await search(submitted, addon) } }
            }
            .padding(.top, 40)
        case let .ready(items) where items.isEmpty:
            ContentUnavailableView.search(text: submitted).padding(.top, 40)
        case let .ready(items):
            LazyVGrid(columns: Self.columns, spacing: 16) {
                ForEach(items, id: \.self) { preview in
                    Button {
                        navigate(.mediaDetail(TVDiscoverModel.target(preview)))
                    } label: {
                        MediaPosterCell(
                            title: preview.name,
                            coverURL: preview.poster,
                            subtitle: TVDiscoverModel.caption(preview)
                        )
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(16)
        }
    }

    private static let columns = [GridItem(.adaptive(minimum: 112), spacing: 12, alignment: .top)]

    private func search(_ query: String, _ addon: InstalledStremioAddon) async {
        results = .loading
        var seen = Set<String>()
        var items: [StremioMetaPreview] = []
        var failure: Error?
        var answered = false
        for catalog in searchCatalogs(addon) {
            do {
                let list = try await app.media.stremio.catalog(
                    addon.ref,
                    catalog,
                    extras: [(name: "search", value: query)]
                )
                answered = true
                for item in list where seen.insert("\(item.type):\(item.id)").inserted {
                    items.append(item)
                }
            } catch {
                failure = error
            }
        }
        guard query == submitted else { return }
        if !answered, let failure {
            results = .failed(failure.localizedDescription)
        } else {
            results = .ready(items)
        }
    }
}

/// `.searchable` only when the add-on has a catalog that searches.
private struct AddonSearch: ViewModifier {
    let enabled: Bool
    @Binding var text: String
    @Binding var submitted: String
    let name: String

    func body(content: Content) -> some View {
        if enabled {
            content
                .searchable(text: $text, prompt: "Search \(name)")
                .onSubmit(of: .search) { submitted = text.trimmingCharacters(in: .whitespacesAndNewlines) }
                .onChange(of: text) { _, value in
                    if value.isEmpty {
                        submitted = ""
                    }
                }
        } else {
            content
        }
    }
}
