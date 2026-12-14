import MangaData
import NovelCore
import NovelRuntime
import SwiftUI

// MARK: - Search

enum NovelSearchState {
    case loading
    case done([NovelItem])
    case failed(NovelFailure)
}

@MainActor
@Observable
final class NovelSearchModel {
    struct Section: Identifiable {
        let id: Int64
        let name: String
        var state: NovelSearchState
        var standing: NovelSearchStanding {
            switch state {
            case .loading: .loading
            case let .done(items): items.isEmpty ? .empty : .results
            case let .failed(failure): failure.challenge == nil ? .failed : .needsCheck
            }
        }
    }

    enum BooksState {
        case idle
        case loading
        case done(BookSearchResults)
        case failed(String)
    }

    private(set) var library: [LibraryNovel] = []
    private(set) var sections: [Section] = []
    /// Books from the catalogues (Open Library, Google Books, AniList light novels).
    private(set) var books: BooksState = .idle
    private var generation = 0
    private var term = ""
    /// The sources in the order their answers came in.
    private var arrival: [Int64] = []

    /// The rows in display order (`NovelSearchOrder`): results first, then checks, no results last.
    var orderedSections: [Section] {
        let order = NovelSearchOrder.order(sections.map { ($0.id, $0.standing) }, arrival: arrival)
        return order.compactMap { id in sections.first { $0.id == id } }
    }

    func search(_ text: String, app: AppModel) async {
        generation += 1
        let mine = generation
        let term = text.trimmingCharacters(in: .whitespaces)
        self.term = term
        arrival = []
        guard term.count >= 2 else {
            library = []
            sections = []
            books = .idle
            return
        }
        books = .loading
        let booksTask = Task { @MainActor in
            let state: BooksState
            do {
                state = try await .done(BookMetadataClient.shared.search(term))
            } catch {
                state = .failed(error.localizedDescription)
            }
            guard mine == generation else { return }
            books = state
        }
        let all = await (try? app.database.novelLibrary()) ?? []
        library = all.filter { $0.novel.title.localizedCaseInsensitiveContains(term) }
        let sources = app.novels.installed
        sections = sources.map { Section(id: $0.id, name: $0.name, state: .loading) }
        let tasks = sources.map { source in
            Task { @MainActor in await run(source, term: term, generation: mine, app: app) }
        }
        for task in tasks {
            await task.value
        }
        await booksTask.value
    }

    /// Asks one source; its row is filled in place when the answer comes (and only if the search is still current).
    private func run(_ source: InstalledNovelPlugin, term: String, generation mine: Int, app: AppModel) async {
        let state: NovelSearchState
        do {
            let plugin = try await app.novels.plugin(sourceID: source.id)
            state = try await .done(plugin.searchNovels(term, page: 1))
        } catch {
            state = .failed(NovelFailure(error, site: app.novels.effectiveSite(sourceID: source.id) ?? source.site))
        }
        guard mine == generation, let index = sections.firstIndex(where: { $0.id == source.id }) else { return }
        sections[index].state = state
        arrival.removeAll { $0 == source.id }
        arrival.append(source.id)
    }

    /// Runs one source's search again, in place (Retry, or after its check was confirmed in the browser).
    func retry(sourceID: Int64, app: AppModel) async {
        guard let source = app.novels.installed.first(where: { $0.id == sourceID }),
              let index = sections.firstIndex(where: { $0.id == sourceID }) else { return }
        sections[index].state = .loading
        await run(source, term: term, generation: generation, app: app)
    }
}

/// The Search tab in the Novels mode: your library, then every installed plugin.
struct NovelSearchView: View {
    var initialQuery = ""
    /// The scope capsules and shared query when opened from the Search tab.
    var scopes: SearchScopeState?

    @Environment(AppModel.self) private var app
    @Environment(\.navigate) private var navigate
    @State private var query = ""
    @State private var model = NovelSearchModel()
    @State private var pickedBook: CatalogBook?
    /// The source whose check is being confirmed, and the page for it.
    @State private var confirming: Int64?
    @State private var webPage: WebPage?

