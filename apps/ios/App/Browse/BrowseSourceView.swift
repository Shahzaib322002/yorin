import ExtensionRuntime
import MangaCore
import SwiftUI

/// J2K's browse-source screen: a source's popular, latest or search results in a grid or
/// list, loaded as you scroll, with search, filters, settings and "Open in WebView".
struct BrowseSourceView: View {
    let sourceID: Int64

    @Environment(AppModel.self) private var app
    @Environment(AppPreferences.self) private var preferences
    @Environment(\.navigate) private var navigate
    @Environment(\.palette) private var palette
    @State private var model: BrowseSourceModel
    @State private var query = ""
    @State private var showingFilters = false
    @State private var webPage: WebPage?
    @State private var duplicates = DuplicateCheck()
    @State private var importing = false

    init(sourceID: Int64, listing: BrowseSourceModel.Listing) {
        self.sourceID = sourceID
        _model = State(initialValue: BrowseSourceModel(sourceID: sourceID, listing: listing))
    }

    private var source: (any Source)? {
        app.catalog(id: sourceID)
    }

    var body: some View {
        ScrollView {
            if preferences.browseAsList {
                LazyVStack(spacing: 0) {
                    ForEach(model.items) { item in
                        link(item) {
                            MangaListRow(
                                title: item.manga.title,
                                coverURL: item.manga.coverURL,
                                referer: referer,
                                badges: CoverBadges(inLibrary: item.manga.favorite)
                            )
                            .padding(.horizontal)
                            .padding(.vertical, 6)
                        }
                        .onAppear { loadMoreIfNeeded(item) }
                    }
                }
            } else {
                LazyVGrid(columns: gridColumns(size: preferences.gridSize), spacing: 12) {
                    ForEach(model.items) { item in
                        link(item) {
                            MangaGridCell(
                                title: item.manga.title,
                                coverURL: item.manga.coverURL,
                                referer: referer,
                                badges: CoverBadges(inLibrary: item.manga.favorite),
                                dimmed: item.manga.favorite
                            )
                        }
                        .onAppear { loadMoreIfNeeded(item) }
                    }
                }
                .padding(.horizontal, 10)
            }
            footer
        }
        .themedBackground()
        .navigationTitle(model.listingName ?? source?.displayName ?? "Source")
        .navigationBarTitleDisplayMode(.inline)
        .searchable(text: $query, prompt: "Search \(source?.name ?? "")")
        .searchHistorySuggestions(text: query, preferences: preferences)
        .onSubmit(of: .search) {
            preferences.recordSearch(query)
            Task { await model.show(query.isEmpty ? .popular : .search(query), app: app) }
        }
        .webViewSheet(page: $webPage) {
            // Cookies and the User-Agent are handed over by now; retry what failed.
            if model.error != nil || model.items.isEmpty {
                await model.reload(app: app)
            }
        }
        .toolbar { toolbar }
        .duplicateDialog(duplicates) { _ in Task { await model.refreshLibraryState(app: app) } }
        .localImporter(isPresented: $importing) { _ in Task { await model.reload(app: app) } }
        .sheet(isPresented: $showingFilters) {
            FilterSheet(filters: $model.filters, reset: model.resetFilters) {
                showingFilters = false
                Task { await model.show(.search(query), app: app) }
            }
            .presentationDetents([.medium, .large]).formSheetSizing()
        }
        .refreshable {
            Haptics.play(.press)
            await model.reload(app: app)
        }
        .task {
            if case let .search(text) = model.listing {
                query = text
            }
            preferences.lastUsedSource = sourceID
            if model.items.isEmpty {
                // After a failure, retrying is the user's call (Retry, or closing the WebView),
                // not a side effect of coming back to this screen.
                if model.error == nil {
                    await model.reloadIfEmpty(app: app)
                }
            } else {
                await model.refreshLibraryState(app: app)
            }
            await model.loadFilters(app: app)
            await model.loadListings(app: app)
        }
    }

    private var referer: String? {
        app.referer(sourceID: sourceID)
    }

