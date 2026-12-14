import MangaData
import SwiftUI

/// J2K's Migration page: sources that have library manga, with counts.
struct MigrationSourcesView: View {
    @Environment(AppModel.self) private var app
    @State private var library: [LibraryManga] = []
    @State private var names: [Int64: String] = [:]

    var body: some View {
        let bySource = Dictionary(grouping: library, by: \.manga.source)
        List(bySource.keys.sorted { (names[$0] ?? "") < (names[$1] ?? "") }, id: \.self) { sourceID in
            NavigationLink {
                MigrationMangaList(sourceName: names[sourceID] ?? "", manga: bySource[sourceID] ?? [])
            } label: {
                HStack {
                    SourceIcon(name: names[sourceID] ?? "?", url: app.source(id: sourceID)?.iconURL)
                    Text(names[sourceID] ?? "Source \(sourceID)")
                    Spacer()
                    Text("\(bySource[sourceID]?.count ?? 0)").foregroundStyle(.secondary)
                }
            }
        }
        .themedBackground()
        .navigationTitle("Migration")
        .task {
            library = await (try? app.database.library()) ?? []
            for sourceID in Set(library.map(\.manga.source)) {
                names[sourceID] = await app.sourceName(id: sourceID)
            }
        }
    }
}

/// One source's library series to migrate, opened from Source health's "Migrate these".
struct SourceMigrationView: View {
    let sourceID: Int64

    @Environment(AppModel.self) private var app
    @State private var library: [LibraryManga]?
    @State private var name = ""

    var body: some View {
        if let library {
            MigrationMangaList(sourceName: name, manga: library)
        } else {
            ProgressView()
                .task {
                    name = await app.sourceName(id: sourceID)
                    library = await ((try? app.database.library()) ?? []).filter { $0.manga.source == sourceID }
                }
        }
    }
}

/// One source's library series: tap one to migrate it, or Select several (or all) to migrate them together.
private struct MigrationMangaList: View {
    let sourceName: String
    let allManga: [LibraryManga]

    @Environment(AppModel.self) private var app
    @Environment(\.palette) private var palette
    /// Re-read on appear: series migrated away (by a batch) leave the list.
    @State private var inLibrary: Set<Int64>?
    @State private var selecting = false
    @State private var selection: Set<Int64> = []
    @State private var batch: BatchMigrationSelection?

    init(sourceName: String, manga: [LibraryManga]) {
        self.sourceName = sourceName
        allManga = manga
    }

    private var manga: [LibraryManga] {
        guard let inLibrary else { return allManga }
        return allManga.filter { inLibrary.contains($0.id) }
    }

    private var sorted: [LibraryManga] {
        manga.sorted { $0.manga.title.localizedCaseInsensitiveCompare($1.manga.title) == .orderedAscending }
    }

    var body: some View {
        List {
            if !selecting, manga.count > 1 {
                Section {
                    Button {
                        selection = Set(manga.map(\.id))
                        selecting = true
                    } label: {
                        Label("Migrate several at once", systemImage: "checklist")
                    }
                } footer: {
                    Text(
                        "Select series (or all \(manga.count)) to find each one on your other sources "
                            + "and migrate them together."
                    )
                }
                .themedRows()
            }
            Section {
                ForEach(sorted) { item in
                    if selecting {
                        Button { toggle(item.id) } label: {
                            HStack(spacing: 12) {
                                Image(systemName: selection.contains(item.id) ? "checkmark.circle.fill" : "circle")
                                    .font(.title3)
                                    .foregroundStyle(selection.contains(item.id) ? palette.primary : .secondary)
                                row(item)
                            }
                        }
                        .buttonStyle(.plain)
                        .accessibilityAddTraits(selection.contains(item.id) ? .isSelected : [])
                    } else {
                        NavigationLink {
                            MigrationSearchView(manga: item.manga)
                        } label: {
                            row(item)
                        }
                    }
                }
            }
            .themedRows()
        }
        .themedBackground()
        .navigationTitle(selecting ? "\(selection.count) of \(manga.count) selected" : sourceName)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button(selecting ? "Cancel" : "Select") {
                    withAnimation(.snappy) {
                        selecting.toggle()
                        if !selecting {
                            selection = []
                        }
                    }
                }
            }
            if selecting {
                ToolbarItem(placement: .topBarLeading) {
                    if selection.count == manga.count {
                        Button("Deselect all") { selection = [] }
                    } else {
                        Button("Select all") { selection = Set(manga.map(\.id)) }
                    }
                }
            }
        }
        .navigationBarBackButtonHidden(selecting)
        .safeAreaInset(edge: .bottom) {
            if selecting {
                Button {
                    let chosen = sorted.filter { selection.contains($0.id) }
                    batch = BatchMigrationSelection(items: chosen)
                } label: {
                    Text(selection.count == 1 ? "Migrate 1 series" : "Migrate \(selection.count) series")
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 6)
                }
                .buttonStyle(.borderedProminent)
                .disabled(selection.isEmpty)
                .padding()
            }
        }
        .navigationDestination(item: $batch) { batch in
            BatchMigrationFlow(selection: batch)
        }
        .onAppear {
            Task {
                guard let library = try? await app.database.library() else { return }
                inLibrary = Set(library.map(\.id))
                selecting = false
                selection = []
            }
        }
    }

    private func toggle(_ id: Int64) {
        Haptics.play(.selection)
        if selection.contains(id) {
            selection.remove(id)
        } else {
            selection.insert(id)
        }
    }

    private func row(_ item: LibraryManga) -> some View {
        MangaListRow(
            title: item.manga.title,
            coverURL: item.manga.coverURL,
            referer: app.referer(sourceID: item.manga.source),
            subtitle: "\(item.totalChapters) chapters"
        )
    }
}

