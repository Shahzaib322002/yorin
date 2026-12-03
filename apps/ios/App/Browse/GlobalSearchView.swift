import ExtensionRuntime
import MangaData
import SwiftUI

/// J2K's global search results: one horizontal row per source, sources with results first,
/// each with its own loading, error or "no results" state. Filter chips switch between all
/// enabled sources and pinned ones, and can hide sources without results.
struct GlobalSearchView: View {
    let initialQuery: String

    @Environment(AppModel.self) private var app
    @Environment(AppPreferences.self) private var preferences
    @Environment(\.palette) private var palette
    @State private var model = GlobalSearchModel()
    @State private var query = ""
    @State private var challengePage: WebPage?
    /// Kept apart from `challengePage`: the sheet clears that on dismiss, before its retry runs.
    @State private var challengeSourceID: Int64?
    @State private var duplicates = DuplicateCheck()
    @AppStorage("global_search_only_results") private var onlyWithResults = false

    var body: some View {
        let rows = GlobalSearchModel.visible(model.rows, onlyWithResults: onlyWithResults)
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 20) {
                filterChips
                ForEach(rows) { row in
                    GlobalSearchRow(
                        row: row,
                        query: model.query,
                        openChallenge: { page in
                            challengeSourceID = row.source.id
                            challengePage = page
                        },
                        toggleFavorite: toggleFavorite
                    )
                }
                emptyState(shown: rows.count)
            }
            .padding(.bottom)
        }
        .themedBackground()
        .navigationTitle("Global search")
        .navigationBarTitleDisplayMode(.inline)
        .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always))
        .searchHistorySuggestions(text: query, preferences: preferences)
        .onSubmit(of: .search) {
            preferences.recordSearch(query)
            search(query)
        }
        .webViewSheet(page: $challengePage) {
            if let sourceID = challengeSourceID {
                challengeSourceID = nil
                model.retry(sourceID, app: app)
            }
        }
        .duplicateDialog(duplicates) { _ in Task { await model.refreshLibraryState(app: app) } }
        .task {
            guard model.rows.isEmpty else {
                await model.refreshLibraryState(app: app)
                return
            }
            query = initialQuery
            search(initialQuery)
        }
    }

    private func search(_ text: String) {
        model.search(text, app: app, preferences: preferences)
    }

    // MARK: Filters

    private var filterChips: some View {
        let total = model.rows.count
        let finished = model.finishedCount
        return VStack(alignment: .leading, spacing: 8) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    chip("Pinned", systemImage: "pin", on: preferences.onlySearchPinned) {
                        setOnlyPinned(true)
                    }
                    chip("All", systemImage: "globe", on: !preferences.onlySearchPinned) {
                        setOnlyPinned(false)
                    }
                    Divider().frame(height: 20)
                    chip("Has results", systemImage: "line.3.horizontal.decrease", on: onlyWithResults) {
                        onlyWithResults.toggle()
                    }
                }
                .padding(.horizontal)
            }
            if total > 0, finished < total {
                ProgressView(value: Double(finished), total: Double(total)) {
                    Text("Searched \(finished) of \(total) sources")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .tint(palette.primary)
                .padding(.horizontal)
            }
        }
        .padding(.top, 8)
    }

    private func chip(_ title: String, systemImage: String, on: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(title, systemImage: systemImage)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(on ? palette.onPrimary : Color.primary)
                .padding(.horizontal, 12)
                .padding(.vertical, 7)
                .background(on ? palette.primary : palette.primary.opacity(0.1), in: Capsule())
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    private func setOnlyPinned(_ value: Bool) {
        guard preferences.onlySearchPinned != value else { return }
        preferences.onlySearchPinned = value
        search(model.query)
    }

    @ViewBuilder
    private func emptyState(shown: Int) -> some View {
        if model.rows.isEmpty {
            ContentUnavailableView(
                "No sources to search",
                systemImage: "safari",
                description: Text(preferences.onlySearchPinned
                    ? "Pin sources in Browse, or search all sources."
                    : "Install sources, or enable their languages in Settings → Browse.")
            )
            .padding(.top, 40)
        } else if shown == 0 {
            ContentUnavailableView.search(text: model.query).padding(.top, 40)
        }
    }

    // MARK: Library

    /// A long press adds or removes a result; adding checks for duplicates first.
    private func toggleFavorite(_ item: BrowseItem) {
        let id = item.id
        Task {
            if item.manga.favorite {
                try? await app.database.setFavorite(mangaID: id, false)
                model.setFavorite(id, false)
                return
            }
            await duplicates.run(item.manga, app: app, preferences: preferences) {
                Task {
                    Haptics.play(.success)
                    try? await app.database.setFavorite(mangaID: id, true)
                    model.setFavorite(id, true)
                }
            }
        }
    }
}

