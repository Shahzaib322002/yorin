import MangaData
import MediaCore
import SwiftUI

/// Browse › Discover in Movies & TV: the rows in the user's order, then Edit Discover. Loading rows pulse, a failed
/// row is one quiet line with Retry, empty rows are left out.
struct TVDiscoverView: View {
    @Environment(AppModel.self) private var app
    @Environment(AppPreferences.self) private var preferences
    @Environment(\.navigate) private var navigate
    @State private var model = TVDiscoverModel()
    @State private var editing = false
    @State private var playback: PresentedPlayback?
    private var store = MediaModeStore.shared

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 26) {
                ForEach(model.order, id: \.self) { id in
                    row(id)
                }
                Button {
                    editing = true
                } label: {
                    Label("Edit Discover", systemImage: "slider.horizontal.3")
                        .font(.subheadline.weight(.semibold))
                }
                .frame(maxWidth: .infinity)
                .padding(.top, 4)
            }
            .padding(.top, 6)
            .padding(.bottom, 24)
        }
        .refreshable { await model.reload(app: app) }
        .task(id: store.libraryVersion) { await model.start(app: app) }
        .sheet(isPresented: $editing) {
            TVEditDiscoverSheet(model: model)
        }
        .mediaPlayback($playback)
        .accessibilityIdentifier("tvDiscover")
    }

    /// A failed hero, or one without backgrounds, disappears.
    @ViewBuilder
    private var hero: some View {
        switch model.featured {
        case let .ready(items) where !items.isEmpty: TVDiscoverHero(items: items)
        case .loading: DiscoverHeroSkeleton()
        default: EmptyView()
        }
    }

    @ViewBuilder
    private func row(_ id: String) -> some View {
        switch id {
        case TvDiscoverRows.featured:
            hero
        case TvDiscoverRows.continueWatching:
            if !ContinueWatchingStore.shared.visible(model.continueWatching).isEmpty {
                continueRow
            }
        case TvDiscoverRows.recommended:
            if !model.recommended.isEmpty {
                VStack(alignment: .leading, spacing: 10) {
                    DiscoverHeader(title: model.title(id), caption: "Trakt")
                    TVPosterRow(items: model.recommended)
                }
            }
        case TvDiscoverRows.genres:
            VStack(alignment: .leading, spacing: 10) {
                DiscoverHeader(title: model.title(id))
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
        default:
            catalogRow(id)
        }
    }

    @ViewBuilder
    private func catalogRow(_ id: String) -> some View {
        let title = model.title(id)
        switch model.rows[id] {
        case let .ready(items) where !items.isEmpty:
            VStack(alignment: .leading, spacing: 10) {
                DiscoverHeader(title: title, caption: model.caption(id), seeAll: seeAll(id, count: items.count))
                TVPosterRow(items: items)
            }
        case .loading:
            VStack(alignment: .leading, spacing: 10) {
                DiscoverHeader(title: title, caption: model.caption(id))
                PosterRowSkeleton()
            }
        case .failed:
            RowFailedLine(title: title) { model.loadRow(id) }
        default:
            EmptyView()
        }
    }

    /// See all, when the catalog pages with `skip` or the row has 10+ items.
    private func seeAll(_ id: String, count: Int) -> (() -> Void)? {
        guard let row = model.row(id), row.catalog.pagesWithSkip || count >= 10 else { return nil }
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

    private var continueRow: some View {
        VStack(alignment: .leading, spacing: 10) {
            DiscoverHeader(title: model.title(TvDiscoverRows.continueWatching))
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(alignment: .top, spacing: 14) {
                    ForEach(ContinueWatchingStore.shared.visible(model.continueWatching)) { item in
                        Button {
                            Task {
                                do {
                                    try await CardPlay.resume(
                                        item, app: app, incognito: preferences.incognitoMode, navigate: navigate
                                    ) { playback = $0 }
                                } catch {
                                    navigate(.mediaDetail(item.target))
                                }
                            }
                        } label: {
                            ContinueWatchingCard(item: item)
                        }
                        .buttonStyle(.plain)
                        .continueWatchingRemovable(item)
                        .contextMenu {
                            Button("Details", systemImage: "info.circle") { navigate(.mediaDetail(item.target)) }
                            ContinueWatchingRemoveButton(item: item)
                        }
                    }
                }
                .padding(.horizontal, 16)
            }
        }
    }
}

