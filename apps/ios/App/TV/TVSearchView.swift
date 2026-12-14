import SwiftUI

/// Search: the system keyboard through `.searchable`, scope chips under the field, then rows per scope. With no
/// text it lists the recent searches.
struct TVSearchView: View {
    @Environment(TVModel.self) private var app
    @Environment(\.tvOpen) private var open
    @State private var model = TVSearchModel()

    var body: some View {
        ScrollView(.vertical, showsIndicators: false) {
            VStack(alignment: .leading, spacing: TVTheme.space2) {
                field
                chips
                results
            }
            .padding(.top, TVTheme.space2)
            .padding(.bottom, TVTheme.safeVertical)
        }
        .scrollClipDisabled()
        // Under the 60 pt top margin and right of the collapsed menu; the rows inside then start at the edge.
        .environment(\.tvInset, 0)
        .padding(.top, TVTheme.safeVertical)
        .padding(.leading, TVTheme.contentInset)
        .padding(.trailing, TVTheme.safeSide)
        .onSubmit(of: .search) { model.remember(model.query) }
        .task(id: "\(model.trimmed)|\(model.scope.rawValue)") { await model.run(app: app) }
    }

    /// The search field sits on the content line, so its leading edge matches the scope chips and the rows below it
    /// (the system `.searchable` field is placed by tvOS, a little right of that line). Select opens the keyboard;
    /// the Siri button dictates.
    private var field: some View {
        HStack(spacing: TVTheme.space2) {
            Image(systemName: "magnifyingglass").font(.system(size: 36, weight: .semibold))
                .foregroundStyle(TVTheme.secondary)
            TextField("Anime, movies, shows and manga", text: $model.query)
                .font(TVTheme.Fonts.bodyMedium)
                .submitLabel(.search)
        }
        .padding(.vertical, TVTheme.unit)
    }

    private var chips: some View {
        HStack(spacing: TVTheme.space2) {
            ForEach(TVSearchScope.allCases) { scope in
                TVChip(title: scope.title, selected: model.scope == scope, id: "search.scope.\(scope.rawValue)") {
                    model.scope = scope
                }
            }
        }
        .padding(.vertical, TVTheme.unit)
        .focusSection()
    }

    @ViewBuilder
    private var results: some View {
        if model.isEmptyQuery {
            recents
        } else if model.anyLoading, !model.anyResults {
            TVSkeletonRow()
            TVSkeletonRow()
        } else if !model.anyResults, !model.anyFailed {
            TVEmptyState(
                systemImage: "magnifyingglass",
                title: "No results for “\(model.searched)”",
                detail: "Check the spelling or try a shorter title.",
                actionTitle: "Search again"
            ) { Task { await model.run(app: app) } }
        } else {
            if model.scope != .manga {
                row(.all, "library", "In your library", model.library)
            }
            if model.scope == .all || model.scope == .manga {
                row(.manga, "mangalibrary", "Manga in your library", model.mangaLibrary)
            }
            if model.scope == .all || model.scope == .anime {
                row(.anime, "anime", "Anime", model.anime)
            }
            if model.scope == .all || model.scope == .movies {
                row(.movies, "movies", "Movies & TV", model.movies)
            }
            ForEach(model.sourceResults) { result in
                row(.manga, "mangasource.\(result.id)", result.name, result.load)
            }
            if !model.anyResults, model.anyFailed {
                TVErrorState(what: "Couldn't search", detail: "A source didn't answer.") {
                    Task { await model.run(app: app) }
                }
            }
        }
    }

    @ViewBuilder
    private func row(_ owner: TVSearchScope, _ key: String, _ title: String, _ load: TVLoad<[TVItem]>) -> some View {
        switch load {
        case .loading:
            TVSkeletonRow()
        case let .failed(message):
            TVRowError(title: title, what: message) { Task { await model.run(app: app) } }
        case let .ready(items):
            if !items.isEmpty {
                TVRow(key: "search.\(key)", title: title, items: items)
                    .onAppear { model.remember(model.query) }
            }
        }
    }

    @ViewBuilder
    private var recents: some View {
        if model.recents.isEmpty {
            VStack(spacing: TVTheme.space2) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 72, weight: .light))
                    .foregroundStyle(TVTheme.secondary)
                Text("Search anime, movies, shows and manga")
                    .font(TVTheme.Fonts.headline)
                    .foregroundStyle(TVTheme.text)
                Text("Type with the keyboard above, or dictate with the Siri button.")
                    .font(TVTheme.Fonts.body)
                    .foregroundStyle(TVTheme.secondary)
            }
            .frame(maxWidth: .infinity)
            .padding(.top, 140)
        } else {
            VStack(alignment: .leading, spacing: TVTheme.space2) {
                TVSectionTitle(text: "Recent searches")
                HStack(spacing: TVTheme.space2) {
                    ForEach(model.recents, id: \.self) { text in
                        TVChip(title: text, systemImage: "clock", selected: false, id: "search.recent.\(text)") {
                            model.query = text
                        }
                    }
                }
                TVChip(title: "Clear", systemImage: "xmark", selected: false, id: "search.clear") {
                    model.clearRecents()
                }
            }
            .padding(.top, TVTheme.space3)
            .focusSection()
        }
    }
}
