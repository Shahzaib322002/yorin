import MangaData
import NovelCore
import SwiftUI

/// Where a library update is: the novels done and in all, and the one being fetched.
struct NovelUpdateProgress {
    var done: Int
    var total: Int
    var current: String
}

@MainActor
@Observable
final class NovelLibraryModel {
    private(set) var items: [LibraryNovel] = []
    private(set) var downloaded: Set<Int64> = []
    private(set) var categories: [NovelCategoryRecord] = []
    private(set) var loading = true
    var filter = NovelLibraryFilter()
    /// A library update is running: the novels done and in all, and the novel being fetched.
    private(set) var updating: NovelUpdateProgress?
    /// How the last update ended ("5 new chapters in 2 novels"), shown for a few seconds.
    private(set) var updateSummary: String?
    @ObservationIgnored private var updateTask: Task<Void, Never>?

    var visible: [LibraryNovel] {
        filter.apply(to: items, downloaded: downloaded, localSourceID: NovelIDs.localSourceID)
    }

    var isEmptyLibrary: Bool {
        !loading && items.isEmpty
    }

    func load(_ database: AppDatabase) async {
        async let library = try? database.novelLibrary()
        async let downloads = try? database.novelIDsWithDownloads()
        async let categories = try? database.novelCategories()
        items = await library ?? items
        downloaded = await downloads ?? downloaded
        self.categories = await categories ?? self.categories
        loading = false
    }

    /// Fetches the web and light novels again (the whole library, or one category) with `NovelRefresher`, as the
    /// library update does, and says what came of it.
    func update(categoryID: Int64?, app: AppModel) {
        guard updating == nil else { return }
        let targets = NovelLibraryUpdate.candidates(
            in: items,
            categoryID: categoryID,
            trackerSourceID: NovelIDs.trackerSourceID
        )
        guard !targets.isEmpty else {
            show(String(localized: "Nothing to update here. Books and imported files have no source to check."))
            return
        }
        updating = NovelUpdateProgress(done: 0, total: targets.count, current: targets[0].title)
        updateTask = Task { [weak self] in
            var fresh: [Int] = []
            var failed = 0
            for (offset, novel) in targets.enumerated() {
                guard !Task.isCancelled, let self else { return }
                updating = NovelUpdateProgress(done: offset, total: targets.count, current: novel.title)
                do {
                    try await fresh.append(NovelRefresher.refresh(novel, app: app))
                } catch {
                    failed += 1
                }
            }
            guard let self else { return }
            updating = nil
            await load(app.database)
            show(NovelLibraryUpdate.summary(newChapters: fresh, failed: failed))
        }
    }

    func cancelUpdate() {
        updateTask?.cancel()
        updating = nil
    }

    private func show(_ text: String) {
        updateSummary = text
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(5))
            if self?.updateSummary == text {
                self?.updateSummary = nil
            }
        }
    }

    func remove(_ item: LibraryNovel, database: AppDatabase) async {
        guard let id = item.novel.id else { return }
        try? await database.setNovelFavorite(novelID: id, false)
        await load(database)
    }
}

/// The Novels Library: 2:3 covers with a progress bar and a badge, filter chips, categories and a sort.
struct NovelLibraryView: View {
    @Environment(AppModel.self) private var app
    @Environment(\.navigate) private var navigate
    @Environment(\.palette) private var palette
    @AppStorage("novel_library_sort") private var sortRaw = NovelLibrarySort.title.rawValue
    @State private var model = NovelLibraryModel()
    @State private var importing = false
    @State private var importingTrackers = false
    @State private var importState = NovelImportState()
    private var modes = MediaModeStore.shared

    var body: some View {
        content
            .navigationTitle("Library")
            .searchable(text: $model.filter.query, prompt: "Search novels")
            .toolbar { toolbar }
            .task(id: modes.libraryVersion) {
                model.filter.sort = NovelLibrarySort(rawValue: sortRaw) ?? .title
                await model.load(app.database)
            }
            .onChange(of: sortRaw) { _, raw in
                model.filter.sort = NovelLibrarySort(rawValue: raw) ?? .title
            }
            .novelImporter(isPresented: $importing, state: importState) { id in
                modes.libraryChanged()
                navigate(.novel(id: id))
            }
            .sheet(isPresented: $importingTrackers) { NovelTrackerImportSheet() }
            .safeAreaInset(edge: .bottom) { updateStatus }
            .themedBackground()
    }

