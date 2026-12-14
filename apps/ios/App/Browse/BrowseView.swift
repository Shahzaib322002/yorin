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
    /// Every installed source in one A to Z list ("Group by language" is off).
    case all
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
            case .all: "all"
            case let .server(server): "server-\(server.id)"
            case let .language(code, runtime): "lang-\(runtime?.rawValue ?? "")-\(code)"
            }
        }

        var title: String {
            switch kind {
            case .lastUsed: "Last used"
            case .pinned: "Pinned"
            case .all: "Sources · \(sources.count)"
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

    /// Last used, Pinned, your Suwayomi servers, then the installed sources by language (or one A to Z list). A
    /// source in Last used is not repeated in the list below while that section shows; pinned ones never are.
    static func make(
        sources: [SourceItem],
        pinned: Set<String>,
        hidden: Set<String>,
        languages: Set<String>,
        lastUsed: Int64,
        options: BrowseSourcesOptions = BrowseSourcesOptions()
    ) -> [Section] {
        let visible = sources
            .filter { !hidden.contains(String($0.id)) && $0.isVisible(languages: languages) }
            .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
        var sections: [Section] = []
        var shownLast: Int64?
        if options.showLastUsed, let last = visible.first(where: { $0.id == lastUsed }) {
            sections.append(Section(kind: .lastUsed, sources: [last]))
            shownLast = last.id
        }
        if options.showPinned {
            let pinnedSources = visible.filter { pinned.contains(String($0.id)) }
            if !pinnedSources.isEmpty {
                sections.append(Section(kind: .pinned, sources: pinnedSources))
            }
        }
        let unpinned = visible.filter {
            !(options.showPinned && pinned.contains(String($0.id))) && $0.id != shownLast
        }
        // Your own Suwayomi servers first, each under its name, then the installed sources by language.
        sections += servers(unpinned).map { Section(kind: .server($0.server), sources: $0.sources) }
        let rest = unpinned.filter { $0.server == nil }
        if !options.groupByLanguage {
            if !rest.isEmpty {
                sections.append(Section(kind: .all, sources: rest))
            }
            return sections
        }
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
