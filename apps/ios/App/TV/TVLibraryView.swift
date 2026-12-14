import MangaData
import SwiftUI

/// The library as a 5-column poster grid under a row of filter chips, last watched first.
struct TVLibraryView: View {
    private enum Filter: Hashable {
        case all, anime, movies
        case category(Int64)
    }

    @Environment(TVModel.self) private var app
    @Environment(\.tvOpenSetup) private var openSetup
    @State private var entries: [LibraryMedia] = []
    @State private var categories: [MediaCategoryRecord] = []
    @State private var filter = Filter.all
    @State private var loaded = false

    private let columns = Array(
        repeating: GridItem(.fixed(TVTheme.posterWidth), spacing: TVTheme.cardGap, alignment: .top),
        count: TVTheme.gridColumns
    )

    private var visible: [LibraryMedia] {
        let list: [LibraryMedia] = switch filter {
        case .all: entries
        case .anime: entries.filter { $0.media.kind == .anime }
        case .movies: entries.filter { $0.media.kind != .anime }
        case let .category(id): entries.filter { $0.categoryIDs.contains(id) }
        }
        return list.sorted { max($0.lastSeen, $0.media.dateAdded) > max($1.lastSeen, $1.media.dateAdded) }
    }

    var body: some View {
        Group {
            if !loaded {
                VStack(alignment: .leading, spacing: TVTheme.space2) {
                    header
                    TVSkeletonRow()
                    TVSkeletonRow()
                }
                .padding(.top, TVTheme.safeVertical)
            } else if entries.isEmpty {
                TVEmptyState(
                    systemImage: "play.square.stack",
                    title: "Your library is empty",
                    detail: "Send it from your iPhone, or sign in to sync it.",
                    actionTitle: "Receive from iPhone"
                ) { openSetup(.receive) }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView(.vertical, showsIndicators: false) {
                    VStack(alignment: .leading, spacing: TVTheme.space2) {
                        header
                        chips
                        grid
                    }
                    .padding(.top, TVTheme.safeVertical)
                    .padding(.bottom, TVTheme.safeVertical)
                }
            }
        }
        .task { await reload() }
        .onChange(of: app.counts) { _, _ in Task { await reload() } }
    }

    private var header: some View {
        TVHeader(title: "Library", subtitle: loaded && !entries.isEmpty ? "\(visible.count) titles" : nil)
            .padding(.leading, TVTheme.contentInset)
    }

    private var chips: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: TVTheme.space2) {
                chip("All", .all)
                chip("Anime", .anime)
                chip("Movies & TV", .movies)
                ForEach(categories) { category in
                    chip(category.name, .category(category.id ?? 0))
                }
            }
            .padding(.vertical, TVTheme.space2)
        }
        .contentMargins(.leading, TVTheme.contentInset, for: .scrollContent)
        .contentMargins(.trailing, TVTheme.safeSide, for: .scrollContent)
        .scrollClipDisabled()
        .focusSection()
    }

    private func chip(_ title: String, _ value: Filter) -> some View {
        TVChip(title: title, selected: filter == value, id: "library.filter.\(title)") { filter = value }
    }

    private var grid: some View {
        LazyVGrid(columns: columns, alignment: .leading, spacing: TVTheme.space3) {
            ForEach(visible) { entry in
                let item = TVItem(entry)
                TVPosterCard(item: item, rowKey: "library.grid", actions: actions(entry))
            }
        }
        .padding(.leading, TVTheme.contentInset)
        .focusSection()
    }

    private func actions(_ entry: LibraryMedia) -> [TVCardAction] {
        [
            TVCardAction(title: "Mark watched", systemImage: "checkmark.circle") {
                Task {
                    let episodes = await (try? app.database.episodes(mediaID: entry.id)) ?? []
                    try? await app.database.setSeen(episodeIDs: episodes.compactMap(\.id), true)
                    await reload()
                }
            },
            TVCardAction(title: "Remove from library", systemImage: "trash", destructive: true) {
                Task {
                    try? await app.database.setMediaFavorite(mediaID: entry.id, false)
                    await app.refreshCounts()
                    await reload()
                }
            },
        ]
    }

    private func reload() async {
        entries = await (try? app.database.mediaLibrary()) ?? []
        categories = await (try? app.database.mediaCategories()) ?? []
        loaded = true
    }
}
