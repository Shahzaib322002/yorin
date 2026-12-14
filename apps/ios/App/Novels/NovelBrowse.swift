import MangaData
import NovelCore
import NovelRuntime
import SwiftUI

/// Opens a listing entry: it becomes a stored novel (not yet in the library) and its page fetches the details.
@MainActor
enum NovelOpener {
    static func open(_ item: NovelItem, sourceID: Int64, app: AppModel) async -> Int64? {
        var record = NovelRecord(sourceID: sourceID, url: item.path, title: item.name)
        record.coverURL = item.cover
        return try? await app.database.networkToLocalNovel(record).id
    }
}

@MainActor
@Observable
final class NovelSourceBrowseModel {
    enum Tab: String, CaseIterable, Identifiable {
        case popular = "Popular"
        case latest = "Latest"
        case search = "Search"

        var id: String {
            rawValue
        }
    }

    let sourceID: Int64
    var tab: Tab = .popular
    var query = ""
    private(set) var items: [NovelItem] = []
    private(set) var loading = false
    private(set) var hasMore = true
    private(set) var failure: NovelFailure?
    private(set) var definitions: [NovelFilterDefinition] = []
    var filterValues: [String: NovelJSON] = [:]
    private(set) var site = ""
    private var page = 1
    private var generation = 0

    init(sourceID: Int64) {
        self.sourceID = sourceID
    }

    var activeFilterCount: Int {
        NovelFilters.changed(filterValues, definitions: definitions).count
    }

    func reload(app: AppModel) async {
        generation += 1
        items = []
        page = 1
        hasMore = true
        failure = nil
        await loadMore(app: app)
    }

    func loadMore(app: AppModel) async {
        guard !loading, hasMore else { return }
        if tab == .search, query.trimmingCharacters(in: .whitespaces).isEmpty {
            hasMore = false
            return
        }
        loading = true
        let mine = generation
        defer {
            if mine == generation {
                loading = false
            }
        }
        do {
            let plugin = try await app.novels.plugin(sourceID: sourceID)
            if definitions.isEmpty, filterValues.isEmpty {
                definitions = NovelFilters.definitions(from: plugin.description.filters)
                for definition in definitions {
                    filterValues[definition.key] = definition.defaultValue
                }
            }
            site = NovelHub.effectiveSite(
                declared: plugin.description.site,
                pluginID: plugin.description.id,
                known: items.prefix(5).map(\.path)
            )
            let fetched: [NovelItem] = switch tab {
            case .popular, .latest:
                try await plugin.popularNovels(
                    page: page,
                    showLatest: tab == .latest,
                    filters: NovelFilters.changed(filterValues, definitions: definitions)
                )
            case .search:
                try await plugin.searchNovels(query, page: page)
            }
            guard mine == generation else { return }
            let known = Set(items.map(\.path))
            let fresh = fetched.filter { !known.contains($0.path) }
            items += fresh
            hasMore = !fresh.isEmpty
            page += 1
            NovelSourceState.shared.record(check: nil, sourceID: sourceID)
        } catch {
            guard mine == generation else { return }
            failure = NovelFailure(error, site: site.isEmpty ? app.novels.effectiveSite(sourceID: sourceID) : site)
            hasMore = false
            NovelSourceState.shared.record(check: failure?.challenge, sourceID: sourceID)
        }
    }
}

/// One plugin's listing: Popular, Latest and Search, with the plugin's filters in a sheet.
struct NovelSourceBrowseView: View {
    let sourceID: Int64

    @Environment(AppModel.self) private var app
    @Environment(\.navigate) private var navigate
    @State private var model: NovelSourceBrowseModel
    @State private var filtering = false
    @State private var settingsOpen = false
    @State private var webPage: WebPage?

    init(sourceID: Int64) {
        self.sourceID = sourceID
        _model = State(initialValue: NovelSourceBrowseModel(sourceID: sourceID))
    }