    var body: some View {
        List {
            if let scopes {
                Section {
                    SearchScopeChips(state: scopes)
                        .listRowInsets(EdgeInsets())
                        .listRowBackground(Color.clear)
                }
            }
            if query.trimmingCharacters(in: .whitespaces).count < 2 {
                ContentUnavailableView(
                    "Search novels",
                    systemImage: "magnifyingglass",
                    description: Text("Your library and every installed source.")
                )
                .listRowBackground(Color.clear)
            } else {
                if !model.library.isEmpty {
                    Section("In your library") {
                        ForEach(model.library) { item in
                            if let id = item.novel.id {
                                NavigationLink(value: Route.novel(id: id)) {
                                    NovelSearchRow(
                                        title: item.novel.title,
                                        subtitle: item.novel.author,
                                        novel: item.novel
                                    )
                                }
                            }
                        }
                    }
                    .themedRows()
                }
                booksSection
                ForEach(model.orderedSections.filter { $0.standing != .empty }) { section in
                    sourceSection(section)
                }
                let empty = model.orderedSections.filter { $0.standing == .empty }
                if !empty.isEmpty {
                    Section {
                        Text("No results: " + empty.map(\.name).joined(separator: ", "))
                            .font(.footnote)
                            .foregroundStyle(Color.novelsMuted)
                    }
                    .themedRows()
                }
            }
        }
        .listStyle(.insetGrouped)
        .themedBackground()
        .navigationTitle("Search")
        .sheet(item: $pickedBook) { BookSheet(book: $0) }
        .webViewSheet(page: $webPage) {
            // The check was confirmed: ask that source again, in its row.
            if let id = confirming {
                confirming = nil
                await model.retry(sourceID: id, app: app)
            }
        }
        .searchable(text: queryBinding, placement: .navigationBarDrawer(displayMode: .always), prompt: "Search novels")
        .task {
            if query.isEmpty {
                query = scopes?.query ?? initialQuery
            }
            await app.novels.refresh()
        }
        .task(id: query) {
            try? await Task.sleep(for: .milliseconds(400))
            guard !Task.isCancelled else { return }
            await model.search(query, app: app)
        }
    }
}

private extension NovelSearchView {
    /// The scopes' shared query while they're shown, so switching kind keeps it.
    var queryBinding: Binding<String> {
        if let scopes {
            return Binding { scopes.query } set: { scopes.query = $0; query = $0 }
        }
        return $query
    }