/// A horizontal row of add-on posters (118 wide) with `2010 · ★ 8.8` under each.
struct TVPosterRow: View {
    let items: [StremioMetaPreview]

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            LazyHStack(alignment: .top, spacing: 12) {
                ForEach(items, id: \.ref) { item in
                    TVPosterButton(item: item).frame(width: DiscoverMetrics.posterWidth)
                }
            }
            .padding(.horizontal, 16)
        }
    }
}

struct TVPosterButton: View {
    let item: StremioMetaPreview

    var body: some View {
        NavigationLink(value: Route.mediaDetail(TVDiscoverModel.target(item))) {
            MediaPosterCell(title: item.name, coverURL: item.poster, subtitle: TVDiscoverModel.caption(item))
        }
        .buttonStyle(.plain)
    }
}

/// Genre capsules; a tap opens that catalog's grid filtered by the genre.
struct TVGenreChips: View {
    let genres: [String]
    let pick: (String) -> Void

    @Environment(\.palette) private var palette

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(genres, id: \.self) { genre in
                    Button {
                        Haptics.play(.selection)
                        pick(genre)
                    } label: {
                        Text(genre)
                            .font(.subheadline.weight(.medium))
                            .padding(.horizontal, 14)
                            .padding(.vertical, 8)
                            .background(.primary.opacity(0.07), in: Capsule())
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 16)
        }
    }
}

/// The hero: up to six top rated movies with a background, 16:10 cards with the neighbours peeking. Facts line (two
/// genres · year), a white Watch capsule (opens the page) and a round + (adds to the library). A tap on the card
/// opens the page.
struct TVDiscoverHero: View {
    let items: [StremioMetaPreview]

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var current: String?
    @State private var dragging = false

    var body: some View {
        VStack(spacing: 10) {
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(spacing: 10) {
                    ForEach(items, id: \.id) { item in
                        TVHeroCard(item: item)
                            .containerRelativeFrame(.horizontal)
                            .id(item.id)
                    }
                }
                .scrollTargetLayout()
            }
            .contentMargins(.horizontal, 16, for: .scrollContent)
            .scrollTargetBehavior(.viewAligned)
            .scrollPosition(id: $current)
            .simultaneousGesture(DragGesture().onChanged { _ in dragging = true }.onEnded { _ in dragging = false })
            let index = items.firstIndex { $0.id == current } ?? 0
            HStack(spacing: 6) {
                ForEach(items.indices, id: \.self) { dot in
                    Circle()
                        .fill(dot == index ? Color.primary.opacity(0.75) : Color.primary.opacity(0.2))
                        .frame(width: 6, height: 6)
                }
            }
            .animation(.snappy, value: index)
            .accessibilityHidden(true)
        }
        .task(id: items.map(\.id)) {
            guard items.count > 1 else { return }
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(7))
                guard !Task.isCancelled, !dragging else { continue }
                let index = items.firstIndex { $0.id == current } ?? 0
                let next = items[(index + 1) % items.count].id
                if reduceMotion {
                    current = next
                } else {
                    withAnimation(.smooth(duration: 0.5)) { current = next }
                }
            }
        }
    }
}

private struct TVHeroCard: View {
    let item: StremioMetaPreview

    @Environment(AppModel.self) private var app
    @Environment(\.navigate) private var navigate
    @State private var image: UIImage?

    var body: some View {
        Button {
            navigate(.mediaDetail(TVDiscoverModel.target(item)))
        } label: {
            MediaPlaceholder(seed: item.name, systemImage: "")
                .aspectRatio(16 / 10, contentMode: .fit)
                .overlay {
                    if let image {
                        Image(uiImage: image).resizable().scaledToFill()
                    }
                }
                .overlay {
                    LinearGradient(
                        stops: [
                            .init(color: .clear, location: 0.25),
                            .init(color: .black.opacity(0.45), location: 0.6),
                            .init(color: .black.opacity(0.85), location: 1),
                        ],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                }
                .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
        }
        .buttonStyle(.plain)
        .overlay(alignment: .bottomLeading) { details }
        .task(id: item.background) { image = await MediaImages.load(item.background) }
        .accessibilityElement(children: .contain)
    }

    private var details: some View {
        VStack(alignment: .leading, spacing: 6) {
            let facts = (item.genres.prefix(2) + [item.year.map(String.init)].compactMap(\.self))
                .joined(separator: " · ")
            if !facts.isEmpty {
                Text(facts).font(.footnote.weight(.medium)).foregroundStyle(.white.opacity(0.8))
            }
            Text(item.name)
                .font(.title2.weight(.bold))
                .foregroundStyle(.white)
                .lineLimit(2)
            HStack(spacing: 10) {
                Button {
                    navigate(.mediaDetail(TVDiscoverModel.target(item)))
                } label: {
                    Label("Watch", systemImage: "play.fill")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.black)
                        .padding(.horizontal, 18)
                        .padding(.vertical, 10)
                        .background(Capsule().fill(.white))
                }
                Button {
                    Task {
                        let added = await TVDiscoverModel.addToLibrary(item, database: app.database)
                        Haptics.play(added ? .success : .failure)
                        app.mediaTracking.toasts.show(
                            added ? "Added \(item.name) to your library" : "Couldn't add \(item.name)",
                            style: added ? .success : .failure
                        )
                    }
                } label: {
                    Image(systemName: "plus")
                        .font(.body.weight(.semibold))
                        .foregroundStyle(.white)
                        .frame(width: 40, height: 40)
                        .glassBackground(.ultraThinMaterial, solid: .black.opacity(0.5), in: Circle())
                        .overlay(Circle().strokeBorder(.white.opacity(0.35), lineWidth: 1))
                }
                .accessibilityLabel("Add to library")
            }
            .buttonStyle(.plain)
            .padding(.top, 4)
        }
        .padding(16)
    }
}