/// Migrating one manga: first which sources to search and in what order (J2K's
/// `PreMigrationController`), then every chosen source's results to pick from, with chapter
/// counts to compare against the current entry.
struct MigrationSearchView: View {
    let manga: MangaRecord
    /// Searches the saved migration sources straight away, skipping the source picker unless
    /// none are chosen ("Find on another source").
    var quickStart = false

    @Environment(AppModel.self) private var app
    @Environment(AppPreferences.self) private var preferences
    @State private var searching = false
    @State private var sources: [SourceItem] = []
    @State private var triedQuickStart = false

    var body: some View {
        if searching {
            MigrationResultsView(manga: manga, sources: sources) { searching = false }
        } else if quickStart, !triedQuickStart {
            ProgressView().task { startWithSavedSources() }
        } else {
            PreMigrationView(excluding: manga.source) { chosen in
                sources = chosen
                searching = true
            }
        }
    }

    private func startWithSavedSources() {
        triedQuickStart = true
        let chosen = MigrationSourceOrder.entries(
            sources: app.sources.map(SourceItem.init),
            saved: preferences.migrationSources,
            hidden: preferences.hiddenSources,
            languages: preferences.enabledLanguages,
            excluding: manga.source
        )
        .filter(\.enabled)
        .map(\.source)
        guard !chosen.isEmpty else { return }
        sources = chosen
        searching = true
    }
}

/// Choose and order the sources migration searches; the choice is saved (J2K's
/// `migrationSources`) and preselected next time.
struct PreMigrationView: View {
    /// The series' own source, left out of the list.
    let excluding: Int64
    /// For a batch: how many series. The batch's options are set here too.
    var batchCount: Int?
    let start: ([SourceItem]) -> Void

    @Environment(AppModel.self) private var app
    @Environment(AppPreferences.self) private var preferences
    @State private var entries: [MigrationSourceOrder.Entry] = []

