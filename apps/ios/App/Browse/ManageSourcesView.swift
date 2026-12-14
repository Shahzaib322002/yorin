import AixRuntime
import ExtensionRuntime
import MangaData
import MediaRuntime
import SourceRuntime
import SwiftUI

/// Loads what the Manage sources page lists for one mode and removes items, from every store that holds them:
/// manga repositories and source lists, installed extensions and Aidoku sources, Suwayomi servers; media repositories
/// and sources, Stremio add-ons, plugin repositories, Jellyfin/Emby servers and shared folders.
@MainActor
@Observable
final class ManageSourcesStore {
    private(set) var items: [ManagedSourceItem] = []
    /// Library titles per source ID, for the "in library" notes.
    private(set) var libraryCounts: [Int64: Int] = [:]
    private(set) var loading = false
    private(set) var removing = false
    var error: String?

    func load(mode: MediaMode, app: AppModel, preferences: AppPreferences) async {
        loading = true
        defer { loading = false }
        if mode == .manga {
            items = await mangaItems(app: app, preferences: preferences)
            let library = await (try? app.database.library()) ?? []
            libraryCounts = Dictionary(grouping: library, by: \.manga.source).mapValues(\.count)
        } else {
            items = await mediaItems(mode: mode, app: app)
            let library = await (try? app.database.mediaLibrary()) ?? []
            libraryCounts = Dictionary(grouping: library, by: \.media.sourceID).mapValues(\.count)
        }
    }

    // MARK: Manga

    private func mangaItems(app: AppModel, preferences: AppPreferences) async -> [ManagedSourceItem] {
        var items: [ManagedSourceItem] = []
        for url in preferences.extensionRepositories {
            items.append(repository(.mangaRepository(url: url, aidoku: false), url: url, format: "JavaScript"))
        }
        for url in AidokuSourceLists.shared.urls {
            items.append(repository(.mangaRepository(url: url, aidoku: true), url: url, format: "Aidoku"))
        }
        for installed in await app.extensions.installedExtensions() {
            items.append(ManagedSourceItem(
                kind: .mangaPackage(entryID: "js:\(installed.info.pkg)"),
                section: .sources,
                title: installed.info.name,
                subtitle: [
                    SourceSections.languageName(installed.info.lang),
                    installed.info.versionName,
                    AppModel.repositoryLabel(installed.repository),
                ].joined(separator: " · "),
                iconURL: installed.iconURL,
                repository: installed.repository.absoluteString,
                sourceIDs: installed.sources.map(\.id)
            ))
        }
        for broken in await app.extensions.brokenExtensions() {
            items.append(ManagedSourceItem(
                kind: .mangaPackage(entryID: "js:\(broken.pkg)"),
                section: .sources,
                title: broken.pkg,
                subtitle: broken.reason,
                isBroken: true
            ))
        }
        for installed in await app.aidoku.installedSources() {
            items.append(ManagedSourceItem(
                kind: .mangaPackage(entryID: "aix:\(installed.entry.id)"),
                section: .sources,
                title: installed.entry.name,
                subtitle: [
                    SourceSections.languageName(installed.entry.lang),
                    "Aidoku v\(installed.entry.version)",
                    installed.list.map(AppModel.repositoryLabel) ?? "Installed from a file",
                ].joined(separator: " · "),
                iconURL: installed.source.iconURL,
                repository: installed.list?.absoluteString,
                sourceIDs: [installed.source.id]
            ))
        }
        for broken in await app.aidoku.brokenSources() {
            items.append(ManagedSourceItem(
                kind: .mangaPackage(entryID: "aix:\(broken.id)"),
                section: .sources,
                title: broken.id,
                subtitle: broken.reason,
                isBroken: true
            ))
        }
        let suwayomiSources = app.sources.compactMap { $0 as? SuwayomiSource }
        for server in app.suwayomi.servers {
            let ids = suwayomiSources.filter { $0.serverID == server.serverID }.map(\.id)
            items.append(ManagedSourceItem(
                kind: .suwayomiServer(server.serverID),
                section: .servers,
                title: server.name,
                subtitle: "\(server.subtitle) · \(ids.count) source\(ids.count == 1 ? "" : "s")",
                systemImage: "server.rack",
                sourceIDs: ids
            ))
        }
        return items
    }