    var body: some View {
        ScrollView {
            Picker("List", selection: $model.tab) {
                ForEach(NovelSourceBrowseModel.Tab.allCases) { Text($0.rawValue).tag($0) }
            }
            .pickerStyle(.segmented)
            .padding(.horizontal)
            .padding(.vertical, 8)
            results
        }
        .onAppear { BrowseLastUsed.recordNovel(sourceID) }
        .navigationTitle(app.novels.sourceName(id: sourceID))
        .navigationBarTitleDisplayMode(.inline)
        .searchable(text: $model.query, prompt: "Search")
        .onSubmit(of: .search) {
            model.tab = .search
            Task { await model.reload(app: app) }
        }
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                if app.novels.hasSettings(sourceID: sourceID) {
                    Menu {
                        Button {
                            settingsOpen = true
                        } label: {
                            Label("Settings", systemImage: "gearshape")
                        }
                    } label: {
                        Image(systemName: "ellipsis.circle")
                    }
                    .accessibilityLabel("More")
                }
            }
            ToolbarItem(placement: .topBarTrailing) {
                if !model.definitions.isEmpty {
                    Button {
                        filtering = true
                    } label: {
                        Image(systemName: model.activeFilterCount > 0
                            ? "line.3.horizontal.decrease.circle.fill"
                            : "line.3.horizontal.decrease.circle")
                    }
                    .accessibilityLabel("Filters")
                    .accessibilityValue(model.activeFilterCount > 0 ? "\(model.activeFilterCount) active" : "")
                }
            }
        }
        .sheet(isPresented: $filtering) {
            NovelFilterSheet(model: model) { Task { await model.reload(app: app) } }
        }
        .sheet(isPresented: $settingsOpen) {
            NovelPluginSettingsSheet(sourceID: sourceID) {
                Task {
                    await app.novels.reloadPlugin(sourceID: sourceID)
                    await model.reload(app: app)
                }
            }
        }
        .task {
            _ = await app.novels.settingDefinitions(sourceID: sourceID)
            #if DEBUG
                if ProcessInfo.processInfo.arguments.contains("-uitest-novels-settings-open") {
                    try? await Task.sleep(for: .milliseconds(600))
                    settingsOpen = true
                }
            #endif
        }
        .task(id: model.tab) {
            if model.tab != .search || !model.query.isEmpty {
                await model.reload(app: app)
            }
        }
        .webViewSheet(page: $webPage) { await model.reload(app: app) }
        .themedBackground()
    }

    @ViewBuilder
    private var results: some View {
        if model.items.isEmpty, model.loading {
            NovelSkeletonGrid(browse: true)
        } else if let failure = model.failure, model.items.isEmpty {
            NovelErrorView(
                failure: failure,
                retry: { Task { await model.reload(app: app) } },
                openWebView: { webPage = WebPage(url: $0) }
            )
            .padding(.top, 24)
        } else if model.items.isEmpty {
            ContentUnavailableView(
                model.tab == .search ? "Search this source" : "Nothing here",
                systemImage: "magnifyingglass",
                description: Text(model.tab == .search ? "Type a title and press Search." : "This list is empty.")
            )
            .padding(.top, 40)
        } else {
            LazyVGrid(columns: NovelGrid.browseColumns, spacing: 12) {
                ForEach(model.items, id: \.path) { item in
                    Button {
                        Task {
                            if let id = await NovelOpener.open(item, sourceID: model.sourceID, app: app) {
                                navigate(.novel(id: id))
                            }
                        }
                    } label: {
                        VStack(alignment: .leading, spacing: 6) {
                            NovelCoverView(
                                title: item.name,
                                coverURL: item.cover,
                                referer: model.site,
                                lookup: .card(sourceID: model.sourceID, path: item.path, name: item.name)
                            )
                            Text(item.name)
                                .font(.subheadline.weight(.medium))
                                .lineLimit(2)
                                .multilineTextAlignment(.leading)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(item.name)
                    .onAppear {
                        if item.path == model.items.last?.path {
                            Task { await model.loadMore(app: app) }
                        }
                    }
                }
            }
            .padding(.horizontal, 10)
            if model.loading {
                ProgressView().padding(24)
            } else if let failure = model.failure {
                VStack(spacing: 8) {
                    Text(failure.message).font(.footnote).foregroundStyle(Color.novelsMuted)
                    Button("Retry") { Task { await model.reload(app: app) } }
                        .buttonStyle(.bordered)
                        .frame(minHeight: 44)
                }
                .padding(24)
            }
        }
    }
}

/// The plugin's filters: pickers, switches, checkbox groups (include/exclude) and text fields.
struct NovelFilterSheet: View {
    let model: NovelSourceBrowseModel
    let apply: () -> Void

    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Form {
                ForEach(model.definitions) { definition in
                    switch definition.kind {
                    case .picker:
                        Picker(definition.label, selection: stringBinding(definition)) {
                            ForEach(definition.options, id: \.value) { Text($0.label).tag($0.value) }
                        }
                    case .toggle:
                        Toggle(definition.label, isOn: Binding {
                            if case let .bool(value)? = model.filterValues[definition.key] {
                                value
                            } else {
                                false
                            }
                        } set: { model.filterValues[definition.key] = .bool($0) })
                    case .text:
                        TextField(definition.label, text: stringBinding(definition))
                    case .checkbox:
                        Section(definition.label) {
                            ForEach(definition.options, id: \.value) { option in
                                Toggle(option.label, isOn: checkboxBinding(definition, option.value))
                            }
                        }
                    case .excludable:
                        Section(definition.label) {
                            ForEach(definition.options, id: \.value) { option in
                                excludableRow(definition, option)
                            }
                        }
                    }
                }
            }
            .navigationTitle("Filters")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Reset") {
                        for definition in model
                            .definitions {
                            model.filterValues[definition.key] = definition.defaultValue
                        }
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Apply") {
                        dismiss()
                        apply()
                    }
                }
            }
        }
        .presentationDetents([.medium, .large])
    }

    private func stringBinding(_ definition: NovelFilterDefinition) -> Binding<String> {
        Binding {
            model.filterValues[definition.key]?.string ?? definition.defaultValue.string ?? ""
        } set: {
            model.filterValues[definition.key] = .string($0)
        }
    }

    private func list(_ value: NovelJSON?) -> [String] {
        if case let .array(items)? = value {
            return items.compactMap(\.string)
        }
        return []
    }

    private func checkboxBinding(_ definition: NovelFilterDefinition, _ option: String) -> Binding<Bool> {
        Binding {
            list(model.filterValues[definition.key]).contains(option)
        } set: { on in
            var values = list(model.filterValues[definition.key])
            values.removeAll { $0 == option }
            if on {
                values.append(option)
            }
            model.filterValues[definition.key] = .array(values.map(NovelJSON.string))
        }
    }

    /// Off, included, excluded: a tap moves to the next.
    private func excludableRow(_ definition: NovelFilterDefinition, _ option: NovelFilterOption) -> some View {
        let value = model.filterValues[definition.key]
        let included = list(value?["include"]).contains(option.value)
        let excluded = list(value?["exclude"]).contains(option.value)
        return Button {
            var include = list(value?["include"]).filter { $0 != option.value }
            var exclude = list(value?["exclude"]).filter { $0 != option.value }
            if !included, !excluded {
                include.append(option.value)
            } else if included {
                exclude.append(option.value)
            }
            model.filterValues[definition.key] = .object([
                "include": .array(include.map(NovelJSON.string)),
                "exclude": .array(exclude.map(NovelJSON.string)),
            ])
        } label: {
            HStack {
                Text(option.label).foregroundStyle(.primary)
                Spacer()
                Image(systemName: included ? "checkmark.circle.fill" : excluded ? "minus.circle.fill" : "circle")
                    .foregroundStyle(excluded ? .red : included ? .green : .secondary)
            }
            .frame(minHeight: 44)
        }
        .accessibilityValue(included ? "Included" : excluded ? "Excluded" : "Off")
    }
}

