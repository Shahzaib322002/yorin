import Foundation

/// One thing on the Manage sources page: a repository, an installed source, an add-on or a server.
struct ManagedSourceItem: Identifiable, Hashable {
    enum Section: Int, CaseIterable, Identifiable, Comparable {
        case repositories, sources, addons, servers

        var id: Int {
            rawValue
        }

        var title: String {
            switch self {
            case .repositories: "Repositories"
            case .sources: "Installed sources"
            case .addons: "Add-ons & plugins"
            case .servers: "Servers & folders"
            }
        }

        var systemImage: String {
            switch self {
            case .repositories: "list.bullet.rectangle"
            case .sources: "shippingbox"
            case .addons: "puzzlepiece.extension"
            case .servers: "server.rack"
            }
        }

        static func < (lhs: Section, rhs: Section) -> Bool {
            lhs.rawValue < rhs.rawValue
        }
    }

    /// What it is, with what removing it needs.
    enum Kind: Hashable {
        /// A JavaScript extension repository (`index.json`) or an Aidoku source list.
        case mangaRepository(url: String, aidoku: Bool)
        /// An installed manga package by its entry ID (`js:<pkg>`, `aix:<id>`).
        case mangaPackage(entryID: String)
        case suwayomiServer(Int64)
        case mediaRepository(url: String)
        case mediaSource(Int64)
        case stremioAddon(key: String)
        case pluginRepository(url: String)
        case jellyfinServer(Int64)
        case share(Int64)
    }

    let kind: Kind
    let section: Section
    let title: String
    var subtitle = ""
    var iconURL: URL?
    var systemImage: String?
    /// For a source: the repository or list it was installed from.
    var repository: String?
    /// The source IDs library titles would use (an extension can have several).
    var sourceIDs: [Int64] = []
    /// Installed but not loadable.
    var isBroken = false
    /// The on/off switch, for what has one (Stremio add-ons).
    var enabled: Bool?

    var id: Kind {
        kind
    }

    var isRepository: Bool {
        switch kind {
        case .mangaRepository, .mediaRepository: true
        default: false
        }
    }

    /// The repository address of a repository item.
    var repositoryURL: String? {
        switch kind {
        case let .mangaRepository(url, _), let .mediaRepository(url): url
        default: nil
        }
    }
}

/// The page's rules, apart from the stores: search, grouping, which sources a repository installed, what a removal
/// takes with it, and how many library titles it touches.
enum ManageSourcesLogic {
    /// Sections longer than this start collapsed (unless searching).
    static let collapseThreshold = 12

    static func filter(_ items: [ManagedSourceItem], query: String) -> [ManagedSourceItem] {
        let trimmed = query.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty else { return items }
        return items.filter {
            $0.title.localizedCaseInsensitiveContains(trimmed) || $0.subtitle.localizedCaseInsensitiveContains(trimmed)
        }
    }

    /// Non-empty sections in page order, items by title.
    static func grouped(_ items: [ManagedSourceItem]) -> [(
        section: ManagedSourceItem.Section,
        items: [ManagedSourceItem]
    )] {
        Dictionary(grouping: items, by: \.section)
            .sorted { $0.key < $1.key }
            .map { section, items in
                (section, items.sorted { $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending })
            }
    }

    /// Installed rows under the repository they came from (named after the repository item in `repositories`, else
    /// its address), sorted by name; rows with no repository follow, grouped by kind. Inside a group, broken rows
    /// come first, then by title.
    static func repositoryGroups(
        _ sources: [ManagedSourceItem],
        repositories: [ManagedSourceItem]
    ) -> [SourceGroup] {
        var byRepo: [String: [ManagedSourceItem]] = [:]
        var names: [String: String] = [:]
        var loose: [String: [ManagedSourceItem]] = [:]
        var looseTitles: [String: String] = [:]
        for item in sources {
            if let repo = item.repository, !repo.isEmpty {
                let key = comparable(repo)
                byRepo[key, default: []].append(item)
                if names[key] == nil {
                    names[key] = repositories.first { $0.repositoryURL.map { sameRepository($0, repo) } == true }?.title
                        ?? URL(string: repo).map(AppModel.repositoryLabel) ?? repo
                }
            } else {
                let (key, title) = kindGroup(item)
                loose[key, default: []].append(item)
                looseTitles[key] = title
            }
        }
        let byName: (SourceGroup, SourceGroup) -> Bool = {
            $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending
        }
        let repoGroups = byRepo
            .map { SourceGroup(id: "repo:\($0.key)", title: names[$0.key] ?? $0.key, items: sortedRows($0.value)) }
            .sorted(by: byName)
        let kindGroups = loose
            .map { SourceGroup(id: "kind:\($0.key)", title: looseTitles[$0.key] ?? $0.key, items: sortedRows($0.value))
            }
            .sorted(by: byName)
        return repoGroups + kindGroups
    }

