import SwiftUI

/// A See-all grid: AniList pages of 30 under a row of filter capsules (Sort, Year, Season, Format, Genre). Long-press
/// a poster for the info page.
struct DiscoverGridView: View {
    let title: String

    @State private var query: CatalogQuery
    @State private var items: [CatalogMedia] = []
    @State private var page = 0
    @State private var hasMore = true
    @State private var loading = false
    @State private var error: String?

    static let perPage = 30
    private let client = AniListCatalogClient.shared

    init(title: String, query: CatalogQuery) {
        self.title = title
        _query = State(initialValue: query)
    }

    var body: some View {
        ScrollView {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 112), spacing: 12, alignment: .top)], spacing: 16) {
                ForEach(items) { media in
                    CatalogPosterButton(media: media)
                        .onAppear {
                            if media.id == items.last?.id {
                                Task { await loadMore() }
                            }
                        }
                }
                if loading, items.isEmpty {
                    ForEach(0 ..< 9, id: \.self) { _ in
                        SkeletonShape(cornerRadius: 8).aspectRatio(2 / 3, contentMode: .fit)
                    }
                }
            }
            .padding(.horizontal, 16)
            .padding(.top, 8)
            if loading, !items.isEmpty {
                ProgressView().padding()
            }
            if let error, items.isEmpty {
                RowFailedLine(title: title) { Task { await reload() } }
                    .padding(.top, 40)
                    .help(error)
            } else if !loading, items.isEmpty, error == nil, page > 0 {
                ContentUnavailableView(
                    "Nothing matches",
                    systemImage: "line.3.horizontal.decrease.circle",
                    description: Text("Try another filter.")
                )
                .padding(.top, 40)
            }
        }
        .safeAreaInset(edge: .top, spacing: 0) {
            DiscoverFilterBar(query: $query)
                .padding(.vertical, 8)
                .background(.bar)
        }
        .themedBackground()
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
        .catalogOpener()
        .task(id: query) { await reload() }
        .accessibilityIdentifier("discover.grid")
    }

    private func reload() async {
        items = []
        page = 0
        hasMore = true
        error = nil
        await loadMore()
    }

    private func loadMore() async {
        guard hasMore, !loading else { return }
        loading = true
        defer { loading = false }
        let request = query
        let next = page + 1
        do {
            let result = try await client.browse(request, page: next, perPage: Self.perPage)
            guard request == query else { return }
            var seen = Set(items.map(\.id))
            items += result.items.filter { seen.insert($0.id).inserted }
            page = next
            hasMore = result.hasNextPage
        } catch is CancellationError {
            return
        } catch {
            self.error = error.localizedDescription
            page = max(page, 1)
            hasMore = false
        }
    }
}

/// The grid's filter capsules. Each opens a short menu with "Any" first; a set filter fills its capsule, and the sort
/// capsule stays tinted.
struct DiscoverFilterBar: View {
    @Binding var query: CatalogQuery

    @Environment(\.palette) private var palette

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                menu(query.sort.title, filled: false, tinted: true) {
                    ForEach(CatalogSort.browsable, id: \.self) { sort in
                        pick(sort.title, selected: query.sort == sort) { query.sort = sort }
                    }
                }
                menu(query.year.map(String.init) ?? "Year", filled: query.year != nil) {
                    pick("Any", selected: query.year == nil) { query.year = nil }
                    ForEach(Self.years, id: \.self) { year in
                        pick(String(year), selected: query.year == year) { query.year = year }
                    }
                }
                menu(query.season?.title ?? "Season", filled: query.season != nil) {
                    pick("Any", selected: query.season == nil) { query.season = nil }
                    ForEach(CatalogSeason.allCases, id: \.self) { season in
                        pick(season.title, selected: query.season == season) {
                            query.season = season
                            // A season needs a year: the current one unless one is set.
                            if query.year == nil {
                                query.year = AniListQueries.season(of: Date()).1
                            }
                        }
                    }
                }
                menu(query.format?.title ?? "Format", filled: query.format != nil) {
                    pick("Any", selected: query.format == nil) { query.format = nil }
                    ForEach(CatalogFormat.allCases, id: \.self) { format in
                        pick(format.title, selected: query.format == format) { query.format = format }
                    }
                }
                menu(query.genre ?? "Genre", filled: query.genre != nil) {
                    pick("Any", selected: query.genre == nil) { query.genre = nil }
                    ForEach(AniListQueries.genres, id: \.self) { genre in
                        pick(genre, selected: query.genre == genre) { query.genre = genre }
                    }
                }
            }
            .padding(.horizontal, 16)
        }
        .accessibilityIdentifier("discover.filters")
    }

    static var years: [Int] {
        let current = Calendar.current.component(.year, from: Date())
        return Array((1970 ... current + 1).reversed())
    }

    private func pick(_ title: String, selected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            if selected {
                Label(title, systemImage: "checkmark")
            } else {
                Text(title)
            }
        }
    }

    private func menu(
        _ title: String,
        filled: Bool,
        tinted: Bool = false,
        @ViewBuilder content: () -> some View
    ) -> some View {
        Menu {
            content()
        } label: {
            HStack(spacing: 4) {
                Text(title)
                Image(systemName: "chevron.down").font(.caption2.weight(.bold))
            }
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(filled ? palette.onPrimary : (tinted ? palette.primary : Color.primary))
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
            .background(Capsule().fill(filled ? palette.primary
                    : (tinted ? palette.primary.opacity(0.14) : Color.primary.opacity(0.07))))
        }
        .menuOrder(.fixed)
    }
}