// MARK: - Browse tab

/// The Browse tab in the Novels mode: the installed plugins, with Manage sources and Import.
struct NovelBrowseView: View {
    @Environment(AppModel.self) private var app
    @Environment(\.navigate) private var navigate
    @State private var importing = false
    @State private var importState = NovelImportState()
    @State private var settingsFor: Int64?
    @State private var addingServer = false
    @State private var editingServer: BookServer?
    @State private var pickedBook: CatalogBook?
    @State private var pickedGutenberg: BookEntry?
    #if DEBUG
        @State private var debugBook: CatalogBook?
    #endif

    var body: some View {
        List {
            BookDiscoverSections(onPick: { pickedBook = $0 }, onPickGutenberg: { pickedGutenberg = $0 })
            bookServers
            if app.novels.installed.isEmpty, app.novels.started {
                Section {
                    ContentUnavailableView {
                        Label("No sources yet", systemImage: "puzzlepiece.extension")
                    } description: {
                        Text("Add a plugin repository to browse web novels, or import an EPUB or PDF from Files.")
                    } actions: {
                        Button("Add a plugin repo") { navigate(.novelSources) }
                            .buttonStyle(.borderedProminent)
                            .frame(minHeight: 44)
                    }
                    .listRowBackground(Color.clear)
                }
            } else {
                Section("Sources") {
                    ForEach(app.novels.installed.filter { NovelSourceState.shared.isShownInBrowse($0.id) }) { plugin in
                        NovelPluginRow(
                            name: plugin.name,
                            detail: "\(SourceSections.languageName(plugin.lang)) · v\(plugin.version)",
                            iconURL: plugin.iconURL,
                            bookFiles: app.novels.offersBookFiles(sourceID: plugin.id),
                            action: nil,
                            busy: false,
                            openValue: .novelSource(id: plugin.id),
                            settings: { settingsFor = plugin.id },
                            perform: {}
                        )
                        .task { _ = await app.novels.settingDefinitions(sourceID: plugin.id) }
                    }
                }
                .themedRows()
            }
            if !app.novels.corrupt.isEmpty {
                Section("Needs attention") {
                    ForEach(app.novels.corrupt) { plugin in
                        Label(
                            "\(plugin.name) changed on disk. Reinstall it in Manage sources.",
                            systemImage: "exclamationmark.triangle"
                        )
                        .font(.footnote)
                        .foregroundStyle(.orange)
                    }
                }
                .themedRows()
            }
            Section {
                NavigationLink(value: Route.novelSources) {
                    Label("Extensions", systemImage: "puzzlepiece.extension").frame(minHeight: 44)
                }
                Button {
                    importing = true
                } label: {
                    Label("Import an EPUB or PDF", systemImage: "square.and.arrow.down").frame(minHeight: 44)
                }
            }
            .themedRows()
        }
        .listStyle(.insetGrouped)
        .themedBackground()
        .navigationTitle("Browse")
        .extensionsButton(mode: .novels)
        .task { await app.novels.refresh() }
        .novelSettingsSheet($settingsFor)
        .novelImporter(isPresented: $importing, state: importState) { id in
            MediaModeStore.shared.libraryChanged()
            navigate(.novel(id: id))
        }
        .sheet(isPresented: $addingServer) { BookServerSheet() }
        .sheet(item: $pickedBook) { BookSheet(book: $0) }
        .sheet(item: $pickedGutenberg) { BookPublicationSheet(entry: $0, context: .gutenberg) }
        .sheet(item: $editingServer) { server in BookServerSheet(editing: server) }
        #if DEBUG
            // Screenshots: `-uitest-novels-book` opens a book's sheet, `-uitest-novels-findcopy` its Find a copy.
            .sheet(item: $debugBook) { book in
                BookSheet(book: book)
            }
            .task {
                let arguments = ProcessInfo.processInfo.arguments
                if arguments.contains("-uitest-novels-addserver") {
                    try? await Task.sleep(for: .seconds(2))
                    addingServer = true
                }
                guard arguments.contains("-uitest-novels-book") || arguments.contains("-uitest-novels-findcopy") else {
                    return
                }
                try? await Task.sleep(for: .seconds(2))
                debugBook = CatalogBook(
                    title: "Frankenstein; Or, The Modern Prometheus",
                    authors: ["Mary Shelley"],
                    year: 1818,
                    description: "A young scientist builds a creature and cannot bear what he has made.",
                    openLibrary: "OL450063W"
                )
            }
        #endif
    }