    @ViewBuilder
    private var content: some View {
        if model.loading {
            ScrollView { NovelSkeletonGrid().padding(.top, 12) }
        } else if model.isEmptyLibrary {
            empty
        } else {
            ScrollView {
                chips
                let items = model.visible
                if items.isEmpty {
                    ContentUnavailableView {
                        Label("No matches", systemImage: "line.3.horizontal.decrease.circle")
                    } description: {
                        Text("No novel fits these filters.")
                    } actions: {
                        Button("Clear filters") { model.filter = NovelLibraryFilter(sort: model.filter.sort) }
                            .buttonStyle(.bordered)
                            .frame(minHeight: 44)
                    }
                    .padding(.top, 40)
                } else {
                    LazyVGrid(columns: NovelGrid.columns, spacing: 16) {
                        ForEach(items) { item in
                            if let id = item.novel.id {
                                NavigationLink(value: Route.novel(id: id)) {
                                    NovelLibraryCell(item: item)
                                }
                                .buttonStyle(.plain)
                                .contextMenu {
                                    Button("Remove from library", systemImage: "trash", role: .destructive) {
                                        Task { await model.remove(item, database: app.database) }
                                    }
                                }
                            }
                        }
                    }
                    .padding(.horizontal)
                    .padding(.bottom, 24)
                }
            }
            .refreshable { await model.load(app.database) }
        }
    }

    /// "Updating 3 of 12 · Title" with Cancel while an update runs, then what it found.
    @ViewBuilder
    private var updateStatus: some View {
        if let updating = model.updating {
            HStack(spacing: 10) {
                ProgressView(value: Double(updating.done), total: Double(max(1, updating.total)))
                    .progressViewStyle(.circular)
                    .tint(Color.novelsAccent)
                Text("Updating \(updating.done + 1) of \(updating.total) \u{B7} \(updating.current)")
                    .font(.footnote)
                    .lineLimit(1)
                Spacer(minLength: 4)
                Button("Cancel") { model.cancelUpdate() }
                    .font(.footnote.weight(.semibold))
                    .frame(minHeight: 44)
            }
            .padding(.horizontal, 16)
            .background(.regularMaterial, in: Capsule())
            .padding(.horizontal, 16)
            .padding(.bottom, 8)
            .accessibilityElement(children: .contain)
        } else if let summary = model.updateSummary {
            Text(summary)
                .font(.footnote.weight(.semibold))
                .multilineTextAlignment(.center)
                .padding(.horizontal, 16)
                .padding(.vertical, 10)
                .background(.regularMaterial, in: Capsule())
                .padding(.bottom, 8)
                .accessibilityAddTraits(.updatesFrequently)
        }
    }

    private var empty: some View {
        ContentUnavailableView {
            Label("No novels yet", systemImage: "book.closed")
        } description: {
            Text("Add a plugin repo or import a book.")
        } actions: {
            Button("Add a plugin repo") { navigate(.novelSources) }
                .buttonStyle(.borderedProminent)
                .tint(Color.novelsAccent)
                .foregroundStyle(Color.novelsOnAccent)
                .frame(minHeight: 44)
            Button("Import a book") { importing = true }
                .buttonStyle(.bordered)
                .frame(minHeight: 44)
        }
    }

    private var chips: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(NovelKind.allCases, id: \.self) { kind in
                    NovelChip(title: kind.label, isOn: model.filter.kinds.contains(kind)) {
                        toggle(kind)
                    }
                }
                NovelChip(title: "Downloaded", isOn: model.filter.downloadedOnly) {
                    model.filter.downloadedOnly.toggle()
                }
                NovelChip(title: "Unread", isOn: model.filter.unreadOnly) {
                    model.filter.unreadOnly.toggle()
                }
                ForEach(model.categories) { category in
                    NovelChip(title: category.name, isOn: model.filter.categoryID == category.id) {
                        model.filter.categoryID = model.filter.categoryID == category.id ? nil : category.id
                    }
                    .contextMenu {
                        Button("Update category", systemImage: "arrow.clockwise") {
                            model.update(categoryID: category.id, app: app)
                        }
                    }
                }
            }
            .padding(.horizontal)
        }
        .padding(.vertical, 4)
    }

    private func toggle(_ kind: NovelKind) {
        if model.filter.kinds.contains(kind) {
            model.filter.kinds.remove(kind)
        } else {
            model.filter.kinds.insert(kind)
        }
    }

    @ToolbarContentBuilder
    private var toolbar: some ToolbarContent {
        ToolbarItem(placement: .topBarTrailing) {
            Menu {
                Button("Update library", systemImage: "arrow.clockwise") {
                    model.update(categoryID: nil, app: app)
                }
                .disabled(model.updating != nil || model.items.isEmpty)
                if !model.categories.isEmpty {
                    Menu("Update category", systemImage: "arrow.clockwise.circle") {
                        ForEach(model.categories) { category in
                            Button(category.name) { model.update(categoryID: category.id, app: app) }
                        }
                    }
                    .disabled(model.updating != nil)
                }
                Button("Surprise me", systemImage: "dice") {
                    if let pick = NovelLibraryUpdate.surprise(in: model.visible), let id = pick.novel.id {
                        navigate(.novel(id: id))
                    }
                }
                .disabled(model.visible.isEmpty)
                Divider()
                Picker("Sort", selection: $sortRaw) {
                    ForEach(NovelLibrarySort.allCases, id: \.rawValue) { sort in
                        Text(sort.label).tag(sort.rawValue)
                    }
                }
                Divider()
                Button("Import a book", systemImage: "square.and.arrow.down") { importing = true }
                Button("Import from trackers", systemImage: "chart.bar.doc.horizontal") { importingTrackers = true }
                Button("Manage sources", systemImage: "slider.horizontal.3") { navigate(.novelSources) }
            } label: {
                Image(systemName: "ellipsis.circle")
            }
            .accessibilityLabel("Library options")
        }
    }
}