    var body: some View {
        List {
            Section {
                ForEach($entries) { $entry in
                    Toggle(isOn: $entry.enabled) {
                        HStack(spacing: 12) {
                            SourceIcon(name: entry.source.name, url: entry.source.iconURL, size: 30)
                            VStack(alignment: .leading, spacing: 2) {
                                SourceTitle(name: entry.source.name, runtime: entry.source.runtime)
                                SourceOriginLine(
                                    language: SourceSections.languageName(entry.source.lang),
                                    origin: app.sourceOrigins[entry.source.id]
                                )
                            }
                        }
                    }
                }
                .onMove { entries.move(fromOffsets: $0, toOffset: $1) }
            } header: {
                Text("Sources to search")
            } footer: {
                Text(batchCount == nil
                    ? "Drag to change the order sources are searched in. Your choice is remembered."
                    : "Drag to change the order. Each series takes the first good title match, from the top down.")
            }
            if batchCount != nil {
                BatchMigrationOptionsSections()
            }
        }
        .environment(\.editMode, .constant(.active))
        .themedBackground()
        .overlay {
            if entries.isEmpty {
                ContentUnavailableView("No other sources", systemImage: "safari")
            }
        }
        .navigationTitle("Select sources")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    Button("Select all", systemImage: "checkmark.circle") { setAll(true) }
                    Button("Select none", systemImage: "circle") { setAll(false) }
                    Button("Match pinned sources", systemImage: "pin") {
                        match { preferences.pinnedSources.contains(String($0.id)) }
                    }
                    Button("Match enabled sources", systemImage: "eye") {
                        match { !preferences.hiddenSources.contains(String($0.id)) }
                    }
                } label: {
                    Image(systemName: "ellipsis.circle")
                }
                .accessibilityLabel("Selection")
            }
        }
        .safeAreaInset(edge: .bottom) {
            Button {
                preferences.migrationSources = MigrationSourceOrder.encode(entries)
                start(entries.filter(\.enabled).map(\.source))
            } label: {
                let count = entries.filter(\.enabled).count
                let sources = count == 1 ? "1 source" : "\(count) sources"
                Text(batchCount.map { "Find \($0) series on \(sources)" } ?? "Search \(sources)")
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 6)
            }
            .buttonStyle(.borderedProminent)
            .disabled(!entries.contains(where: \.enabled))
            .padding()
        }
        .toolbar(.hidden, for: .tabBar)
        .task {
            guard entries.isEmpty else { return }
            entries = MigrationSourceOrder.entries(
                sources: app.sources.map(SourceItem.init),
                saved: preferences.migrationSources,
                hidden: preferences.hiddenSources,
                languages: preferences.enabledLanguages,
                excluding: excluding
            )
        }
    }

    private func setAll(_ enabled: Bool) {
        for index in entries.indices {
            entries[index].enabled = enabled
        }
    }

    /// Enables exactly the sources `predicate` picks and moves them to the top, as J2K does.
    private func match(_ predicate: (SourceItem) -> Bool) {
        for index in entries.indices {
            entries[index].enabled = predicate(entries[index].source)
        }
        let enabled = entries.filter(\.enabled)
        let disabled = entries.filter { !$0.enabled }
        entries = enabled + disabled
    }
}

/// Chapter counts of migration candidates, fetched from their sources on demand.
@MainActor
@Observable
final class MigrationChapterModel {
    enum Load: Equatable {
        case loading
        case loaded(ChapterSummary)
        case failed
    }

    private(set) var current: ChapterSummary?
    private(set) var candidates: [Int64: Load] = [:]

    func loadCurrent(_ manga: MangaRecord, app: AppModel) async {
        guard current == nil, let id = manga.id,
              let chapters = try? await app.database.chapters(mangaID: id) else { return }
        current = ChapterSummary(numbers: chapters.map(\.chapterNumber))
    }

    func load(_ item: BrowseItem, sourceID: Int64, app: AppModel) async {
        guard candidates[item.id] == nil, let source = app.catalog(id: sourceID) else { return }
        candidates[item.id] = .loading
        do {
            let chapters = try await source.chapters(item.manga.sManga)
            candidates[item.id] = .loaded(ChapterSummary(chapters: chapters, mangaTitle: item.manga.title))
        } catch {
            candidates[item.id] = .failed
        }
    }
}

/// Every chosen source's results for the manga; pick one to migrate or copy to.
struct MigrationResultsView: View {
    let manga: MangaRecord
    let sources: [SourceItem]
    let editSources: () -> Void
    /// Batch migration's "Search manually": a tap hands the result back instead of asking to migrate.
    var onPick: ((BrowseItem) -> Void)?

    @Environment(AppModel.self) private var app
    @Environment(AppPreferences.self) private var preferences
    @Environment(\.navigate) private var navigate
    @Environment(\.palette) private var palette
    @State private var model = GlobalSearchModel()
    @State private var chapters = MigrationChapterModel()
    @State private var query = ""
    @State private var picked: BrowseItem?
    @State private var working = false
    @State private var error: String?
    @State private var challengePage: WebPage?
    /// Kept apart from `challengePage`: the sheet clears that on dismiss, before its retry runs.
    @State private var challengeSourceID: Int64?