    /// Project Gutenberg (built in) and the user's book servers (OPDS catalogs).
    private var bookServers: some View {
        Section {
            NavigationLink(value: Route.gutenberg) {
                BookServerRow(
                    symbol: "text.book.closed.fill",
                    name: "Project Gutenberg",
                    subtitle: "Free public-domain books"
                )
            }
            ForEach(app.novels.servers.servers) { server in
                NavigationLink(value: Route.bookServer(sourceID: server.sourceID)) {
                    BookServerRow(symbol: server.preset.symbol, name: server.name, subtitle: server.preset.title)
                }
                .swipeActions {
                    Button("Remove", role: .destructive) { app.novels.servers.remove(server) }
                    Button("Edit") { editingServer = server }
                        .tint(.blue)
                }
            }
            Button {
                addingServer = true
            } label: {
                Label("Add a book server", systemImage: "plus").frame(minHeight: 44)
            }
        } header: {
            Text("Book servers")
        } footer: {
            Text("Calibre-Web, Kavita, Komga, Standard Ebooks and other OPDS catalogs.")
        }
        .themedRows()
    }
}

struct BookServerRow: View {
    let symbol: String
    let name: String
    let subtitle: String

    var body: some View {
        HStack(spacing: 12) {
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(Color.novelsAccent.opacity(0.2))
                .frame(width: 36, height: 36)
                .overlay {
                    Image(systemName: symbol).foregroundStyle(Color.novelsAccentText)
                }
            VStack(alignment: .leading, spacing: 2) {
                Text(name).font(.body)
                Text(subtitle).font(.caption).foregroundStyle(Color.novelsMuted)
            }
        }
        .frame(minHeight: 44)
        .accessibilityElement(children: .combine)
    }
}

struct NovelSourceRow: View {
    let name: String
    let subtitle: String
    let iconURL: String?

    var body: some View {
        HStack(spacing: 12) {
            SourceIcon(name: name, url: iconURL.flatMap(URL.init(string:)), size: 44)
            VStack(alignment: .leading, spacing: 3) {
                Text(name).font(.body).lineLimit(1)
                if !subtitle.isEmpty {
                    Text(subtitle).font(.caption).foregroundStyle(.secondary).lineLimit(2)
                }
            }
        }
        .frame(minHeight: 44)
        .accessibilityElement(children: .combine)
    }
}
