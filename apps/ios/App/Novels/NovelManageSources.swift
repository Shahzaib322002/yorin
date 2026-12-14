// swiftlint:disable file_length type_body_length line_length multiple_closures_with_trailing_closure
import MangaData
import NovelCore
import NovelRuntime
import SwiftUI

@MainActor
@Observable
final class NovelSourcesModel {
    private(set) var repos: [NovelSourceRepoRecord] = []
    private(set) var indexes: [NovelRepoIndex] = []
    private(set) var failures: [String: String] = [:]
    private(set) var updates: [String: NovelRepoEntry] = [:]
    private(set) var loading = true
    private(set) var busy: Set<String> = []
    /// Novels in the library per source ID.
    private(set) var libraryCounts: [Int64: Int] = [:]
    var error: String?
    /// The address of the browser check behind `error`, and the plugin whose install it stopped (retried after it).
    var errorCheck: (url: URL, install: NovelRepoEntry?)?
    /// The browser check each failing repository shows, by repository address.
    private(set) var checks: [String: URL] = [:]

    func load(app: AppModel) async {
        loading = true
        defer { loading = false }
        await app.novels.refresh()
        let library = await (try? app.database.novelLibrary()) ?? []
        libraryCounts = Dictionary(grouping: library, by: \.novel.sourceID).mapValues(\.count)
        repos = await (try? app.novels.manager.repositories()) ?? []
        var indexes: [NovelRepoIndex] = []
        var failures: [String: String] = [:]
        var checks: [String: URL] = [:]
        for repo in repos {
            guard let url = URL(string: repo.url) else { continue }
            do {
                try await indexes.append(app.novels.manager.fetchIndex(url))
            } catch {
                failures[repo.url] = error.localizedDescription
                if let check = NovelFailure(error, site: repo.url).challenge {
                    checks[repo.url] = check
                }
            }
        }
        self.checks = checks
        self.indexes = indexes
        self.failures = failures
        updates = Dictionary(
            NovelPluginStore.updates(installed: app.novels.installed, indexes: indexes)
                .map { ($0.installed.pluginID, $0.available) },
            uniquingKeysWith: { first, _ in first }
        )
    }

    func addRepository(_ text: String, app: AppModel) async -> Bool {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let url = URL(string: trimmed), url.scheme == "https" || url.scheme == "http", url.host != nil else {
            error = "Enter the address of a plugin repository (https://…/plugins.json)."
            return false
        }
        do {
            try await app.novels.manager.addRepository(url)
            await load(app: app)
            return true
        } catch {
            // A repository behind a browser check is saved anyway: its row offers the check.
            self.error = error.localizedDescription
            errorCheck = NovelFailure(error, site: trimmed).challenge.map { ($0, nil) }
            if errorCheck != nil {
                await load(app: app)
            }
            return false
        }
    }

    func removeRepository(_ repo: NovelSourceRepoRecord, app: AppModel) async {
        guard let url = URL(string: repo.url) else { return }
        try? await app.novels.manager.removeRepository(url)
        await load(app: app)
    }

    func install(_ entry: NovelRepoEntry, app: AppModel) async {
        busy.insert(entry.pluginID)
        defer { busy.remove(entry.pluginID) }
        do {
            _ = try await app.novels.manager.install(entry)
            await load(app: app)
        } catch {
            self.error = "\(entry.name): \(error.localizedDescription)"
            errorCheck = NovelFailure(error, site: entry.scriptURL.absoluteString).challenge.map { ($0, entry) }
        }
    }

    func uninstall(_ plugin: InstalledNovelPlugin, app: AppModel) async {
        do {
            try await app.novels.manager.uninstall(plugin)
        } catch {
            self.error = error.localizedDescription
        }
        await load(app: app)
    }
}

