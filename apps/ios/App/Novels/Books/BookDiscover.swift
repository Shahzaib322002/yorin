import NovelCore
import Observation
import SwiftUI

/// Discover for Novels: trending light novels (AniList), trending books (Open Library) and Project Gutenberg's
/// popular books. A book opens its sheet with Find a copy; a Gutenberg book opens its page with Add to library, since
/// that is already a copy. A row that does not load says so and the others stay.
@MainActor
@Observable
final class BookDiscoverModel {
    enum State<Item> {
        case loading
        case loaded([Item])
        case failed(String)
    }

    private(set) var lightNovels: State<CatalogBook> = .loading
    private(set) var books: State<CatalogBook> = .loading
    private(set) var gutenberg: State<BookEntry> = .loading
    @ObservationIgnored private var started = false

    func load() async {
        guard !started else { return }
        started = true
        async let light: Void = loadRow(.aniList)
        async let open: Void = loadRow(.openLibrary)
        async let pg: Void = loadGutenberg()
        _ = await (light, open, pg)
    }

    func reload() async {
        started = false
        lightNovels = .loading
        books = .loading
        gutenberg = .loading
        await load()
    }

    private func loadRow(_ row: BookDiscoverRow) async {
        let state: State<CatalogBook>
        do {
            state = try await .loaded(BookMetadataClient.shared.discover(row))
        } catch {
            state = .failed(error.localizedDescription)
        }
        switch row {
        case .aniList: lightNovels = state
        case .openLibrary: books = state
        }
    }

    private func loadGutenberg() async {
        do {
            let feed = try await BookCatalogContext.gutenberg.client.feed(Gutenberg.popularURL)
            gutenberg = .loaded(Gutenberg.entries(feed).prefix(18).map(BookEntry.init(gutenberg:)))
        } catch {
            gutenberg = .failed(BookCatalogError.from(error).localizedDescription)
        }
    }
}

/// The three rows, as sections of the Browse list.
struct BookDiscoverSections: View {
    @State private var model = BookDiscoverModel()
    /// The sheets belong to the screen that holds the list: a modifier on this group lands on every section in it
    /// (a list builds one row per section), so three presenters shared one binding and a tap opened, then closed.
    var onPick: (CatalogBook) -> Void = { _ in }
    var onPickGutenberg: (BookEntry) -> Void = { _ in }

    var body: some View {
        Group {
            bookRow("Trending light novels", footer: "From AniList", state: model.lightNovels)
            bookRow("Trending books", footer: "From Open Library, today", state: model.books)
            gutenbergRow
        }
        .task { await model.load() }
    }

    @ViewBuilder
    private func bookRow(_ title: String, footer: String, state: BookDiscoverModel.State<CatalogBook>) -> some View {
        switch state {
        case .loading:
            Section(title) { skeleton }.themedRows()
        case let .loaded(items) where !items.isEmpty:
            Section {
                shelf { ForEach(items, id: \.id) { book in
                    BookShelfCell(
                        title: book.title,
                        subtitle: [book.authors.first, book.year.map(String.init)].compactMap(\.self)
                            .joined(separator: " · "),
                        coverURL: book.coverURL
                    ) { onPick(book) }
                } }
            } header: {
                Text(title)
            } footer: {
                Text(footer)
            }
            .themedRows()
        case .loaded:
            EmptyView()
        case let .failed(message):
            Section(title) {
                Label("Didn't load: \(message)", systemImage: "exclamationmark.triangle")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
            .themedRows()
        }
    }

    @ViewBuilder
    private var gutenbergRow: some View {
        switch model.gutenberg {
        case .loading:
            Section("Popular on Project Gutenberg") { skeleton }.themedRows()
        case let .loaded(items) where !items.isEmpty:
            Section {
                shelf { ForEach(items) { entry in
                    BookShelfCell(
                        title: entry.title,
                        subtitle: entry.authorLine,
                        coverURL: entry.thumbnail
                    ) { onPickGutenberg(entry) }
                } }
            } header: {
                Text("Popular on Project Gutenberg")
            } footer: {
                Text("Free public-domain books")
            }
            .themedRows()
        case .loaded, .failed:
            EmptyView()
        }
    }

    private func shelf(@ViewBuilder _ content: () -> some View) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            LazyHStack(alignment: .top, spacing: 12) { content() }
                .padding(.vertical, 8)
                .padding(.leading, 2) // keeps the first caption's first glyph from being clipped
        }
        // The list already insets rows by the page margin, as in the manga source list; the shelf
        // starts at that edge.
        .listRowInsets(EdgeInsets())
        .listRowBackground(Color.clear)
    }

    private var skeleton: some View {
        shelf {
            ForEach(0 ..< 5, id: \.self) { _ in
                VStack(alignment: .leading, spacing: 6) {
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(.primary.opacity(0.08))
                        .aspectRatio(2 / 3, contentMode: .fit)
                    RoundedRectangle(cornerRadius: 4).fill(.primary.opacity(0.08)).frame(height: 10)
                }
                .frame(width: BookShelfCell.width)
            }
        }
        .accessibilityHidden(true)
    }
}

/// One cover with its title and a line under it, in a shelf.
struct BookShelfCell: View {
    static let width: CGFloat = 104

    let title: String
    let subtitle: String
    let coverURL: String?
    let open: () -> Void

    var body: some View {
        Button(action: open) {
            VStack(alignment: .leading, spacing: 4) {
                NovelCoverView(title: title, coverURL: coverURL)
                Text(title)
                    .font(.footnote.weight(.medium))
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
                if !subtitle.isEmpty {
                    Text(subtitle).font(.caption2).foregroundStyle(.secondary).lineLimit(1)
                }
            }
            .frame(width: Self.width, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(subtitle.isEmpty ? title : "\(title), \(subtitle)")
    }
}