    private func repository(_ kind: ManagedSourceItem.Kind, url: String, format: String) -> ManagedSourceItem {
        ManagedSourceItem(
            kind: kind,
            section: .repositories,
            title: URL(string: url).map(AppModel.repositoryLabel) ?? url,
            subtitle: "\(format) · \(url)",
            systemImage: format == "Aidoku" ? "shippingbox" : "curlybraces"
        )
    }

    // MARK: Media

    private func mediaItems(mode: MediaMode, app: AppModel) async -> [ManagedSourceItem] {
        let hub = app.media
        await hub.start()
        await hub.stremio.start()
        var items: [ManagedSourceItem] = []
        for repo in await (try? hub.manager.repositories()) ?? [] {
            let label = URL(string: repo.url).map(AppModel.repositoryLabel) ?? repo.url
            items.append(ManagedSourceItem(
                kind: .mediaRepository(url: repo.url),
                section: .repositories,
                title: repo.name.isEmpty ? label : repo.name,
                subtitle: "\(MediaRepoInput.formatLabel(repo.kind)) · \(repo.url)",
                systemImage: "list.bullet.rectangle"
            ))
        }
        for source in hub.sources(for: mode) {
            items.append(ManagedSourceItem(
                kind: .mediaSource(source.id),
                section: .sources,
                title: source.name,
                subtitle: [
                    SourceSections.languageName(source.lang),
                    "v\(source.version)",
                    AppModel.repositoryLabel(source.repository),
                ].joined(separator: " · "),
                iconURL: source.iconURL,
                repository: source.repository.absoluteString,
                sourceIDs: [source.id]
            ))
        }
        for broken in hub.broken {
            items.append(ManagedSourceItem(
                kind: .mediaSource(broken.id),
                section: .sources,
                title: broken.name,
                subtitle: broken.reason,
                isBroken: true
            ))
        }
        for addon in hub.stremio.addons {
            items.append(ManagedSourceItem(
                kind: .stremioAddon(key: addon.key),
                section: .addons,
                title: addon.name,
                subtitle: ["Stremio", addon.servesLine].filter { !$0.isEmpty }.joined(separator: " · "),
                systemImage: "puzzlepiece.extension.fill",
                enabled: addon.ref.enabled
            ))
        }
        for repo in hub.plugins.repos {
            let name = hub.plugins.manifest(repo)?.name ?? URL(string: repo.url).map(AppModel.repositoryLabel) ?? repo
                .url
            items.append(ManagedSourceItem(
                kind: .pluginRepository(url: repo.url),
                section: .addons,
                title: name,
                subtitle: "Plugins · \(repo.providers.count) provider\(repo.providers.count == 1 ? "" : "s")",
                systemImage: "puzzlepiece.fill"
            ))
        }
        for server in hub.jellyfin.servers {
            items.append(ManagedSourceItem(
                kind: .jellyfinServer(server.sourceID),
                section: .servers,
                title: server.name,
                subtitle: server.subtitle,
                systemImage: "server.rack",
                sourceIDs: [server.sourceID]
            ))
        }
        for share in hub.shares.shares {
            items.append(ManagedSourceItem(
                kind: .share(share.sourceID),
                section: .servers,
                title: share.name,
                subtitle: share.subtitle,
                systemImage: "folder.fill",
                sourceIDs: [share.sourceID]
            ))
        }
        return items
    }

    // MARK: Changes

    /// Removes the items in order (sources before their repositories), then re-reads the app's sources and the list.
    func remove(_ plan: [ManagedSourceItem], mode: MediaMode, app: AppModel, preferences: AppPreferences) async {
        removing = true
        defer { removing = false }
        var failures: [String] = []
        for item in plan {
            do {
                try await remove(item, app: app, preferences: preferences)
            } catch {
                failures.append("\(item.title): \(error.localizedDescription)")
            }
        }
        await app.refreshSources()
        await app.media.refresh()
        error = failures.isEmpty ? nil : failures.joined(separator: "\n")
        Haptics.play(failures.isEmpty ? .success : .failure)
        await load(mode: mode, app: app, preferences: preferences)
    }