    var body: some View {
        ScrollView {
            if let error {
                Label(error, systemImage: "exclamationmark.triangle").foregroundStyle(.red).font(.footnote).padding()
            }
            LazyVStack(alignment: .leading, spacing: 18) {
                currentHeader
                ForEach(model.rows) { row in
                    VStack(alignment: .leading, spacing: 8) {
                        HStack(spacing: 8) {
                            Text(row.source.name).font(.headline)
                            if let runtime = row.source.runtime {
                                RuntimeTag(label: runtime)
                            }
                            if let origin = app.sourceOrigins[row.source.id] {
                                Text(origin).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                            }
                        }
                        .padding(.horizontal)
                        content(for: row)
                    }
                }
            }
            .padding(.vertical)
        }
        .themedBackground()
        .overlay {
            if working {
                ProgressView("Migrating…").padding().background(
                    .regularMaterial,
                    in: RoundedRectangle(cornerRadius: 12)
                )
            }
        }
        .navigationTitle("Migrate \(manga.title)")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if onPick == nil {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Sources", systemImage: "list.bullet", action: editSources)
                }
            }
        }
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
        .sheet(item: $picked) { item in
            MigrationConfirmSheet(
                from: manga,
                to: item.manga,
                current: chapters.current,
                target: chapters.candidates[item.id]
            ) { options, replace in
                picked = nil
                Task { await migrate(to: item.manga, options: options, replace: replace) }
            }
            .task { await chapters.load(item, sourceID: item.manga.source, app: app) }
            .presentationDetents([.medium, .large]).formSheetSizing()
        }
        .task {
            await chapters.loadCurrent(manga, app: app)
        }
        .task {
            guard model.rows.isEmpty else { return }
            query = manga.title
            search(manga.title)
        }
    }

    private func search(_ text: String) {
        model.search(text, app: app, preferences: preferences, excluding: manga.source, only: sources)
    }

    @ViewBuilder
    private var currentHeader: some View {
        if let current = chapters.current {
            Label("Current: \(current.text)", systemImage: "books.vertical")
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .padding(.horizontal)
        }
    }

    @ViewBuilder
    private func content(for row: GlobalSearchModel.Row) -> some View {
        switch row.state {
        case .loading:
            ProgressView().frame(maxWidth: .infinity)
        case let .failed(message, challenge):
            SearchFailure(message: message, challenge: challenge) { page in
                challengeSourceID = row.source.id
                challengePage = page
            }
        case let .results(items) where items.isEmpty:
            Text("No results found").font(.footnote).foregroundStyle(.secondary).padding(.horizontal)
        case let .results(items):
            if let top = items.first {
                topMatch(top, sourceID: row.source.id)
            }
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(alignment: .top, spacing: 10) {
                    ForEach(items) { item in
                        Button {
                            if let onPick {
                                onPick(item)
                            } else {
                                picked = item
                            }
                        } label: {
                            VStack(alignment: .leading, spacing: 2) {
                                MangaGridCell(
                                    title: item.manga.title,
                                    coverURL: item.manga.coverURL,
                                    referer: app.referer(sourceID: row.source.id)
                                )
                                if case let .loaded(summary) = chapters.candidates[item.id] {
                                    Text(summary.text).font(.caption2).foregroundStyle(.secondary).lineLimit(2)
                                }
                            }
                            .frame(width: 104)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal)
            }
        }
    }

    /// The chapter count of a source's best match, compared with the current entry.
    private func topMatch(_ item: BrowseItem, sourceID: Int64) -> some View {
        HStack(spacing: 6) {
            switch chapters.candidates[item.id] {
            case let .loaded(summary):
                if let current = chapters.current, summary.isAhead(of: current) {
                    Image(systemName: "arrow.up.circle.fill").foregroundStyle(palette.primary)
                        .accessibilityLabel("Newer than current")
                }
                Text("Top match: \(summary.text)")
            case .failed:
                Text("Top match: chapters unavailable")
            case .loading, nil:
                Text("Top match: counting chapters…")
            }
        }
        .font(.caption)
        .foregroundStyle(.secondary)
        .padding(.horizontal)
        .task(id: item.id) { await chapters.load(item, sourceID: sourceID, app: app) }
    }

    private func migrate(to target: MangaRecord, options: MigrationOptions, replace: Bool) async {
        working = true
        defer { working = false }
        do {
            if let targetID = try await MigrationRunner.migrate(
                from: manga,
                to: target,
                options: options,
                replace: replace,
                app: app
            ) {
                navigate(.manga(id: targetID))
            }
        } catch {
            self.error = error.localizedDescription
        }
    }
}
