import ExtensionRuntime
import MangaCore
import SourceRuntime
import SwiftUI

/// What the source list needs from a source, so its grouping is testable without extensions.
struct SourceItem: Hashable, Identifiable {
    let id: Int64
    let name: String
    let lang: String
    let supportsLatest: Bool
    /// The extension's icon, when it has one.
    let iconURL: URL?
    /// Mostly adult content.
    let isNSFW: Bool
    /// "JS" or "Aidoku" for installed sources; nil for the local source.
    let runtime: String?
    /// The Suwayomi server a source runs on: its sources are listed under the server, in every language.
    let server: SourceServer?

    init(
        id: Int64,
        name: String,
        lang: String,
        supportsLatest: Bool,
        iconURL: URL? = nil,
        isNSFW: Bool = false,
        runtime: String? = nil,
        server: SourceServer? = nil
    ) {
        self.id = id
        self.name = name
        self.lang = lang
        self.supportsLatest = supportsLatest
        self.iconURL = iconURL
        self.isNSFW = isNSFW
        self.runtime = runtime
        self.server = server
    }

    /// Shown whatever the enabled languages when it is on the user's own server (installed there on purpose).
    func isVisible(languages: Set<String>) -> Bool {
        server != nil || languages.contains(lang)
    }

    init(_ source: any Source) {
        let installed = source as? any InstalledSource
        let suwayomi = source as? SuwayomiSource
        self.init(
            id: source.id,
            name: source.name,
            lang: source.lang,
            supportsLatest: source.supportsLatest,
            iconURL: installed?.iconURL,
            isNSFW: installed?.isNSFW ?? false,
            runtime: installed.map { $0.runtimeName == "JavaScript" ? "JS" : $0.runtimeName },
            server: suwayomi.map { SourceServer(id: $0.serverID, name: $0.serverName) }
        )
    }
}

/// A Suwayomi server, as a source's group in the source lists.
struct SourceServer: Hashable {
    let id: Int64
    let name: String
}

/// J2K's Browse grouping (`SourcePresenter`): last used, pinned, then one section per language.
/// What a Browse section groups by.
enum SourceSectionKind: Equatable {
    case lastUsed, pinned
    /// One Suwayomi server's sources, all languages.
    case server(SourceServer)
    /// One language of one runtime: our JavaScript sources and Aidoku's are listed apart.
    case language(String, runtime: SourceRuntimeKind?)
}

enum SourceSections {
    struct Section: Identifiable, Equatable {
        let kind: SourceSectionKind
        let sources: [SourceItem]

        var id: String {
            switch kind {
            case .lastUsed: "last-used"
            case .pinned: "pinned"
            case let .server(server): "server-\(server.id)"
            case let .language(code, runtime): "lang-\(runtime?.rawValue ?? "")-\(code)"
            }
        }

        var title: String {
            switch kind {
            case .lastUsed: "Last used"
            case .pinned: "Pinned"
            case let .server(server): SourceSections.title(server: server)
            case let .language(code, runtime): SourceSections.title(language: code, runtime: runtime)
            }
        }
    }

    /// "Mac · Suwayomi".
    static func title(server: SourceServer) -> String {
        "\(server.name) · Suwayomi"
    }

    /// Each Suwayomi server's sources by name, servers in the order they were added.
    static func servers(_ sources: [SourceItem]) -> [(server: SourceServer, sources: [SourceItem])] {
        var order: [SourceServer] = []
        var byServer: [SourceServer: [SourceItem]] = [:]
        for source in sources {
            guard let server = source.server else { continue }
            if byServer[server] == nil {
                order.append(server)
            }
            byServer[server, default: []].append(source)
        }
        return order.map { server in
            (server, (byServer[server] ?? []).sorted {
                $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending
            })
        }
    }

    static func make(
        sources: [SourceItem],
        pinned: Set<String>,
        hidden: Set<String>,
        languages: Set<String>,
        lastUsed: Int64
    ) -> [Section] {
        let visible = sources
            .filter { !hidden.contains(String($0.id)) && $0.isVisible(languages: languages) }
            .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
        var sections: [Section] = []
        if let last = visible.first(where: { $0.id == lastUsed }) {
            sections.append(Section(kind: .lastUsed, sources: [last]))
        }
        let pinnedSources = visible.filter { pinned.contains(String($0.id)) }
        if !pinnedSources.isEmpty {
            sections.append(Section(kind: .pinned, sources: pinnedSources))
        }
        let unpinned = visible.filter { !pinned.contains(String($0.id)) }
        // Your own Suwayomi servers first, each under its name, then the installed sources by language.
        sections += servers(unpinned).map { Section(kind: .server($0.server), sources: $0.sources) }
        let rest = unpinned.filter { $0.server == nil }
        // Our sources first, then Aidoku's, each grouped by language.
        for runtime in [nil, SourceRuntimeKind.javaScript, .aidoku] {
            let byLanguage = Dictionary(grouping: rest.filter { runtimeKind($0) == runtime }, by: \.lang)
            sections += sortedLanguages(byLanguage.keys).map {
                Section(kind: .language($0, runtime: runtime), sources: byLanguage[$0] ?? [])
            }
        }
        return sections
    }