    /// One source's row: its results, a spinner, "Needs a quick check" or a compact failure with Retry.
    func sourceSection(_ section: NovelSearchModel.Section) -> some View {
        Section(section.name) {
            switch section.state {
            case .loading:
                ProgressView().frame(maxWidth: .infinity, minHeight: 44)
            case let .failed(failure):
                if let url = failure.challenge {
                    VStack(alignment: .leading, spacing: 8) {
                        Label("Needs a quick check", systemImage: "checkmark.shield")
                            .font(.subheadline.weight(.semibold))
                        Text("The site wants to confirm you are using a browser.")
                            .font(.footnote)
                            .foregroundStyle(Color.novelsMuted)
                        Button("Confirm in browser") {
                            confirming = section.id
                            webPage = WebPage(url: url)
                        }
                        .buttonStyle(.bordered)
                        .frame(minHeight: 44)
                    }
                } else {
                    HStack {
                        Label("Couldn't search — \(failure.message)", systemImage: "exclamationmark.triangle")
                            .font(.footnote)
                            .foregroundStyle(Color.novelsMuted)
                            .lineLimit(2)
                        Spacer(minLength: 8)
                        Button("Retry") { Task { await model.retry(sourceID: section.id, app: app) } }
                            .buttonStyle(.bordered)
                            .frame(minHeight: 44)
                    }
                }
            case let .done(items):
                ForEach(items.prefix(10), id: \.path) { item in
                    Button {
                        Task {
                            if let id = await NovelOpener.open(item, sourceID: section.id, app: app) {
                                navigate(.novel(id: id))
                            }
                        }
                    } label: {
                        NovelSearchRow(title: item.name, coverURL: item.cover, source: section.id, path: item.path)
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .themedRows()
    }

    /// The "Books" group: what the book catalogues know, each opening its sheet with Find a copy.
    @ViewBuilder
    var booksSection: some View {
        switch model.books {
        case .idle:
            EmptyView()
        case .loading:
            Section("Books") { ProgressView().frame(maxWidth: .infinity, minHeight: 44) }.themedRows()
        case let .failed(message):
            Section("Books") {
                Label(message, systemImage: "exclamationmark.triangle")
                    .font(.footnote)
                    .foregroundStyle(Color.novelsMuted)
            }
            .themedRows()
        case let .done(results):
            Section {
                if results.books.isEmpty {
                    Text("No results").foregroundStyle(Color.novelsMuted)
                }
                ForEach(results.books.prefix(10)) { book in
                    Button { pickedBook = book } label: {
                        NovelSearchRow(
                            title: book.title,
                            subtitle: [book.authors.first, book.year.map(String.init)].compactMap(\.self)
                                .joined(separator: " · "),
                            coverURL: book.coverURL
                        )
                    }
                    .buttonStyle(.plain)
                }
            } header: {
                Text("Books")
            } footer: {
                if !results.failed.isEmpty {
                    Text("\(results.failed.joined(separator: ", ")) didn't answer.")
                }
            }
            .themedRows()
        }
    }
}

private struct NovelSearchRow: View {
    let title: String
    var subtitle: String?
    var novel: NovelRecord?
    var coverURL: String?
    /// A source's result (no row yet): its cover may be looked up when the source is "Catalog first".
    var source: Int64?
    var path: String?

    private var lookup: NovelCoverLookup? {
        source.flatMap { id in path.map { .card(sourceID: id, path: $0, name: title) } }
    }

    var body: some View {
        HStack(spacing: 12) {
            Group {
                if let novel {
                    NovelCoverView(novel: novel, cornerRadius: 4)
                } else {
                    NovelCoverView(title: title, coverURL: coverURL, cornerRadius: 4, lookup: lookup)
                }
            }
            .frame(width: 40)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.body).lineLimit(2)
                if let subtitle, !subtitle.isEmpty {
                    Text(subtitle).font(.caption).foregroundStyle(Color.novelsMuted)
                }
            }
            Spacer(minLength: 0)
        }
        .frame(minHeight: 44)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }
}

// MARK: - Recents

/// The Recents tab in the Novels mode: the last chapter read of each novel, newest first.
struct NovelRecentsView: View {
    @Environment(AppModel.self) private var app
    @State private var showUpdates = false
    @State private var updates: [NovelUpdate] = []
    @State private var items: [NovelRecent] = []
    @State private var loaded = false
    private var modes = MediaModeStore.shared

    var body: some View {
        VStack(spacing: 0) {
            Picker("Show", selection: $showUpdates) {
                Text("History").tag(false)
                Text("Updates").tag(true)
            }
            .pickerStyle(.segmented)
            .padding([.horizontal, .top])
            .padding(.bottom, 8)
            if showUpdates {
                updatesList
            } else {
                historyList
            }
        }
        .themedBackground()
        .task(id: modes.libraryVersion) {
            updates = await (try? app.database.novelUpdates()) ?? []
        }
    }

    @ViewBuilder
    private var updatesList: some View {
        if updates.isEmpty {
            ContentUnavailableView(
                "No new chapters",
                systemImage: "sparkles",
                description: Text("Chapters found when your library updates show up here.")
            )
        } else {
            List(updates) { item in
                if let id = item.novel.id {
                    NavigationLink(value: Route.novelReader(novelID: id, chapterID: item.chapterID)) {
                        HStack(spacing: 12) {
                            NovelCoverView(novel: item.novel, cornerRadius: 4).frame(width: 48)
                            VStack(alignment: .leading, spacing: 3) {
                                Text(item.novel.title).font(.body.weight(.medium)).lineLimit(2)
                                Text(item.chapterName).font(.subheadline)
                                    .foregroundStyle(item.chapterRead ? .secondary : .primary).lineLimit(1)
                                Text(Date(timeIntervalSince1970: Double(item.fetched) / 1000)
                                    .formatted(.relative(presentation: .named)))
                                    .font(.caption).foregroundStyle(Color.novelsMuted)
                            }
                        }
                        .frame(minHeight: 44)
                        .accessibilityElement(children: .combine)
                    }
                }
            }
            .listStyle(.insetGrouped)
        }
    }

    private var historyList: some View {
        Group {
            if !loaded {
                List { ForEach(0 ..< 6, id: \.self) { _ in
                    Text("Placeholder novel title").redacted(reason: .placeholder)
                } }
                .listStyle(.insetGrouped)
            } else if items.isEmpty {
                ContentUnavailableView(
                    "Nothing read yet",
                    systemImage: "clock",
                    description: Text("Books you read show up here, with the chapter you stopped at.")
                )
            } else {
                List(items) { item in
                    if let id = item.novel.id {
                        NavigationLink(value: Route.novelReader(novelID: id, chapterID: item.chapterID)) {
                            HStack(spacing: 12) {
                                NovelCoverView(novel: item.novel, cornerRadius: 4).frame(width: 48)
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(item.novel.title).font(.body.weight(.medium)).lineLimit(2)
                                    Text(item.chapterName).font(.subheadline).foregroundStyle(Color.novelsMuted)
                                        .lineLimit(1)
                                    Text(status(item)).font(.caption).foregroundStyle(Color.novelsMuted)
                                }
                            }
                            .frame(minHeight: 44)
                            .accessibilityElement(children: .combine)
                        }
                    }
                }
                .listStyle(.insetGrouped)
            }
        }
        .themedBackground()
        .task(id: modes.libraryVersion) {
            items = await (try? app.database.novelRecents()) ?? []
            loaded = true
        }
    }

    private func status(_ item: NovelRecent) -> String {
        let when = Date(timeIntervalSince1970: Double(item.lastRead) / 1000).formatted(.relative(presentation: .named))
        let progress = item.chapterRead ? "Finished" : NovelReadingMath.percentLabel(item.chapterProgress)
        return [progress, when].compactMap(\.self).joined(separator: " · ")
    }
}

// MARK: - Tabs

/// The Novels mode's tabs.
struct NovelTabContent: View {
    let tab: RootView.Tab

    var body: some View {
        switch tab {
        case .library: NovelLibraryView()
        case .recents: NovelRecentsView().navigationTitle("Recents")
        case .browse: NovelBrowseView()
        case .search: ScopedSearchView(mode: .novels)
        case .settings: SettingsView()
        }
    }
}