extension NovelLibraryFilter {
    init(sort: NovelLibrarySort) {
        self.init()
        self.sort = sort
    }
}

private struct NovelLibraryCell: View {
    let item: LibraryNovel

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            NovelCoverView(novel: item.novel)
                .overlay(alignment: .bottom) {
                    if item.progress > 0 {
                        NovelProgressBar(value: item.progress).padding(6)
                    }
                }
                .overlay(alignment: .topLeading) {
                    if let badge {
                        Text(badge)
                            .font(.caption2.weight(.bold).monospacedDigit())
                            .dynamicTypeSize(...DynamicTypeSize.xLarge)
                            .lineLimit(1)
                            .foregroundStyle(Color.novelsOnAccent)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(Color.novelsAccent, in: Capsule())
                            .padding(6)
                    }
                }
            Text(item.novel.title)
                .font(.subheadline.weight(.medium))
                .lineLimit(3)
                .multilineTextAlignment(.leading)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
        .accessibilityLabel(accessibilityText)
    }

    /// `62%` for a book, `Ch. 48/312` for a list of chapters.
    private var badge: String? {
        let state = NovelFiles.pageState(of: item.novel, chapters: [], checkFile: false)
        guard item.totalChapters > 0 else {
            // A book with no chapters (a format Yorin does not read) shows its format.
            return state.isBook && item.novel.filePath != nil ? state.badge : nil
        }
        if state.isBook {
            return NovelReadingMath.percentLabel(item.progress)
        }
        return "Ch. \(item.readCount)/\(item.totalChapters)"
    }

    private var accessibilityText: String {
        let isBook = NovelFiles.fileFormat(of: item.novel) != nil
        var parts = [item.novel.title, isBook ? "Book" : item.novel.kind.label]
        if let percent = NovelReadingMath.percentLabel(item.progress) {
            parts.append("\(percent.dropLast()) percent read")
        }
        if item.unread > 0, !isBook {
            parts.append("\(item.unread) unread chapters")
        }
        return parts.joined(separator: ", ")
    }
}

// MARK: - EPUB import

@MainActor
@Observable
final class NovelImportState {
    var error: String?
    var working = false
}

private struct NovelImporterModifier: ViewModifier {
    @Binding var isPresented: Bool
    let state: NovelImportState
    let finished: @MainActor (Int64) -> Void

    @Environment(AppModel.self) private var app

    func body(content: Content) -> some View {
        content
            .fileImporter(
                isPresented: $isPresented,
                allowedContentTypes: LocalImport.novelContentTypes,
                allowsMultipleSelection: true
            ) { result in
                switch result {
                case let .success(urls): Task { await run(urls) }
                case let .failure(error): state.error = error.localizedDescription
                }
            }
            .overlay {
                if state.working {
                    ProgressView("Importing…")
                        .padding(20)
                        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                }
            }
            .alert("Couldn't import", isPresented: Binding(
                get: { state.error != nil },
                set: {
                    if !$0 {
                        state.error = nil
                    }
                }
            )) {} message: {
                Text(state.error ?? "")
            }
    }

    private func run(_ urls: [URL]) async {
        state.working = true
        defer { state.working = false }
        var last: Int64?
        var failures: [String] = []
        for url in urls {
            do {
                let imported = try await NovelImporter.importBook(
                    at: url,
                    database: app.database,
                    books: app.novels.books
                )
                last = imported.novelID
            } catch {
                failures.append("\(url.lastPathComponent): \(error.localizedDescription)")
            }
        }
        if !failures.isEmpty {
            state.error = failures.joined(separator: "\n")
        }
        if let last, urls.count == 1 || failures.isEmpty {
            finished(last)
        }
    }
}

extension View {
    /// The Files picker for EPUBs: copies each into the app, adds it to the library and calls `finished` with the
    /// last one's id.
    func novelImporter(
        isPresented: Binding<Bool>,
        state: NovelImportState,
        finished: @escaping @MainActor (Int64) -> Void
    ) -> some View {
        modifier(NovelImporterModifier(isPresented: isPresented, state: state, finished: finished))
    }
}