    /// J2K orders languages "all" first, then by display name.
    static func sortedLanguages(_ codes: some Sequence<String>) -> [String] {
        codes.sorted { lhs, rhs in
            if lhs == "all" {
                return rhs != "all"
            }
            if rhs == "all" {
                return false
            }
            return languageName(lhs).localizedCaseInsensitiveCompare(languageName(rhs)) == .orderedAscending
        }
    }

    /// "Our sources · English" or "Aidoku · English", so the two kinds never mix; just the language without one.
    static func title(language code: String, runtime: SourceRuntimeKind?) -> String {
        guard let runtime else { return languageName(code) }
        return "\(groupName(runtime)) · \(languageName(code))"
    }

    static func groupName(_ runtime: SourceRuntimeKind) -> String {
        switch runtime {
        case .javaScript: "Our sources"
        case .aidoku: "Aidoku"
        }
    }

    private static func runtimeKind(_ source: SourceItem) -> SourceRuntimeKind? {
        switch source.runtime {
        case "JS": .javaScript
        case "Aidoku": .aidoku
        default: nil
        }
    }

    static func languageName(_ code: String) -> String {
        if code == "all" {
            return "Multi"
        }
        if code == "other" {
            return "Other"
        }
        if code.isEmpty {
            return "Other"
        }
        return Locale.current.localizedString(forIdentifier: code)?.capitalized(with: .current) ?? code
    }
}

/// J2K's Browse tab: global search at the top, then sources. Extensions open from the toolbar.
struct BrowseView: View {
    @Environment(AppModel.self) private var model
    @Environment(AppPreferences.self) private var preferences
    @Environment(\.palette) private var palette
    @State private var query = ""
    @State private var showingExtensions = false
    @Environment(\.navigate) private var navigate

    var body: some View {
        let local = SourceItem(model.localSource)
        let sections = SourceSections.make(
            sources: model.sources.map(SourceItem.init),
            pinned: preferences.pinnedSources,
            hidden: preferences.hiddenSources,
            languages: preferences.enabledLanguages,
            lastUsed: preferences.lastUsedSource
        )
        List {
            if model.sources.isEmpty {
                ContentUnavailableView {
                    Label("No sources", systemImage: "safari")
                } description: {
                    Text("No extension repositories yet. Add one by pasting its URL.")
                } actions: {
                    Button("Sources") { showingExtensions = true }
                        .buttonStyle(.borderedProminent)
                    FindRepositoriesButton()
                }
                .listRowBackground(Color.clear)
            }
            // J2K lists the local source above the others.
            Section {
                SourceRow(source: local, pinned: false)
            }
            .themedRows()
            ForEach(sections) { section in
                Section {
                    ForEach(section.sources) { source in
                        SourceRow(source: source, pinned: preferences.pinnedSources.contains(String(source.id)))
                    }
                } header: {
                    CountedHeader(title: section.title, count: section.sources.count)
                }
                .themedRows()
            }
            if !model.sources.isEmpty {
                Section {} footer: {
                    Text("\(model.sources.count) sources installed")
                        .frame(maxWidth: .infinity)
                }
            }
        }
        .themedBackground()
        .searchable(text: $query, prompt: "Search globally")
        .searchHistorySuggestions(text: query, preferences: preferences)
        .onSubmit(of: .search) {
            guard !query.trimmingCharacters(in: .whitespaces).isEmpty else { return }
            preferences.recordSearch(query)
            navigate(.globalSearch(query: query))
            // Coming back shows the recent searches again instead of the last one.
            query = ""
        }
        .task { await ExtensionIcons.refreshOnce(app: model, repositories: preferences.extensionRepositories) }
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button { showingExtensions = true } label: {
                    Image(systemName: "shippingbox")
                }
                .accessibilityLabel("Sources")
            }
            ToolbarItem(placement: .topBarLeading) {
                NavigationLink {
                    MigrationSourcesView()
                } label: {
                    Image(systemName: "arrow.left.arrow.right")
                }
                .accessibilityLabel("Migration")
            }
            ToolbarItem(placement: .topBarLeading) {
                NavigationLink(value: Route.sourceHealth) {
                    SourceHealthToolbarIcon(problems: model.health.problemCount)
                }
                .accessibilityLabel(model.health.problemCount > 0
                    ? "Source health, \(model.health.problemCount) failing" : "Source health")
            }
        }
        .pushesSources($showingExtensions, route: .mangaSources)
    }
}

