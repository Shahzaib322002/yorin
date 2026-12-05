import MediaCore
import SwiftUI

/// Search before typing, like Stremio: "Popular movies" and "Popular TV shows" (Cinemeta's popular catalogs, else the
/// first add-on catalog of that type) and "Popular anime" (AniList's trending), each a poster row with "Show all"
/// opening the paged grid. Only the scope's types show; a row with nothing to show is left out.
struct SearchPopularRows: View {
    let sections: Set<UnifiedSearch.Section>

    @Environment(AppModel.self) private var app
    @State private var movies: Row?
    @State private var shows: Row?
    @State private var anime: [CatalogMedia]?
    @State private var animeFailed = false

    /// One add-on catalog's first page; `items` nil while it loads.
    struct Row {
        let catalog: TvCatalogRow
        var items: [StremioMetaPreview]?
    }

    private static let rowLimit = 20

    var body: some View {
        // Three rows at most: a plain stack, no lazy height estimates to settle under the search field.
        VStack(alignment: .leading, spacing: 24) {
            if sections.contains(.movies), let movies {
                videoRow("Popular movies", movies)
            }
            if sections.contains(.shows), let shows {
                videoRow("Popular TV shows", shows)
            }
            if sections.contains(.anime), !animeFailed {
                animeRow
            }
        }
        .padding(.bottom, 16)
        .task {
            async let video: Void = loadVideo()
            async let anime: Void = loadAnime()
            _ = await (video, anime)
        }
        .accessibilityIdentifier("search.popular")
    }

    private func videoRow(_ title: String, _ row: Row) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            header(title, showAll: .tvCatalog(TVCatalogQuery(
                title: title,
                addonKey: row.catalog.addon.manifestURL,
                type: row.catalog.catalog.type,
                catalogID: row.catalog.catalog.id,
                genre: row.catalog.extras["genre"]
            )))
            if let items = row.items {
                TVPosterRow(items: Array(items.prefix(Self.rowLimit)))
            } else {
                PosterRowSkeleton()
            }
        }
    }

    private var animeRow: some View {
        let english = TitleAliases.shared.englishOn
        return VStack(alignment: .leading, spacing: 10) {
            header("Popular anime", showAll: .discoverGrid(
                title: "Popular anime",
                query: CatalogQuery(sort: .trending, adult: DiscoverPreferences.shared.adult)
            ))
            if let anime {
                ScrollView(.horizontal, showsIndicators: false) {
                    LazyHStack(alignment: .top, spacing: 12) {
                        ForEach(anime) { media in
                            NavigationLink(value: Route.mediaDetail(AniListTitle.target(media, english: english))) {
                                CatalogPoster(media: media)
                            }
                            .buttonStyle(.plain)
                            .frame(width: DiscoverMetrics.posterWidth)
                        }
                    }
                    .padding(.horizontal, 16)
                }
            } else {
                PosterRowSkeleton()
            }
        }
    }

    private func header(_ title: String, showAll: Route) -> some View {
        MediaSectionHeader(title: title) {
            NavigationLink(value: showAll) {
                Text("Show all").font(.subheadline.weight(.semibold))
            }
            .accessibilityLabel("Show all \(title.lowercased())")
        }
    }

    private func loadVideo() async {
        guard !sections.isDisjoint(with: [.movies, .shows]) else { return }
        let hub = app.media.stremio
        await hub.start()
        let year = Calendar.current.component(.year, from: .now)
        let refs = hub.refs
        let movieRow = sections.contains(.movies) ? TvDiscoverRows.popular(refs, type: "movie", year: year) : nil
        let showRow = sections.contains(.shows) ? TvDiscoverRows.popular(refs, type: "series", year: year) : nil
        movies = movieRow.map { Row(catalog: $0) }
        shows = showRow.map { Row(catalog: $0) }
        async let movieItems = Self.fetch(hub, movieRow)
        async let showItems = Self.fetch(hub, showRow)
        let (foundMovies, foundShows) = await (movieItems, showItems)
        // A catalog that fails or comes back empty hides its row.
        movies = Self.ready(movieRow, foundMovies)
        shows = Self.ready(showRow, foundShows)
    }

    private static func ready(_ catalog: TvCatalogRow?, _ items: [StremioMetaPreview]?) -> Row? {
        guard let catalog, let items, !items.isEmpty else { return nil }
        return Row(catalog: catalog, items: items)
    }

    private static func fetch(_ hub: StremioHub, _ row: TvCatalogRow?) async -> [StremioMetaPreview]? {
        guard let row else { return nil }
        return try? await hub.catalog(row.addon, row.catalog, extras: row.extraValues)
    }

    private func loadAnime() async {
        guard sections.contains(.anime) else { return }
        let adult = DiscoverPreferences.shared.adult
        let page = try? await AniListCatalogClient.shared.browse(
            CatalogQuery(sort: .trending, adult: adult),
            perPage: Self.rowLimit
        )
        let items = page?.items.filter { adult || !$0.isAdult } ?? []
        anime = items
        animeFailed = items.isEmpty
    }
}