/// One source's row: a header that opens the source's own search, then its results.
struct GlobalSearchRow: View {
    let row: GlobalSearchModel.Row
    let query: String
    let openChallenge: (WebPage) -> Void
    let toggleFavorite: (BrowseItem) -> Void

    @Environment(AppModel.self) private var app
    @Environment(\.palette) private var palette

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            header
            content
        }
    }

    private var header: some View {
        NavigationLink(value: Route.source(id: row.source.id, listing: .search(query))) {
            HStack(spacing: 10) {
                SourceIcon(name: row.source.name, url: row.source.iconURL, size: 28)
                VStack(alignment: .leading, spacing: 1) {
                    SourceTitle(name: row.source.name, isNSFW: row.source.isNSFW)
                        .font(.headline)
                    Text(SourceSections.languageName(row.source.lang))
                        .font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                if row.isLoading {
                    ProgressView().controlSize(.small)
                } else if case let .results(items) = row.state, !items.isEmpty {
                    Text("\(items.count)")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(palette.primary)
                }
                Image(systemName: "chevron.right")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(.tertiary)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .padding(.horizontal)
        .accessibilityHint("Searches \(row.source.name)")
    }

    @ViewBuilder
    private var content: some View {
        switch row.state {
        case .loading:
            placeholders
        case let .failed(message, challenge):
            SearchFailure(message: message, challenge: challenge, open: openChallenge)
        case let .results(items) where items.isEmpty:
            Text("No results found").font(.footnote).foregroundStyle(.secondary).padding(.horizontal)
        case let .results(items):
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(alignment: .top, spacing: 10) {
                    ForEach(items) { item in
                        result(item)
                    }
                }
                .padding(.horizontal)
            }
        }
    }

    private func result(_ item: BrowseItem) -> some View {
        NavigationLink(value: Route.manga(id: item.id)) {
            MangaGridCell(
                title: item.manga.title,
                coverURL: item.manga.coverURL,
                referer: app.referer(sourceID: row.source.id),
                badges: CoverBadges(inLibrary: item.manga.favorite),
                dimmed: item.manga.favorite
            )
            .frame(width: 104)
        }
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

    /// Cover-shaped placeholders while the source answers.
    private var placeholders: some View {
        HStack(alignment: .top, spacing: 10) {
            ForEach(0 ..< 3, id: \.self) { _ in
                VStack(alignment: .leading, spacing: 6) {
                    RoundedRectangle(cornerRadius: 8)
                        .fill(palette.primary.opacity(0.08))
                        .aspectRatio(2 / 3, contentMode: .fit)
                    RoundedRectangle(cornerRadius: 3)
                        .fill(palette.primary.opacity(0.08))
                        .frame(width: 70, height: 10)
                }
                .frame(width: 104)
            }
        }
        .padding(.horizontal)
        .accessibilityHidden(true)
    }
}

/// A source's search error; for a Cloudflare check, a button to pass it in the in-app browser.
struct SearchFailure: View {
    let message: String
    let challenge: WebPage?
    let open: (WebPage) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Label(message, systemImage: "exclamationmark.triangle")
                .font(.footnote)
                .foregroundStyle(.secondary)
                .lineLimit(3)
            if let challenge {
                Button("Open in WebView", systemImage: "globe") { open(challenge) }
                    .font(.footnote)
                    .buttonStyle(.bordered)
                    .controlSize(.small)
            }
        }
        .padding(.horizontal)
    }
}
