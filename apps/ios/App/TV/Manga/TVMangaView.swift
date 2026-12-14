import MangaData
import SwiftUI

/// The Manga section, like Android TV's "Your manga": Continue reading, then the library as a poster grid, and a
/// button to browse the installed sources. It follows the database, so a chapter read in the reader shows here.
struct TVMangaView: View {
    @Environment(TVModel.self) private var app
    @Environment(\.tvOpen) private var open
    @State private var library: [LibraryManga] = []
    @State private var history: [HistoryEntry] = []
    @State private var loaded = false

    private let columns = Array(
        repeating: GridItem(.fixed(TVTheme.posterWidth), spacing: TVTheme.cardGap, alignment: .top),
        count: TVTheme.gridColumns
    )

    var body: some View {
        Group {
            if !loaded {
                VStack(alignment: .leading, spacing: TVTheme.space2) {
                    header
                    TVSkeletonRow()
                    TVSkeletonRow()
                }
                .padding(.top, TVTheme.safeVertical)
            } else if library.isEmpty, history.isEmpty {
                TVEmptyState(
                    systemImage: "books.vertical",
                    title: "No manga yet",
                    detail: app.manga.sources.isEmpty
                        ? "Add a source, then browse it and add titles to your library. A library synced from your "
                        + "iPhone shows up here too."
                        : "Browse a source and add titles to your library.",
                    actionTitle: app.manga.sources.isEmpty ? "Add manga sources" : "Browse sources"
                ) { open(TVItem.mangaRoute(.mangaSources)) }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView(.vertical, showsIndicators: false) {
                    VStack(alignment: .leading, spacing: TVTheme.space2) {
                        header
                        if !history.isEmpty {
                            TVRow(
                                key: "manga.continue",
                                title: "Continue reading",
                                items: history.map { TVItem($0, referer: referer($0.manga.source)) }
                            )
                        }
                        grid
                    }
                    .padding(.top, TVTheme.safeVertical)
                    .padding(.bottom, TVTheme.safeVertical)
                }
            }
        }
        .task { await observe() }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: TVTheme.space2) {
            TVHeader(title: "Manga", subtitle: loaded && !library.isEmpty ? "\(library.count) in your library" : nil)
            Button { open(TVItem.mangaRoute(.mangaSources)) } label: {
                Label("Browse sources", systemImage: "square.grid.2x2").font(TVTheme.Fonts.button)
            }
            .buttonStyle(.bordered)
            .tvFocusable("manga.browse", first: true)
        }
        .padding(.leading, TVTheme.contentInset)
        .padding(.bottom, TVTheme.space4)
        .focusSection()
    }

    private var grid: some View {
        VStack(alignment: .leading, spacing: TVTheme.space2) {
            if !library.isEmpty {
                Text("Your manga")
                    .font(TVTheme.Fonts.rowTitle)
                    .foregroundStyle(TVTheme.text)
                    .padding(.leading, TVTheme.contentInset)
                    .accessibilityAddTraits(.isHeader)
            }
            LazyVGrid(columns: columns, alignment: .leading, spacing: TVTheme.space3) {
                ForEach(library) { entry in
                    TVPosterCard(
                        item: TVItem(entry, referer: referer(entry.manga.source)),
                        rowKey: "manga.grid",
                        actions: actions(entry)
                    )
                }
            }
            .padding(.leading, TVTheme.contentInset)
            .focusSection()
        }
    }

    private func referer(_ source: Int64) -> String? {
        app.manga.referer(sourceID: source)
    }

    private func actions(_ entry: LibraryManga) -> [TVCardAction] {
        [
            TVCardAction(title: "Mark all read", systemImage: "checkmark.circle") {
                Task {
                    let chapters = await (try? app.database.chapters(mangaID: entry.id)) ?? []
                    try? await app.database.setRead(chapterIDs: chapters.compactMap(\.id), true)
                }
            },
            TVCardAction(title: "Remove from library", systemImage: "trash", destructive: true) {
                Task {
                    try? await app.database.setFavorite(mangaID: entry.id, false)
                    await app.refreshCounts()
                }
            },
        ]
    }

    /// The library and history as they are now, and again whenever either changes.
    private func observe() async {
        await app.manga.start()
        do {
            for try await value in app.database.observeLibrary() {
                library = value
                history = await (try? app.database.recentHistory(limit: 20)) ?? []
                loaded = true
            }
        } catch {
            loaded = true
        }
    }
}

extension TVItem {
    /// A page of the manga Browse flow, pushed on the shell's stack.
    static func mangaRoute(_ origin: Origin, title: String = "") -> TVItem {
        TVItem(origin: origin, title: title, poster: nil, still: nil, backdrop: nil, overview: nil)
    }
}