/// The Source health button: a red dot while a library source needs attention.
private struct SourceHealthToolbarIcon: View {
    let problems: Int

    var body: some View {
        Image(systemName: "stethoscope")
            .overlay(alignment: .topTrailing) {
                if problems > 0 {
                    Circle().fill(.red).frame(width: 8, height: 8).offset(x: 3, y: -2)
                }
            }
    }
}

/// Saves icons for installed extensions that have none, once per launch, so extensions installed
/// before their repository published icons get them without an update.
@MainActor
enum ExtensionIcons {
    private static var refreshed = false

    static func refreshOnce(app: AppModel, repositories: [String]) async {
        guard !refreshed else { return }
        refreshed = true
        await refresh(app: app, repositories: repositories)
    }

    static func refresh(app: AppModel, repositories: [String], reload: Bool = false) async {
        var changed = false
        for repository in repositories.compactMap(URL.init(string:)) {
            guard let index = try? await app.extensions.fetchIndex(from: repository, reload: reload) else { continue }
            if await app.extensions.refreshIcons(index: index, repository: repository) {
                changed = true
            }
        }
        if changed {
            await app.refreshSources()
        }
    }
}

/// One source: tap to browse popular, "Latest" for latest updates, swipe to pin or hide.
private struct SourceRow: View {
    let source: SourceItem
    let pinned: Bool

    @Environment(AppPreferences.self) private var preferences
    @Environment(\.palette) private var palette
    @Environment(\.navigate) private var navigate

    /// "English · Aidoku", as Aidoku's source list shows language and kind.
    private var subtitle: String {
        [SourceSections.languageName(source.lang), source.runtime].compactMap(\.self).joined(separator: " · ")
    }

    var body: some View {
        NavigationLink(value: Route.source(id: source.id, listing: .popular)) {
            HStack(spacing: 12) {
                SourceIcon(name: source.name, url: source.iconURL, size: 40)
                    .overlay(alignment: .bottomTrailing) { SourceHealthDotView(sourceID: source.id).offset(x: 3, y: 3) }
                // The Latest button goes under the name at accessibility text sizes.
                AdaptiveStack(spacing: 8) {
                    VStack(alignment: .leading, spacing: 3) {
                        SourceTitle(name: source.name, isNSFW: source.isNSFW)
                        Text(subtitle)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .adaptiveLineLimit(1)
                    }
                    Spacer(minLength: 0)
                    if pinned {
                        Image(systemName: "pin.fill")
                            .font(.caption)
                            .foregroundStyle(palette.primary)
                            .accessibilityLabel("Pinned")
                    }
                    if source.supportsLatest {
                        NavigationLink(value: Route.source(id: source.id, listing: .latest)) {
                            Text("Latest")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(palette.readableAccent(on: palette.background))
                                .padding(.horizontal, 10)
                                .padding(.vertical, 4)
                                .background(palette.primary.opacity(0.14), in: Capsule())
                        }
                        .buttonStyle(.borderless)
                        .fixedSize()
                        .accessibilityHidden(true)
                    }
                }
            }
            .padding(.vertical, 2)
        }
        .accessibilityActions {
            if source.supportsLatest {
                Button("Latest") { navigate(.source(id: source.id, listing: .latest)) }
            }
            Button(pinned ? "Unpin" : "Pin") { preferences.togglePinned(source.id) }
            Button("Hide") { preferences.hiddenSources.insert(String(source.id)) }
        }
        .swipeActions(edge: .trailing) {
            Button(pinned ? "Unpin" : "Pin", systemImage: pinned ? "pin.slash" : "pin") {
                preferences.togglePinned(source.id)
            }
            .tint(palette.primary)
            Button("Hide", systemImage: "eye.slash") {
                preferences.hiddenSources.insert(String(source.id))
            }
            .tint(.gray)
        }
        .contextMenu {
            Button(pinned ? "Unpin" : "Pin", systemImage: pinned ? "pin.slash" : "pin") {
                preferences.togglePinned(source.id)
            }
            NavigationLink(value: Route.sourceSettings(id: source.id)) {
                Label("Settings", systemImage: "gearshape")
            }
        }
    }
}

/// A source's or extension's icon, as J2K shows the extension's launcher icon; the first letter
/// of its name on the theme colour while it loads or when there is none. Icons go through the
/// cover loader, so they are cached in memory and on disk.
struct SourceIcon: View {
    let name: String
    var url: URL?
    var size: CGFloat = 36

    @Environment(\.palette) private var palette
    @State private var image: UIImage?

    var body: some View {
        Group {
            if let image {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFit()
            } else {
                Text(name.prefix(1).uppercased())
                    .font(.system(size: size * 0.45, weight: .semibold))
                    .foregroundStyle(palette.onPrimary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(palette.primary)
            }
        }
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: size * 0.22))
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