    private func link(_ item: BrowseItem, @ViewBuilder label: () -> some View) -> some View {
        NavigationLink(value: Route.manga(id: item.id)) { label() }
            .buttonStyle(.plain)
            .contextMenu {
                Button(
                    item.manga.favorite ? "Remove from library" : "Add to library",
                    systemImage: item.manga.favorite ? "heart.slash" : "heart"
                ) {
                    toggleFavorite(item)
                }
            }
            .accessibilityAction(named: item.manga.favorite ? "Remove from library" : "Add to library") {
                toggleFavorite(item)
            }
    }

    /// Adding checks the library for the same title first, as the details page does.
    private func toggleFavorite(_ item: BrowseItem) {
        Task {
            guard !item.manga.favorite else {
                await model.toggleFavorite(item, app: app)
                return
            }
            await duplicates.run(item.manga, app: app, preferences: preferences) {
                Task { await model.toggleFavorite(item, app: app) }
            }
        }
    }

    private func loadMoreIfNeeded(_ item: BrowseItem) {
        // Start the next page a few items before the end, as J2K's endless scroll does.
        guard let index = model.items.firstIndex(of: item), index >= model.items.count - 6 else { return }
        Task { await model.loadNextPage(app: app) }
    }

    @ViewBuilder
    private var footer: some View {
        if model.loading {
            ProgressView().padding(24)
        } else if let error = model.error {
            VStack(spacing: 12) {
                Text(error).font(.footnote).foregroundStyle(.secondary).multilineTextAlignment(.center)
                HStack {
                    Button("Retry") { Task { await model.reload(app: app) } }
                        .buttonStyle(.bordered)
                    if let url = model.challengeURL ?? referer.flatMap(URL.init(string:)) {
                        Button("Open in WebView") { webPage = WebPage(url: url) }
                            .buttonStyle(.bordered)
                    }
                }
            }
            .padding(24)
        } else if model.items.isEmpty, !model.hasNextPage, sourceID == LocalSource.sourceID {
            ContentUnavailableView {
                Label("No local manga", systemImage: "folder")
            } description: {
                Text("Import CBZ or ZIP files, or folders of images, from the Files app.")
            } actions: {
                Button("Import from Files") { importing = true }.buttonStyle(.borderedProminent)
            }
            .padding(.top, 60)
        } else if model.items.isEmpty, !model.hasNextPage {
            ContentUnavailableView("No results found", systemImage: "magnifyingglass").padding(.top, 60)
        }
    }

    @ToolbarContentBuilder
    private var toolbar: some ToolbarContent {
        ToolbarItemGroup(placement: .topBarTrailing) {
            if sourceID == LocalSource.sourceID {
                Button { importing = true } label: {
                    Image(systemName: "square.and.arrow.down")
                }
                .accessibilityLabel("Import from Files")
            }
            Button {
                showingFilters = true
            } label: {
                Image(systemName: "line.3.horizontal.decrease.circle")
            }
            .accessibilityLabel("Filter")
            .disabled(model.defaultFilters.isEmpty)

            Menu {
                Picker("Display", selection: Binding(
                    get: { preferences.browseAsList },
                    set: { preferences.browseAsList = $0 }
                )) {
                    Label("Grid", systemImage: "square.grid.2x2").tag(false)
                    Label("List", systemImage: "list.bullet").tag(true)
                }
                if source?.supportsLatest == true {
                    Button("Popular", systemImage: "flame") { Task { await model.show(.popular, app: app) } }
                    Button("Latest", systemImage: "clock") { Task { await model.show(.latest, app: app) } }
                }
                if !model.listings.isEmpty {
                    Section("Listings") {
                        ForEach(model.listings, id: \.id) { listing in
                            Button(listing.name, systemImage: "list.bullet") {
                                Task { await model.show(.listing(listing.id), app: app) }
                            }
                        }
                    }
                }
                if let url = referer.flatMap(URL.init(string:)) {
                    Button("Open in WebView", systemImage: "globe") { webPage = WebPage(url: url) }
                }
                if source is ConfigurableSource {
                    Button("Settings", systemImage: "gearshape") { navigate(.sourceSettings(id: sourceID)) }
                }
            } label: {
                Image(systemName: "ellipsis.circle")
            }
        }
    }
}

extension BrowseSourceModel {
    func reloadIfEmpty(app: AppModel) async {
        if items.isEmpty {
            await reload(app: app)
        }
    }
}