    /// Groups with more rows than this start collapsed.
    static let groupCollapseThreshold = 8

    /// A group is open when it is small, or searching, unless the user flipped it.
    static func isExpanded(group: SourceGroup, searching: Bool, flipped: Set<String>) -> Bool {
        if searching {
            return true
        }
        return (group.items.count <= groupCollapseThreshold) != flipped.contains(group.id)
    }

    private static func kindGroup(_ item: ManagedSourceItem) -> (key: String, title: String) {
        switch item.kind {
        case .stremioAddon: ("stremio", "Stremio add-ons")
        case .pluginRepository: ("plugins", "Plugins")
        default: ("other", "Other sources")
        }
    }

    private static func sortedRows(_ rows: [ManagedSourceItem]) -> [ManagedSourceItem] {
        rows.sorted {
            if $0.isBroken != $1.isBroken {
                return $0.isBroken
            }
            return $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending
        }
    }

    struct SourceGroup: Identifiable {
        let id: String
        let title: String
        let items: [ManagedSourceItem]
    }

    static func startsCollapsed(count: Int, searching: Bool) -> Bool {
        !searching && count > collapseThreshold
    }

    /// The same address written two ways: case, trailing slashes and http/https don't count.
    static func sameRepository(_ lhs: String, _ rhs: String) -> Bool {
        comparable(lhs) == comparable(rhs)
    }

    /// The installed sources that came from `repository`.
    static func sources(of repository: ManagedSourceItem, in items: [ManagedSourceItem]) -> [ManagedSourceItem] {
        guard let url = repository.repositoryURL else { return [] }
        return items.filter { item in
            item.section == .sources && item.repository.map { sameRepository($0, url) } == true
        }
    }

    /// What removing `selected` removes: the items, plus (with `includeSources`) the sources their repositories
    /// installed. Sources come before repositories, each once.
    static func removal(
        of selected: [ManagedSourceItem],
        in items: [ManagedSourceItem],
        includeSources: Bool
    ) -> [ManagedSourceItem] {
        var result: [ManagedSourceItem] = []
        var seen = Set<ManagedSourceItem.Kind>()
        let extra = includeSources ? selected.filter(\.isRepository).flatMap { sources(of: $0, in: items) } : []
        for item in (selected + extra).sorted(by: { !$0.isRepository && $1.isRepository })
            where seen.insert(item.kind).inserted {
            result.append(item)
        }
        return result
    }

    /// Sources the repositories in `selected` installed that are not selected themselves.
    static func extraSources(of selected: [ManagedSourceItem], in items: [ManagedSourceItem]) -> [ManagedSourceItem] {
        let chosen = Set(selected.map(\.kind))
        var seen = Set<ManagedSourceItem.Kind>()
        return selected.filter(\.isRepository)
            .flatMap { sources(of: $0, in: items) }
            .filter { !chosen.contains($0.kind) && seen.insert($0.kind).inserted }
    }

    /// Library titles on any of the items' sources.
    static func libraryCount(_ items: [ManagedSourceItem], counts: [Int64: Int]) -> Int {
        Set(items.flatMap(\.sourceIDs)).reduce(0) { $0 + (counts[$1] ?? 0) }
    }

    /// "Remove “X”?" or "Remove 3 items?".
    static func title(for items: [ManagedSourceItem]) -> String {
        items.count == 1 ? "Remove “\(items[0].title)”?" : "Remove \(items.count) items?"
    }

    private static func comparable(_ text: String) -> String {
        var value = text.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        while value.hasSuffix("/") {
            value.removeLast()
        }
        if value.hasPrefix("http://") {
            value = "https://" + value.dropFirst("http://".count)
        }
        return value
    }
}