/// Edit Discover for Movies & TV: the Anime sheet's list with its own storage.
struct TVEditDiscoverSheet: View {
    let model: TVDiscoverModel

    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            let preferences = model.preferences
            List {
                Section {
                    ForEach(model.available, id: \.self) { id in
                        Toggle(isOn: Binding {
                            !preferences.hidden.contains(id)
                        } set: { _ in
                            preferences.toggle(id)
                        }) {
                            Text(model.editTitle(id))
                        }
                    }
                    .onMove { source, destination in
                        var ids = model.available
                        ids.move(fromOffsets: source, toOffset: destination)
                        preferences.order = ids
                    }
                } footer: {
                    Text("Drag to reorder. Hidden rows stay off until you switch them back on.")
                }
                .themedRows()
            }
            .listStyle(.insetGrouped)
            .environment(\.editMode, .constant(.active))
            .themedBackground()
            .navigationTitle("Edit Discover")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("Reset") { preferences.resetLayout() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
        .presentationDetents([.medium, .large])
        .formSheetSizing()
    }
}

/// See all for an add-on catalog: an adaptive 112 grid paged with `skip`, capsules for the type (when the add-on
/// has the same catalog for the other type) and the genre (when the catalog has genre options). Bulk download
/// lives here too, for every add-on's catalogs: Select mode ticks tiles, the download menu takes the first N,
/// and a long press downloads one title (every episode of a series or pack).
struct TVCatalogGridView: View {
    @Environment(AppModel.self) private var app
    @State private var query: TVCatalogQuery
    @State private var items: [StremioMetaPreview] = []
    @State private var loading = false
    @State private var exhausted = false
    @State private var failed: String?
    /// The search field's text. Only a submitted value reaches `query.search` (see below), so typing never
    /// fires a request per keystroke.
    @State private var searchText = ""
    /// Bulk download: ticking tiles instead of opening them, and the batch being checked/confirmed.
    @State private var selecting = false
    @State private var selected: Set<StremioRef> = []
    @State private var bulk = CatalogBulkDownloader()
    @State private var bulkPresented = false

    init(query: TVCatalogQuery) {
        _query = State(initialValue: query)
    }

    private var addon: StremioAddonRef? {
        app.media.stremio.refs.first { $0.manifestURL == query.addonKey }
    }