    private func remove(_ item: ManagedSourceItem, app: AppModel, preferences: AppPreferences) async throws {
        switch item.kind {
        case let .mangaRepository(url, aidoku):
            if aidoku {
                AidokuSourceLists.shared.urls.removeAll { ManageSourcesLogic.sameRepository($0, url) }
            } else {
                preferences.extensionRepositories.removeAll { ManageSourcesLogic.sameRepository($0, url) }
            }
        case let .mangaPackage(entryID):
            if entryID.hasPrefix("js:") {
                try await app.extensions.uninstall(pkg: String(entryID.dropFirst(3)))
            } else if entryID.hasPrefix("aix:") {
                try await app.aidoku.uninstall(id: String(entryID.dropFirst(4)))
            }
        case let .suwayomiServer(id):
            if let server = app.suwayomi.server(id) {
                await app.suwayomi.remove(server)
            }
        case let .mediaRepository(url):
            if let address = URL(string: url) {
                try await app.media.manager.removeRepository(address)
            }
        case let .mediaSource(id):
            try await app.media.manager.uninstall(id)
        case let .stremioAddon(key):
            if let addon = app.media.stremio.addons.first(where: { $0.key == key }) {
                await app.media.stremio.remove(addon)
            }
        case let .pluginRepository(url):
            app.media.plugins.remove(url)
        case let .jellyfinServer(id):
            if let server = app.media.jellyfin.server(id) {
                await app.media.jellyfin.remove(server)
            }
        case let .share(id):
            if let share = app.media.shares.share(id) {
                app.media.shares.remove(share)
            }
        }
    }

    func setEnabled(_ item: ManagedSourceItem, _ enabled: Bool, app: AppModel) async {
        guard case let .stremioAddon(key) = item.kind,
              let addon = app.media.stremio.addons.first(where: { $0.key == key }) else { return }
        await app.media.stremio.setEnabled(addon, enabled)
        if let index = items.firstIndex(where: { $0.kind == item.kind }) {
            items[index].enabled = enabled
        }
    }
}

/// Manage sources: one place for every repository, installed source, add-on and server, by Manga / Anime /
/// Movies & TV. Search, counts per section, long sections collapsed, swipe or long-press to remove, and Edit to
/// remove several at once.
struct ManageSourcesView: View {
    @Environment(AppModel.self) private var app
    @Environment(AppPreferences.self) private var preferences
    @Environment(\.navigate) private var navigate
    @Environment(\.palette) private var palette
    @State private var mode: MediaMode
    @State private var store = ManageSourcesStore()
    @State private var query = ""
    /// Sections the user opened or closed, against their default.
    @State private var flipped: Set<ManagedSourceItem.Section> = []
    /// Repository groups the user opened or closed, against their default (in memory only).
    @State private var flippedGroups: Set<String> = []
    @State private var editMode: EditMode = .inactive
    @State private var selection: Set<ManagedSourceItem.Kind> = []
    @State private var pending: [ManagedSourceItem]?

    /// Inside the Extensions page: its tab picks the kind and it has the title.
    private let embedded: Bool

    init(mode: MediaMode = .manga, embedded: Bool = false) {
        _mode = State(initialValue: mode)
        self.embedded = embedded
    }

    private var groups: [(section: ManagedSourceItem.Section, items: [ManagedSourceItem])] {
        ManageSourcesLogic.grouped(ManageSourcesLogic.filter(store.items, query: query))
    }

    private var searching: Bool {
        !query.trimmingCharacters(in: .whitespaces).isEmpty
    }

    /// The installed section's groups, built from the filtered rows (names come from every repository).
    private func sourceGroups(_ items: [ManagedSourceItem]) -> [ManageSourcesLogic.SourceGroup] {
        ManageSourcesLogic.repositoryGroups(items, repositories: store.items.filter(\.isRepository))
    }