/// Novel sources, laid out as the approved design: a count line, search, Installed / Available / Repos filter, an
/// updates banner, then cards of rows (icon, name with a WEB NOVELS or BOOK FILES badge, meta, gear), the repositories
/// and a note that Yorin ships none. Lives in the Extensions page's Novels tab.
struct NovelManageSourcesView: View {
    enum Part: String, CaseIterable, Identifiable {
        case installed = "Installed"
        case available = "Available"
        case repos = "Repos"

        var id: String {
            rawValue
        }
    }

    @Environment(AppModel.self) private var app
    @Environment(\.palette) private var palette
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.navigate) private var navigate
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var model = NovelSourcesModel()
    @State private var adding = false
    @State private var address = ""
    @State private var query = ""
    @State private var part = Part.installed
    @State private var showAllAvailable = false
    @State private var settingsFor: Int64?
    @State private var removingRepo: NovelSourceRepoRecord?
    @State private var webPage: WebPage?
    @State private var importing = false
    @State private var importState = NovelImportState()
    private var state = NovelSourceState.shared

    private var nothingYet: Bool {
        model.repos.isEmpty && app.novels.installed.isEmpty && app.novels.corrupt.isEmpty
    }

    private var installedIDs: Set<String> {
        Set(app.novels.installed.map(\.pluginID))
    }

    /// What the repositories offer that is not installed.
    private var available: [NovelRepoEntry] {
        model.indexes.flatMap(\.entries).filter { !installedIDs.contains($0.pluginID) }
    }

    private var updates: [InstalledNovelPlugin] {
        app.novels.installed.filter { model.updates[$0.pluginID] != nil }
    }

    var body: some View {
        ScrollView {
            if nothingYet {
                if !model.loading {
                    emptyState
                } else {
                    ProgressView().padding(.top, 80)
                }
            } else {
                LazyVStack(alignment: .leading, spacing: 0) {
                    header
                    searchField
                    parts
                    switch part {
                    case .installed:
                        updatesBanner
                        installedCard
                    case .available:
                        availableCards
                    case .repos:
                        repositoriesCard
                    }
                    Text("Sources come from repositories you add. Yorin doesn't provide any.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 20)
                        .padding(.top, 14)
                        .padding(.bottom, 24)
                }
            }
        }
        .themedBackground()
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                if !nothingYet {
                    Button {
                        adding = true
                    } label: {
                        Label("Add", systemImage: "plus")
                            .font(.subheadline.weight(.bold))
                            .padding(.horizontal, 12)
                            .frame(minHeight: 44)
                            .foregroundStyle(Color.novelsOnAccent)
                            .background(Color.novelsAccent, in: Capsule())
                    }
                    .accessibilityLabel("Add a repository")
                    .accessibilityIdentifier("novel-sources-add")
                }
            }
        }
        .refreshable { await model.load(app: app) }
        .task { await model.load(app: app) }
        .task(id: app.novels.installed.map(\.id)) {
            for plugin in app.novels.installed {
                _ = await app.novels.settingDefinitions(sourceID: plugin.id)
            }
        }
        .alert("Add a plugin repository", isPresented: $adding) {
            TextField("https://…/plugins.json", text: $address)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .keyboardType(.URL)
            Button("Add") {
                let text = address
                address = ""
                Task {
                    if await model.addRepository(text, app: app) {
                        part = .available
                    }
                }
            }
            Button("Cancel", role: .cancel) { address = "" }
        } message: {
            Text("Yorin ships no repository. Paste the address of an LNReader-style plugins.json.")
        }
        .alert("Couldn't do that", isPresented: Binding(
            get: { model.error != nil },
            set: {
                if !$0 {
                    model.error = nil
                }
            }
        )) {
            if let check = model.errorCheck {
                Button("Pass the check") { webPage = WebPage(url: check.url) }
            }
            Button("OK", role: .cancel) { model.errorCheck = nil }
        } message: {
            Text(model.error ?? "")
        }
        .webViewSheet(page: $webPage) {
            // The check was passed: do again what it stopped.
            let pending = model.errorCheck?.install
            model.errorCheck = nil
            if let pending {
                await model.install(pending, app: app)
            } else {
                await model.load(app: app)
            }
        }
        .novelSettingsSheet($settingsFor, update: { settingsUpdate($0) }, onRemoved: {
            Task { await model.load(app: app) }
        })
        .novelImporter(isPresented: $importing, state: importState) { id in
            MediaModeStore.shared.libraryChanged()
            navigate(.novel(id: id))
        }
        .confirmationDialog(
            "Remove \(removingRepo.map { $0.name.isEmpty ? $0.url : $0.name } ?? "")?",
            isPresented: Binding(get: { removingRepo != nil }, set: {
                if !$0 {
                    removingRepo = nil
                }
            }),
            titleVisibility: .visible
        ) {
            Button("Remove repository", role: .destructive) {
                if let repo = removingRepo {
                    Task { await model.removeRepository(repo, app: app) }
                }
            }
        } message: {
            Text("Its installed plugins stay.")
        }
    }

    private func settingsUpdate(_ sourceID: Int64) -> NovelRepoEntry? {
        guard let plugin = app.novels.source(id: sourceID) else { return nil }
        return model.updates[plugin.pluginID]
    }

    // MARK: Header

    private var subtitle: String {
        let installed = app.novels.installed.count + app.novels.corrupt.count
        let repos = model.repos.count
        return "\(installed) installed \u{B7} \(available.count) available \u{B7} \(repos) "
            + (repos == 1 ? "repository" : "repositories")
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text("Book sources")
                .font(.title.weight(.bold))
                .accessibilityAddTraits(.isHeader)
            Text(subtitle).font(.footnote).foregroundStyle(.secondary)
        }
        .padding(.horizontal, 20)
        .padding(.top, 8)
    }

    private var searchField: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
            TextField("Search sources, languages, repos", text: $query)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
            if !query.isEmpty {
                Button {
                    query = ""
                } label: {
                    Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary).frame(width: 44, height: 44)
                }
                .accessibilityLabel("Clear search")
            }
        }
        .padding(.horizontal, 12)
        .frame(minHeight: 44)
        .background(cardColor, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .padding(.horizontal, 20)
        .padding(.top, 14)
    }

    private var parts: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                ForEach(Part.allCases) { item in
                    let count = count(of: item)
                    Button {
                        part = item
                    } label: {
                        Text("\(item.rawValue) \(count)")
                            .font(.footnote.weight(part == item ? .semibold : .medium))
                            .padding(.horizontal, 12)
                            .frame(minHeight: 44)
                            .background(
                                part == item ? Color.primary : cardColor,
                                in: Capsule()
                            )
                            .foregroundStyle(part == item ? Color(uiColor: .systemBackground) : Color.primary)
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(part == item ? .isSelected : [])
                }
            }
            .padding(.horizontal, 20)
        }
        .padding(.top, 4)
    }

    private func count(of part: Part) -> Int {
        switch part {
        case .installed: app.novels.installed.count + app.novels.corrupt.count
        case .available: available.count
        case .repos: model.repos.count
        }
    }

    private var cardColor: Color {
        palette.card(dark: colorScheme == .dark)
    }

    private func matches(_ parts: String...) -> Bool {
        query.isEmpty || parts.contains { $0.localizedCaseInsensitiveContains(query) }
    }

    private func sectionLabel(_ text: String) -> some View {
        Text(text)
            .font(.caption.weight(.semibold))
            .tracking(0.6)
            .textCase(.uppercase)
            .foregroundStyle(.secondary)
            .padding(.horizontal, 20)
            .padding(.top, 20)
            .padding(.bottom, 8)
            .accessibilityAddTraits(.isHeader)
    }

    private func card(@ViewBuilder _ rows: () -> some View) -> some View {
        VStack(spacing: 0, content: rows)
            .background(cardColor, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            .padding(.horizontal, 16)
    }

    // MARK: Updates

    @ViewBuilder
    private var updatesBanner: some View {
        let outdated = updates
        if !outdated.isEmpty {
            HStack(spacing: 12) {
                Image(systemName: "arrow.down.circle.fill")
                    .font(.title3)
                    .foregroundStyle(Color.novelsAccent)
                    .accessibilityHidden(true)
                Text(outdated.count == 1 ? "1 source has an update" : "\(outdated.count) sources have updates")
                    .font(.subheadline.weight(.semibold))
                    .frame(maxWidth: .infinity, alignment: .leading)
                NovelCapsuleButton(title: "Update all", busy: !model.busy.isEmpty) {
                    Task {
                        for plugin in outdated {
                            if let update = model.updates[plugin.pluginID] {
                                await model.install(update, app: app)
                            }
                        }
                    }
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 6)
            .background(Color.novelsAccent.opacity(0.12), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .strokeBorder(Color.novelsAccent.opacity(0.3), lineWidth: 1)
            }
            .padding(.horizontal, 20)
            .padding(.top, 14)
        }
    }

    // MARK: Installed

    @ViewBuilder
    private var installedCard: some View {
        let plugins = app.novels.installed.filter { matches(
            $0.name,
            $0.site,
            $0.lang,
            SourceSections.languageName($0.lang)
        ) }
        let broken = app.novels.corrupt.filter { matches($0.name) }
        if !plugins.isEmpty || !broken.isEmpty {
            sectionLabel("Installed")
            card {
                ForEach(plugins) { plugin in
                    NovelPluginRow(
                        name: plugin.name,
                        detail: installedMeta(plugin),
                        iconURL: plugin.iconURL,
                        bookFiles: app.novels.offersBookFiles(sourceID: plugin.id),
                        action: nil,
                        busy: false,
                        openValue: .novelSource(id: plugin.id),
                        settings: { settingsFor = plugin.id },
                        needsAttention: state.needsCheck(plugin.id) != nil || model.updates[plugin.pluginID] != nil,
                        perform: {}
                    )
                    if plugin.id != plugins.last?.id || !broken.isEmpty {
                        Divider().padding(.leading, 70)
                    }
                }
                ForEach(broken) { plugin in
                    NovelPluginRow(
                        name: plugin.name,
                        detail: "Broken: the file changed since install",
                        iconURL: nil,
                        action: entry(for: plugin.pluginID) == nil ? nil : .reinstall,
                        busy: model.busy.contains(plugin.pluginID),
                        settings: { settingsFor = plugin.id },
                        needsAttention: true
                    ) {
                        if let entry = entry(for: plugin.pluginID) {
                            Task { await model.install(entry, app: app) }
                        }
                    }
                    if plugin.id != broken.last?.id {
                        Divider().padding(.leading, 70)
                    }
                }
            }
        } else if !query.isEmpty {
            noMatch
        }
    }

    private func installedMeta(_ plugin: InstalledNovelPlugin) -> String {
        var parts = [SourceSections.languageName(plugin.lang), "v\(plugin.version)"]
        if let update = model.updates[plugin.pluginID] {
            parts.append("update to \(update.version)")
        } else if state.needsCheck(plugin.id) != nil {
            parts.append("needs a check")
        } else if let count = model.libraryCounts[plugin.id], count > 0 {
            parts.append("\(count) in library")
        }
        return parts.joined(separator: " \u{B7} ")
    }

    private func entry(for pluginID: String) -> NovelRepoEntry? {
        model.indexes.flatMap(\.entries).first { $0.pluginID == pluginID }
    }

    private var noMatch: some View {
        Text("Nothing matches \u{201C}\(query)\u{201D}.")
            .font(.subheadline)
            .foregroundStyle(.secondary)
            .padding(20)
    }

    // MARK: Available

    @ViewBuilder
    private var availableCards: some View {
        if model.loading, model.indexes.isEmpty, !model.repos.isEmpty {
            sectionLabel("Available")
            card {
                ForEach(0 ..< 4, id: \.self) { _ in
                    Text("Placeholder plugin name").redacted(reason: .placeholder).padding(14).frame(minHeight: 44)
                }
            }
        } else {
            let entries = available.filter { matches($0.name, $0.site, $0.lang, SourceSections.languageName($0.lang)) }
            let limit = showAllAvailable || !query.isEmpty ? Int.max : 6
            let shown = Array(entries.prefix(limit))
            let byLanguage = Dictionary(grouping: shown, by: \.lang)
            ForEach(
                byLanguage.keys.sorted { SourceSections.languageName($0) < SourceSections.languageName($1) },
                id: \.self
            ) { lang in
                let group = byLanguage[lang] ?? []
                sectionLabel("Available \u{B7} \(SourceSections.languageName(lang))")
                card {
                    ForEach(group) { entry in
                        NovelPluginRow(
                            name: entry.name,
                            detail: "v\(entry.version) \u{B7} \(entry.site)",
                            iconURL: entry.iconURL?.absoluteString,
                            action: .install,
                            busy: model.busy.contains(entry.pluginID)
                        ) { Task { await model.install(entry, app: app) } }
                        if entry.id != group.last?.id {
                            Divider().padding(.leading, 70)
                        }
                    }
                }
            }
            if entries.count > shown.count {
                Button("Show all \(entries.count) available") { showAllAvailable = true }
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(Color.novelsAccentText)
                    .frame(minHeight: 44)
                    .padding(.horizontal, 20)
            }
            if entries.isEmpty, !model.loading {
                Text(query.isEmpty
                    ? (model.repos.isEmpty
                        ? "Add a repository to see its plugins."
                        : "Every plugin of your repositories is installed.")
                    : "Nothing matches \u{201C}\(query)\u{201D}.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .padding(20)
            }
        }
    }

    // MARK: Repositories

    @ViewBuilder
    private var repositoriesCard: some View {
        let repos = model.repos.filter { matches($0.name, $0.url) }
        sectionLabel("Repositories")
        if repos.isEmpty {
            Text(query.isEmpty ? "No repositories yet." : "Nothing matches \u{201C}\(query)\u{201D}.")
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .padding(.horizontal, 20)
        } else {
            card {
                ForEach(repos) { repo in
                    repoRow(repo)
                    if repo.id != repos.last?.id {
                        Divider().padding(.leading, 56)
                    }
                }
            }
        }
        Button {
            adding = true
        } label: {
            Label("Add a repository", systemImage: "plus.circle.fill")
                .font(.subheadline.weight(.semibold))
                .frame(minHeight: 44)
        }
        .foregroundStyle(Color.novelsAccentText)
        .padding(.horizontal, 20)
        .padding(.top, 4)
    }

    private func repoRow(_ repo: NovelSourceRepoRecord) -> some View {
        let host = URL(string: repo.url)?.host(percentEncoded: false) ?? repo.url
        let installed = app.novels.installed.filter { $0.repository == repo.url }.count
        let more = model.indexes.first { $0.repository.absoluteString == repo.url }?.entries
            .filter { !installedIDs.contains($0.pluginID) }.count
        var meta = host
        if let error = model.failures[repo.url] {
            meta = error
        } else {
            meta += " \u{B7} \(installed) installed"
            if let more, more > 0 {
                meta += " \u{B7} \(more) more"
            }
        }
        return HStack(spacing: 12) {
            Image(systemName: "externaldrive.connected.to.line.under")
                .font(.body)
                .foregroundStyle(Color.novelsAccent)
                .frame(width: 32)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(repo.name.isEmpty ? host : repo.name).font(.subheadline.weight(.semibold)).lineLimit(1)
                Text(meta)
                    .font(.caption)
                    .foregroundStyle(model.failures[repo.url] == nil ? Color.secondary : Color.novelsError)
                    .lineLimit(2)
            }
            Spacer(minLength: 0)
            Menu {
                if let check = model.checks[repo.url] {
                    Button("Pass the check", systemImage: "checkmark.shield") { webPage = WebPage(url: check) }
                }
                Button("Remove repository", systemImage: "trash", role: .destructive) { removingRepo = repo }
            } label: {
                Image(systemName: "ellipsis")
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .accessibilityLabel("Options for \(repo.name.isEmpty ? host : repo.name)")
        }
        .padding(.leading, 14)
        .padding(.trailing, 4)
        .padding(.vertical, 4)
        .frame(minHeight: 56)
        .accessibilityElement(children: .contain)
    }

    // MARK: Empty

    private var emptyState: some View {
        VStack(spacing: 14) {
            Image(systemName: "puzzlepiece.extension")
                .font(.system(size: 36))
                .foregroundStyle(Color.novelsAccent)
                .frame(width: 84, height: 84)
                .background(
                    Color.novelsAccent.opacity(0.12),
                    in: RoundedRectangle(cornerRadius: 24, style: .continuous)
                )
                .accessibilityHidden(true)
            Text("No novel sources yet")
                .font(.title3.weight(.bold))
                .accessibilityAddTraits(.isHeader)
            Text(
                "Sources are plugins from a repository you trust. Add a repository's link, then pick the sources you want from it."
            )
            .font(.subheadline)
            .foregroundStyle(.secondary)
            .multilineTextAlignment(.center)
            Button {
                adding = true
            } label: {
                Text("Add a repository")
                    .font(.headline.weight(.bold))
                    .padding(.horizontal, 26)
                    .frame(minHeight: 48)
                    .background(Color.novelsAccent, in: Capsule())
                    .foregroundStyle(Color.novelsOnAccent)
            }
            .padding(.top, 6)
            .accessibilityIdentifier("novel-sources-add-repo")
            Button("Import a book file instead") { importing = true }
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(Color.novelsAccentText)
                .frame(minHeight: 44)
        }
        .frame(maxWidth: .infinity)
        .padding(.horizontal, 36)
        .padding(.top, 70)
    }
}

/// The Get / Update / Reinstall capsule, with a spinner while it works.
struct NovelCapsuleButton: View {
    let title: String
    let busy: Bool
    var filled = true
    let action: () -> Void

    var body: some View {
        if busy {
            ProgressView().frame(width: 44, height: 44)
        } else {
            Button(action: action) {
                Text(title)
                    .font(.footnote.weight(.bold))
                    .foregroundStyle(filled ? Color.novelsOnAccent : Color.novelsAccentText)
                    .padding(.horizontal, 14)
                    .frame(minHeight: 44)
                    .background {
                        Capsule()
                            .fill(filled ? Color.novelsAccent : Color.primary.opacity(0.1))
                            .frame(minHeight: 30, maxHeight: 30)
                    }
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(title)
        }
    }
}

/// A source's icon, or a coloured monogram while it loads and when it has none.
struct NovelSourceIcon: View {
    let name: String
    var url: URL?
    var size: CGFloat = 42

    @State private var image: UIImage?

    private static let colors: [Color] = [
        Color(hex: 0x3F6FD8), Color(hex: 0x2F9E75), Color(hex: 0xB0569C), Color(hex: 0xD0753A),
        Color(hex: 0x6D6AD8), Color(hex: 0x8A7F3A), Color(hex: 0x3A8A86), Color(hex: 0x8A3A4A),
    ]

    private var color: Color {
        Self.colors[name.unicodeScalars.reduce(0) { ($0 &+ Int($1.value)) % Self.colors.count }]
    }

    var body: some View {
        Group {
            if let image {
                Image(uiImage: image).resizable().scaledToFill()
            } else {
                Text(name.prefix(1).uppercased())
                    .font(.system(size: size * 0.42, weight: .heavy))
                    .foregroundStyle(.white)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(color)
            }
        }
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: size * 0.26, style: .continuous))
        .accessibilityHidden(true)
        .task(id: url) {
            guard let key = url?.absoluteString else {
                image = nil
                return
            }
            if let cached = await ImageLoader.shared.cachedImage(for: key) {
                image = cached
                return
            }
            image = try? await ImageLoader.shared.image(for: key, referer: nil)
        }
    }
}

/// WEB NOVELS or BOOK FILES.
struct NovelKindBadge: View {
    let bookFiles: Bool

    var body: some View {
        Text(bookFiles ? "BOOK FILES" : "WEB NOVELS")
            .font(.system(size: 10, weight: .bold))
            .tracking(0.4)
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .foregroundStyle(bookFiles ? Color(hex: 0x9CC1FF) : Color.novelsAccent)
            .background(
                bookFiles ? Color(hex: 0x78AAFF).opacity(0.16) : Color.novelsAccent.opacity(0.14),
                in: RoundedRectangle(cornerRadius: 6, style: .continuous)
            )
            .fixedSize()
    }
}

/// A plugin row: icon, name with its kind badge, meta, then a capsule (Get / Update) or, for an installed plugin, a
/// gear that opens its settings; the row itself opens the plugin's list.
struct NovelPluginRow: View {
    enum Action: String {
        case install = "Get"
        case update = "Update"
        case reinstall = "Reinstall"
    }

    let name: String
    let detail: String
    let iconURL: String?
    var bookFiles: Bool?
    let action: Action?
    let busy: Bool
    var openValue: Route?
    var settings: (() -> Void)?
    var needsAttention = false
    let perform: () -> Void

    @Environment(\.palette) private var palette

    init(
        name: String,
        detail: String,
        iconURL: String?,
        bookFiles: Bool? = nil,
        action: Action?,
        busy: Bool,
        openValue: Route? = nil,
        settings: (() -> Void)? = nil,
        needsAttention: Bool = false,
        perform: @escaping () -> Void
    ) {
        self.name = name
        self.detail = detail
        self.iconURL = iconURL
        self.bookFiles = bookFiles
        self.action = action
        self.busy = busy
        self.openValue = openValue
        self.settings = settings
        self.needsAttention = needsAttention
        self.perform = perform
    }

    var body: some View {
        HStack(spacing: 4) {
            if let openValue {
                NavigationLink(value: openValue) { label }
                    .buttonStyle(.plain)
            } else {
                label
            }
            if let action {
                NovelCapsuleButton(title: action.rawValue, busy: busy, filled: action != .install, action: perform)
            }
            if let settings {
                Button(action: settings) {
                    Image(systemName: "gearshape")
                        .font(.body)
                        .foregroundStyle(.primary)
                        .frame(width: 34, height: 34)
                        .background(Color.primary.opacity(0.08), in: Circle())
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Settings for \(name)")
                .accessibilityIdentifier("novel-source-settings")
            }
        }
        .padding(.leading, 14)
        .padding(.trailing, 4)
        .padding(.vertical, 6)
    }

    private var label: some View {
        HStack(spacing: 12) {
            NovelSourceIcon(name: name, url: iconURL.flatMap(URL.init(string:)), size: 42)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(name).font(.subheadline.weight(.semibold)).lineLimit(1)
                    if let bookFiles {
                        NovelKindBadge(bookFiles: bookFiles)
                    }
                }
                Text(detail)
                    .font(.caption)
                    .foregroundStyle(needsAttention ? Color.novelsAccentText : Color.secondary)
                    .lineLimit(2)
            }
            Spacer(minLength: 0)
        }
        .frame(minHeight: 44)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }
}