    private var catalog: StremioCatalog? {
        addon?.manifest.catalogs.first { $0.type == query.type && $0.id == query.catalogID }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                filters
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 112), spacing: 12, alignment: .top)], spacing: 16) {
                    ForEach(items, id: \.ref) { item in
                        tile(item)
                            .onAppear {
                                // Prefetch while the user is near the end instead of waiting for the exact last
                                // cell. This is more reliable with LazyVGrid's appearance batching on iOS.
                                if let index = items.firstIndex(where: { $0.ref == item.ref }),
                                   index >= max(0, items.count - 8) {
                                    Task { await loadMore() }
                                }
                            }
                    }
                }
                .padding(.horizontal, 16)
                if loading {
                    ProgressView().frame(maxWidth: .infinity).padding()
                } else if let failed {
                    RowFailedLine(title: items.isEmpty ? failed : "more results (\(failed))") {
                        Task {
                            if items.isEmpty {
                                await reload()
                            } else {
                                await loadMore()
                            }
                        }
                    }
                }
            }
            .padding(.vertical, 10)
        }
        .themedBackground()
        .navigationTitle(query.title)
        .navigationBarTitleDisplayMode(.inline)
        .task(id: query) { await reload() }
        // Per-catalog search: only catalogs with a `search` extra get the field (the modifier below gates it).
        // Submitted (not per keystroke) so a slow add-on is hit once per search; clearing the field drops back
        // to the plain catalog. The query change reloads via `.task(id: query)` above.
        .modifier(CatalogSearchable(enabled: catalog?.supportsSearch == true, text: $searchText))
        .onSubmit(of: .search) {
            let text = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
            query.search = text.isEmpty ? nil : text
        }
        .onChange(of: searchText) { _, new in
            if new.isEmpty, query.search != nil {
                query.search = nil
            }
        }
        // A new catalog view (type, genre, sort, search) starts unticked.
        .onChange(of: query) { _, _ in
            selecting = false
            selected = []
        }
        .toolbar {
            ToolbarItemGroup(placement: .topBarTrailing) {
                if selecting {
                    Button("Done") {
                        selecting = false
                        selected = []
                    }
                } else if !items.isEmpty {
                    Menu {
                        Button("First 10", systemImage: "arrow.down.circle") { downloadFirst(10) }
                        Button("First 25", systemImage: "arrow.down.circle") { downloadFirst(25) }
                        Button("First 50", systemImage: "arrow.down.circle") { downloadFirst(50) }
                        Button("All \(items.count) loaded", systemImage: "arrow.down.circle") {
                            startBulk(items)
                        }
                    } label: {
                        Image(systemName: "arrow.down.circle")
                    }
                    .accessibilityLabel("Bulk download")
                    Button("Select") { selecting = true }
                }
            }
        }
        .safeAreaInset(edge: .bottom) {
            if selecting {
                selectionBar
            }
        }
        .sheet(isPresented: $bulkPresented, onDismiss: {
            if case .queued = bulk.phase {
                selecting = false
                selected = []
            }
            bulk.cancel()
        }) {
            CatalogBulkDownloadSheet(downloader: bulk)
        }
    }

    /// One grid tile: opens the title, or ticks it in Select mode. A long press downloads the title (every
    /// episode of a series or pack) or starts selecting with it ticked.
    @ViewBuilder
    private func tile(_ item: StremioMetaPreview) -> some View {
        if selecting {
            Button {
                if selected.contains(item.ref) {
                    selected.remove(item.ref)
                } else {
                    selected.insert(item.ref)
                }
                Haptics.play(.selection)
            } label: {
                MediaPosterCell(
                    title: item.name,
                    coverURL: item.poster,
                    subtitle: TVDiscoverModel.caption(item)
                )
                .overlay(alignment: .topTrailing) {
                    Image(systemName: selected.contains(item.ref) ? "checkmark.circle.fill" : "circle")
                        .font(.title3)
                        .foregroundStyle(selected.contains(item.ref) ? Color.accentColor : Color.secondary)
                        .background(Circle().fill(Color(uiColor: .systemBackground)).padding(3))
                        .padding(6)
                }
                .opacity(selected.contains(item.ref) ? 1 : 0.75)
            }
            .buttonStyle(.plain)
        } else {
            TVPosterButton(item: item)
                .contextMenu {
                    Button(
                        item.type == "movie" ? "Download" : "Download all episodes",
                        systemImage: "arrow.down.circle"
                    ) {
                        startBulk([item])
                    }
                    Button("Select", systemImage: "checkmark.circle") {
                        selecting = true
                        selected = [item.ref]
                    }
                }
        }
    }

    /// Select mode's bar: Done, the count, Select all/none and Download selected.
    private var selectionBar: some View {
        HStack(spacing: 12) {
            Button("Done") {
                selecting = false
                selected = []
            }
            .font(.headline)
            Text("\(selected.count) selected")
                .font(.subheadline.weight(.semibold).monospacedDigit())
            Spacer()
            Button(selected.count == items.count ? "Select none" : "Select all") {
                selected = selected.count == items.count ? [] : Set(items.map(\.ref))
            }
            Button {
                startBulk(items.filter { selected.contains($0.ref) })
            } label: {
                Label("Download", systemImage: "arrow.down.circle.fill")
                    .font(.headline)
            }
            .disabled(selected.isEmpty)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .background(.bar)
    }

    private var batchTitle: String {
        if let search = query.search, !search.isEmpty {
            return "\(query.title) · \(search)"
        }
        return query.title
    }

    private func startBulk(_ previews: [StremioMetaPreview]) {
        guard !previews.isEmpty else { return }
        bulk.start(previews: previews, batchTitle: batchTitle, app: app)
        bulkPresented = true
    }

    /// Downloads the first `count` of the current view, loading more pages first when needed. Search, genre
    /// and sort are already in the query, so "first 50" means the first 50 of what is on screen.
    private func downloadFirst(_ count: Int) {
        let wantedQuery = query
        Task {
            while items.count < count, !exhausted, query == wantedQuery {
                let before = items.count
                await loadMore()
                if items.count == before {
                    break
                }
            }
            guard query == wantedQuery else { return }
            startBulk(Array(items.prefix(count)))
        }
    }

    @ViewBuilder
    private var filters: some View {
        if let addon, let catalog {
            let sibling = TvDiscoverRows.sibling(addon, of: catalog)
            let genres = catalog.genreOptions
            let sorts = catalog.sortOptions
            if sibling != nil || !genres.isEmpty || !sorts.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        if let sibling {
                            capsule(TVDiscoverModel.typeName(catalog.type), selected: true) {}
                            capsule(TVDiscoverModel.typeName(sibling.type), selected: false) {
                                query.type = sibling.type
                                if !sibling.genreOptions.contains(query.genre ?? "") {
                                    query.genre = nil
                                }
                                if !sibling.sortOptions.contains(query.sort ?? "") {
                                    query.sort = nil
                                }
                            }
                        }
                        if !genres.isEmpty {
                            Menu {
                                if !catalog.genreRequired {
                                    Button("Any") { query.genre = nil }
                                }
                                ForEach(genres, id: \.self) { genre in
                                    Button(genre) { query.genre = genre }
                                }
                            } label: {
                                Label(query.genre ?? "Any genre", systemImage: "chevron.down")
                                    .labelStyle(.titleAndIcon)
                                    .font(.subheadline.weight(.medium))
                                    .padding(.horizontal, 14)
                                    .padding(.vertical, 8)
                                    .background(.primary.opacity(0.07), in: Capsule())
                            }
                            .buttonStyle(.plain)
                        }
                        if !sorts.isEmpty {
                            // Sort is sent with searches too; add-ons that do not support search sorting may ignore
                            // it, while add-ons with native search-sort support can apply it server-side.
                            Menu {
                                ForEach(sorts, id: \.self) { option in
                                    Button(option) { query.sort = option }
                                }
                            } label: {
                                Label(query.sort ?? sorts.first ?? "Sort", systemImage: "chevron.down")
                                    .labelStyle(.titleAndIcon)
                                    .font(.subheadline.weight(.medium))
                                    .padding(.horizontal, 14)
                                    .padding(.vertical, 8)
                                    .background(.primary.opacity(0.07), in: Capsule())
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.horizontal, 16)
                }
            }
        }
    }

    private func capsule(_ title: String, selected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.subheadline.weight(.medium))
                .foregroundStyle(selected ? Color(uiColor: .systemBackground) : .primary)
                .padding(.horizontal, 14)
                .padding(.vertical, 8)
                .background(selected ? AnyShapeStyle(.primary) : AnyShapeStyle(.primary.opacity(0.07)), in: Capsule())
        }
        .buttonStyle(.plain)
    }

    private func reload() async {
        items = []
        exhausted = false
        failed = nil
        await loadMore()
    }

    private func loadMore() async {
        guard !loading, !exhausted, let addon, let catalog else { return }
        loading = true
        failed = nil
        defer { loading = false }
        var extras: [StremioExtraValue] = []
        if let genre = query.genre {
            extras.append((name: "genre", value: genre))
        }
        if let search = query.search, !search.isEmpty {
            extras.append((name: "search", value: search))
        }
        if let sort = query.sort {
            extras.append((name: "sort", value: sort))
        }
        if !items.isEmpty {
            guard catalog.pagesWithSkip else {
                exhausted = true
                return
            }
            extras.append((name: "skip", value: String(items.count)))
        }
        do {
            let page = try await app.media.stremio.catalog(addon, catalog, extras: extras)
            let known = Set(items.map(\.ref))
            let fresh = page.filter { !known.contains($0.ref) }
            items += fresh
            exhausted = fresh.isEmpty || !catalog.pagesWithSkip
        } catch {
            failed = error.localizedDescription
        }
    }
}

/// `.searchable` only when the catalog declares a `search` extra: a field on a catalog without one would submit a
/// `search=` the add-on never promised to answer. Used by `TVCatalogGridView`.
private struct CatalogSearchable: ViewModifier {
    var enabled: Bool
    @Binding var text: String

    func body(content: Content) -> some View {
        if enabled {
            content.searchable(text: $text, placement: .navigationBarDrawer(displayMode: .always), prompt: "Search this catalog")
        } else {
            content
        }
    }
}