    /// Rows on screen: not those inside a collapsed group.
    private var visibleItems: [ManagedSourceItem] {
        groups.flatMap { group -> [ManagedSourceItem] in
            guard group.section == .sources else { return group.items }
            let sourceGroups = sourceGroups(group.items)
            let headerless = sourceGroups.count == 1
                && sourceGroups[0].items.count <= ManageSourcesLogic.groupCollapseThreshold
            return sourceGroups.flatMap { sourceGroup in
                headerless || ManageSourcesLogic.isExpanded(group: sourceGroup, searching: searching, flipped: flippedGroups)
                    ? sourceGroup.items : []
            }
        }
    }

    var body: some View {
        List(selection: $selection) {
            if !embedded {
                Section {
                    Picker("Kind", selection: $mode) {
                        ForEach(MediaMode.allCases) { mode in
                            Text(mode.title).tag(mode)
                        }
                    }
                    .pickerStyle(.segmented)
                    .listRowInsets(EdgeInsets())
                    .listRowBackground(Color.clear)
                    .disabled(editMode.isEditing)
                }
            }
            if let error = store.error {
                Section {
                    Label(error, systemImage: "exclamationmark.triangle").font(.footnote).foregroundStyle(.red)
                }
                .themedRows()
            }
            ForEach(groups, id: \.section) { group in
                if group.section == .sources {
                    installedSection(group.items)
                } else {
                    section(group.section, group.items)
                }
            }
            if !store.loading, groups.isEmpty {
                Section {
                    ContentUnavailableView {
                        Label(query.isEmpty ? "Nothing added yet" : "No results", systemImage: "shippingbox")
                    } description: {
                        Text(query.isEmpty
                            ? "Repositories, sources and servers you add show up here."
                            : "Nothing matches “\(query)”.")
                    } actions: {
                        if query.isEmpty {
                            Button("Add sources") { openAddPage() }
                                .buttonStyle(.borderedProminent)
                        }
                    }
                    .listRowBackground(Color.clear)
                }
            }
        }
        .environment(\.editMode, $editMode)
        .themedBackground()
        .overlay {
            if store.loading, store.items.isEmpty {
                ProgressView()
            }
        }
        .searchable(text: $query, prompt: "Search \(mode.title.lowercased()) sources")
        .modifier(ManageTitle(embedded: embedded))
        .toolbar { toolbar }
        .safeAreaInset(edge: .bottom) {
            if editMode.isEditing {
                Button(role: .destructive) {
                    pending = store.items.filter { selection.contains($0.kind) }
                } label: {
                    Text(selection.isEmpty ? "Select items to remove" : "Remove \(selection.count)")
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 6)
                }
                .buttonStyle(.borderedProminent)
                .tint(.red)
                .disabled(selection.isEmpty || store.removing)
                .padding()
            }
        }
        .overlay {
            if store.removing {
                ProgressView("Removing…")
                    .padding()
                    .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12))
            }
        }
        .confirmationDialog(
            pending.map(ManageSourcesLogic.title) ?? "",
            isPresented: Binding(get: { pending != nil }, set: {
                if !$0 {
                    pending = nil
                }
            }),
            titleVisibility: .visible,
            presenting: pending
        ) { items in
            confirmationButtons(items)
        } message: { items in
            Text(confirmationMessage(items))
        }
        .task(id: mode) {
            selection = []
            await reload()
        }
        .onChange(of: editMode.isEditing) { _, editing in
            if !editing {
                selection = []
            }
        }
    }

    @ToolbarContentBuilder
    private var toolbar: some ToolbarContent {
        ToolbarItem(placement: .topBarTrailing) {
            Button(editMode.isEditing ? "Done" : "Edit") {
                withAnimation { editMode = editMode.isEditing ? .inactive : .active }
            }
            .disabled(store.items.isEmpty && !editMode.isEditing)
        }
        if !editMode.isEditing {
            ToolbarItem(placement: .topBarTrailing) {
                Button { openAddPage() } label: { Image(systemName: "plus") }
                    .accessibilityLabel("Add sources")
            }
        } else {
            ToolbarItem(placement: .topBarLeading) {
                let visible = visibleItems.map(\.kind)
                if !visible.isEmpty, Set(visible).isSubset(of: selection) {
                    Button("Deselect all") { selection = [] }
                } else {
                    Button("Select all") { selection = Set(visible) }
                }
            }
        }
    }

    // MARK: Sections

    @ViewBuilder
    private func section(_ section: ManagedSourceItem.Section, _ items: [ManagedSourceItem]) -> some View {
        let searching = !query.trimmingCharacters(in: .whitespaces).isEmpty
        let collapsedByDefault = ManageSourcesLogic.startsCollapsed(count: items.count, searching: searching)
        let expanded = collapsedByDefault == flipped.contains(section)
        Section {
            if expanded {
                ForEach(items) { item in
                    row(item).tag(item.kind)
                }
            }
        } header: {
            Button {
                withAnimation(.snappy) {
                    if flipped.contains(section) {
                        flipped.remove(section)
                    } else {
                        flipped.insert(section)
                    }
                }
            } label: {
                HStack {
                    CountedHeader(title: section.title, count: items.count)
                    Spacer()
                    Image(systemName: "chevron.right")
                        .font(.caption.weight(.semibold))
                        .rotationEffect(.degrees(expanded ? 90 : 0))
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityHint(expanded ? "Collapses the section" : "Expands the section")
        } footer: {
            if expanded {
                footer(section)
            }
        }
        .themedRows()
    }

    /// Installed sources under their repository; a lone small group has no header.
    private func installedSection(_ items: [ManagedSourceItem]) -> some View {
        let groups = sourceGroups(items)
        let headerless = groups.count == 1 && groups[0].items.count <= ManageSourcesLogic.groupCollapseThreshold
        return Section {
            ForEach(groups) { group in
                let expanded = headerless || ManageSourcesLogic.isExpanded(
                    group: group, searching: searching, flipped: flippedGroups
                )
                if !headerless {
                    groupHeader(group, expanded: expanded)
                }
                if expanded {
                    ForEach(group.items) { item in
                        row(item).tag(item.kind)
                    }
                }
            }
        } header: {
            CountedHeader(title: ManagedSourceItem.Section.sources.title, count: items.count)
        }
        .themedRows()
    }

    private func groupHeader(_ group: ManageSourcesLogic.SourceGroup, expanded: Bool) -> some View {
        Button {
            guard !searching else { return }
            withAnimation(.snappy) {
                if flippedGroups.contains(group.id) {
                    flippedGroups.remove(group.id)
                } else {
                    flippedGroups.insert(group.id)
                }
            }
        } label: {
            HStack {
                CountedHeader(title: group.title, count: group.items.count)
                    .font(.subheadline.weight(.semibold))
                Spacer()
                Image(systemName: "chevron.right")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .rotationEffect(.degrees(expanded ? 90 : 0))
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityHint(expanded ? "Collapses the group" : "Expands the group")
    }

    @ViewBuilder
    private func footer(_ section: ManagedSourceItem.Section) -> some View {
        switch (section, mode) {
        case (.repositories, .manga):
            Text("Removing a repository can also remove the sources installed from it.")
        case (.repositories, _):
            Text("Media repositories are shared by Anime and Movies & TV.")
        case (.servers, .manga):
            Text("Removing a server removes its sources from your lists. Library titles stay.")
        case (.servers, _), (.addons, _):
            Text("Shared by Anime and Movies & TV.")
        default:
            EmptyView()
        }
    }

    // MARK: Rows

    @ViewBuilder
    private func row(_ item: ManagedSourceItem) -> some View {
        let label = ManagedSourceRow(
            item: item,
            libraryCount: ManageSourcesLogic.libraryCount([item], counts: store.libraryCounts),
            installedCount: item.isRepository ? ManageSourcesLogic.sources(of: item, in: store.items).count : nil
        ) {
            if !editMode.isEditing {
                toggle(for: item)
            }
        }
        Group {
            if !editMode.isEditing, let route = route(for: item) {
                NavigationLink(value: route) { label }
            } else if !editMode.isEditing, case .pluginRepository = item.kind {
                NavigationLink { NuvioPluginsView() } label: { label }
            } else {
                label
            }
        }
        .swipeActions(edge: .trailing) {
            Button("Remove", systemImage: "trash", role: .destructive) { pending = [item] }
        }
        .contextMenu { contextMenu(item) }
    }

    @ViewBuilder
    private func toggle(for item: ManagedSourceItem) -> some View {
        if let enabled = item.enabled {
            Toggle("Enabled", isOn: Binding(
                get: { enabled },
                set: { on in Task { await store.setEnabled(item, on, app: app) } }
            ))
            .labelsHidden()
            .tint(palette.primary)
        } else if case .mangaPackage = item.kind, !item.sourceIDs.isEmpty {
            Toggle("Shown in Browse", isOn: Binding(
                get: { !item.sourceIDs.allSatisfy { preferences.hiddenSources.contains(String($0)) } },
                set: { shown in
                    for id in item.sourceIDs {
                        if shown {
                            preferences.hiddenSources.remove(String(id))
                        } else {
                            preferences.hiddenSources.insert(String(id))
                        }
                    }
                }
            ))
            .labelsHidden()
            .tint(palette.primary)
        }
    }

    @ViewBuilder
    private func contextMenu(_ item: ManagedSourceItem) -> some View {
        if let route = route(for: item) {
            Button(item.section == .servers ? "Open" : "Settings", systemImage: "gearshape") { navigate(route) }
        }
        if let url = item.repositoryURL {
            Button("Copy URL", systemImage: "doc.on.doc") { UIPasteboard.general.string = url }
        }
        if mode == .manga, let sourceID = migrationSource(item) {
            Button("Migrate library titles", systemImage: "arrow.left.arrow.right") {
                navigate(.sourceMigration(id: sourceID))
            }
        }
        Button(item.isRepository ? "Remove repository" : "Remove", systemImage: "trash", role: .destructive) {
            pending = [item]
        }
    }

    /// Where tapping a row goes: its settings, or a server's page.
    private func route(for item: ManagedSourceItem) -> Route? {
        switch item.kind {
        case .mangaPackage:
            guard !item.isBroken, let id = item.sourceIDs.first else { return nil }
            return .sourceSettings(id: id)
        case let .suwayomiServer(id):
            return .suwayomiServer(id: id)
        case let .mediaSource(id):
            guard !item.isBroken, app.media.source(id: id)?.hasSettings == true else { return nil }
            return .mediaSourceSettings(id: id)
        case let .stremioAddon(key):
            return .stremioAddon(key: key)
        case let .jellyfinServer(id):
            return .mediaServer(sourceID: id)
        case let .share(id):
            return .mediaShare(sourceID: id, path: "")
        case .mangaRepository, .mediaRepository, .pluginRepository:
            return nil
        }
    }

    /// The first of the item's (or its repository's) sources with library titles.
    private func migrationSource(_ item: ManagedSourceItem) -> Int64? {
        let covered = item.isRepository ? ManageSourcesLogic.sources(of: item, in: store.items) : [item]
        return covered.flatMap(\.sourceIDs).first { (store.libraryCounts[$0] ?? 0) > 0 }
    }

    // MARK: Removing

    @ViewBuilder
    private func confirmationButtons(_ items: [ManagedSourceItem]) -> some View {
        let extra = ManageSourcesLogic.extraSources(of: items, in: store.items)
        if extra.isEmpty {
            Button(items.count == 1 ? "Remove" : "Remove \(items.count) items", role: .destructive) {
                remove(items, includeSources: false)
            }
        } else {
            Button(
                "Remove and its \(extra.count) installed source\(extra.count == 1 ? "" : "s")",
                role: .destructive
            ) {
                remove(items, includeSources: true)
            }
            Button("Remove, keep the sources") {
                remove(items, includeSources: false)
            }
        }
        if mode == .manga, items.count == 1, let sourceID = migrationSource(items[0]) {
            Button("Migrate library titles first") { navigate(.sourceMigration(id: sourceID)) }
        }
        Button("Cancel", role: .cancel) {}
    }

    private func confirmationMessage(_ items: [ManagedSourceItem]) -> String {
        let extra = ManageSourcesLogic.extraSources(of: items, in: store.items)
        var lines: [String] = []
        if !extra.isEmpty {
            let names = extra.prefix(3).map(\.title).joined(separator: ", ")
            let more = extra.count > 3 ? " and \(extra.count - 3) more" : ""
            lines.append("Also remove its installed sources (\(names)\(more))?")
        }
        let all = ManageSourcesLogic.removal(of: items, in: store.items, includeSources: true)
        let titles = ManageSourcesLogic.libraryCount(all, counts: store.libraryCounts)
        if titles > 0 {
            let migrate = mode == .manga ? " and can be migrated to another source" : ""
            lines.append(
                "\(titles) title\(titles == 1 ? "" : "s") in your library use \(all.count == 1 ? "this" : "these"). "
                    + "They stay in your library\(migrate)."
            )
        }
        if items.contains(where: { $0.section == .servers }) {
            lines.append("The server's sources leave your lists; its password is forgotten.")
        }
        return lines.isEmpty ? "This can't be undone, but you can add it again later." : lines.joined(separator: "\n\n")
    }

    private func remove(_ items: [ManagedSourceItem], includeSources: Bool) {
        let plan = ManageSourcesLogic.removal(of: items, in: store.items, includeSources: includeSources)
        pending = nil
        Task {
            await store.remove(plan, mode: mode, app: app, preferences: preferences)
            selection = []
            if store.items.isEmpty {
                editMode = .inactive
            }
        }
    }

    // MARK: Helpers

    private func reload() async {
        await store.load(mode: mode, app: app, preferences: preferences)
    }

    /// The pages things are added on: manga Sources, or the media Sources hub.
    private func openAddPage() {
        navigate(mode == .manga ? .mangaSources : .mediaSourcesHub)
    }
}

/// A row: icon, name, what it is and where from, library use, and an optional toggle.
private struct ManagedSourceRow<Accessory: View>: View {
    let item: ManagedSourceItem
    let libraryCount: Int
    let installedCount: Int?
    @ViewBuilder let accessory: () -> Accessory

    var body: some View {
        HStack(spacing: 12) {
            if let systemImage = item.systemImage {
                SettingsIcon(systemImage: systemImage, color: color, size: 32)
            } else {
                SourceIcon(name: item.title, url: item.iconURL, size: 32)
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(item.title).lineLimit(1)
                Text(item.subtitle)
                    .font(.caption)
                    .foregroundStyle(item.isBroken ? Color.orange : .secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                let notes = notes
                if !notes.isEmpty {
                    Text(notes).font(.caption2.weight(.semibold)).foregroundStyle(.secondary)
                }
            }
            Spacer(minLength: 4)
            accessory()
        }
        .padding(.vertical, 1)
    }

    private var notes: String {
        var parts: [String] = []
        if let installedCount, installedCount > 0 {
            parts.append("\(installedCount) installed")
        }
        if libraryCount > 0 {
            parts.append("\(libraryCount) in library")
        }
        if item.isBroken {
            parts.append("Can't be loaded")
        }
        return parts.joined(separator: " · ")
    }

    private var color: Color {
        switch item.section {
        case .repositories: .blue
        case .sources: .orange
        case .addons: .purple
        case .servers: .teal
        }
    }
}

/// "Manage sources" as the page's title, unless the Extensions page already has its own.
private struct ManageTitle: ViewModifier {
    let embedded: Bool

    func body(content: Content) -> some View {
        if embedded {
            content
        } else {
            content.navigationTitle("Manage sources").navigationBarTitleDisplayMode(.inline)
        }
    }
}
