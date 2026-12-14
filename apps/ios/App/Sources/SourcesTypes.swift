import ExtensionRuntime
import Foundation
import MangaCore
import MediaCore
import MediaRuntime
import NovelRuntime

/// One thing installed or set up, whatever it is: a manga or anime source, a novel plugin, an add-on, a plugin
/// repository or a server. The page lists these together.
struct SourceListItem: Identifiable, Hashable {
    enum Target: Hashable {
        /// An installed manga package by its entry ID (`js:<pkg>`, `aix:<id>`).
        case manga(entryID: String)
        case media(Int64)
        case novel(sourceID: Int64, pluginID: String)
        case addon(key: String)
        case pluginRepo(url: String)
        case jellyfin(Int64)
        case share(Int64)
        case suwayomi(Int64)
        case bookServer(Int64)
    }

    let id: String
    let target: Target
    var name: String
    /// "English", "Movies & TV · 3 catalogs": the line before the health words.
    var detail: String
    /// MANGA, ANIME, NOVEL, ADD-ON, SERVER…
    var badge: String
    var iconURL: URL?
    var tabs: Set<ExtensionsTab>
    var health: SourceHealthLine
    /// The source IDs library titles use.
    var sourceIDs: [Int64] = []
    var repository: String?
    var version: String?

    var isServer: Bool {
        switch target {
        case .jellyfin, .share, .suwayomi, .bookServer: true
        default: false
        }
    }

    var isSource: Bool {
        switch target {
        case .manga, .media, .novel: true
        default: false
        }
    }
}

/// A source a repository offers, from any of the three catalogs.
struct AvailableItem: Identifiable, Hashable {
    enum Origin: Hashable {
        case manga(SourceEntry)
        case media(MediaRepoEntry)
        case novel(NovelRepoEntry)
        /// A Nuvio or SkyStream provider: set up when its repo is added, not installed on its own.
        case provider(repository: String, id: String)
    }

    let origin: Origin
    let id: String
    let name: String
    let lang: String
    /// "English · v1.2".
    let detail: String
    let badge: String
    let iconURL: URL?
    let tabs: Set<ExtensionsTab>
    let repository: String
    let runnable: Bool
    var installed: Bool
    var hasUpdate = false
    /// From a repo Yorin does not check (a Zangetsu media repo).
    let unverified: Bool
    let nsfw: Bool
    /// Marked popular by the repository. No repository format says so yet, so this is false for now.
    var popular = false

    init(_ entry: SourceEntry, installed: Bool, hasUpdate: Bool) {
        origin = .manga(entry)
        id = entry.id
        name = entry.name
        lang = entry.lang
        detail = "\(SourceSections.languageName(entry.lang)) · \(entry.versionName)"
        badge = "MANGA"
        iconURL = entry.iconURL
        tabs = [.manga]
        repository = entry.repositoryURL.absoluteString
        if case let .javaScript(info, _) = entry.origin {
            runnable = info.api <= extensionHostAPILevel
        } else {
            runnable = true
        }
        self.installed = installed
        self.hasUpdate = hasUpdate
        unverified = false
        nsfw = entry.isNSFW
    }

    init(_ entry: MediaRepoEntry, installed: Bool, hasUpdate: Bool) {
        origin = .media(entry)
        id = "media:\(entry.id)"
        name = entry.name
        lang = entry.lang
        let types = Set(entry.types.map { $0.lowercased() })
        let isAnime = types.isEmpty || types.contains("anime")
        badge = isAnime ? "ANIME" : "MOVIES & TV"
        var tabs: Set<ExtensionsTab> = []
        if isAnime {
            tabs.insert(.anime)
        }
        if !types.isDisjoint(with: ["tv", "movie", "movies", "series"]) {
            tabs.insert(.moviesTV)
        }
        self.tabs = tabs
        detail = "\(SourceSections.languageName(entry.lang)) · v\(entry.version)"
        iconURL = entry.iconURL
        repository = entry.repository.absoluteString
        runnable = entry.isSupported
        self.installed = installed
        self.hasUpdate = hasUpdate
        unverified = !entry.isVerified
        nsfw = entry.nsfw
    }

    init(_ entry: NovelRepoEntry, installed: Bool, hasUpdate: Bool) {
        origin = .novel(entry)
        id = "novel:\(entry.pluginID)"
        name = entry.name
        lang = entry.lang
        detail = "\(SourceSections.languageName(entry.lang)) · v\(entry.version)"
        badge = "NOVEL"
        iconURL = entry.iconURL
        tabs = [.novels]
        repository = entry.repository.absoluteString
        runnable = true
        self.installed = installed
        self.hasUpdate = hasUpdate
        unverified = false
        nsfw = false
    }

    @MainActor init(provider entry: NuvioProviderEntry, repository: String) {
        origin = .provider(repository: repository, id: entry.id)
        id = "provider:\(repository)|\(entry.id)"
        name = entry.name
        lang = "all"
        let types = entry.supportedTypes.map { $0 == .movie ? "Movies" : "TV" }
        detail = ([entry.version.map { "v\($0)" }] + [types.isEmpty ? nil : types.joined(separator: " and ")])
            .compactMap(\.self).joined(separator: " · ")
        badge = "PLUGIN"
        iconURL = nil
        tabs = [.anime, .moviesTV]
        self.repository = repository
        runnable = NuvioPlugins.usable(entry)
        installed = false
        unverified = false
        nsfw = false
    }

    /// What `SourceGrouping.groupAvailable` reads.
    func grouping(markingInstalled: Bool = true) -> AvailableSource {
        AvailableSource(
            id: id,
            name: name,
            lang: lang,
            popular: popular,
            runnable: runnable,
            installed: markingInstalled && installed
        )
    }
}

/// A repository, source list or plugin repository the user added.
struct SourceRepoItem: Identifiable, Hashable {
    let url: String
    var name: String
    /// What it is: the detected kind of its address.
    let kind: SourceLinkKind
    /// Sources it offers, and how many of them are installed.
    var offered = 0
    var installed = 0
    /// Checked by hash (our manga and media repos), or "Unverified".
    var signed: Bool?

    var id: String {
        url
    }

    var tab: ExtensionsTab {
        switch kind {
        case .mangaRepo, .aidokuList: .manga
        case .novelRepo: .novels
        default: .moviesTV
        }
    }

    var formatLabel: String {
        switch kind {
        case .mangaRepo: "Manga repo"
        case .aidokuList: "Aidoku list"
        case .mediaRepo: "Anime and movie repo"
        case .novelRepo: "Book plugin repo"
        case .nuvioRepo: "Nuvio repo"
        case .skystreamRepo: "SkyStream repo"
        default: "Repo"
        }
    }

    var detail: String {
        var parts = [formatLabel]
        if offered > 0 {
            parts.append("\(offered) sources")
        }
        if let signed {
            parts.append(signed ? "signed" : "unverified")
        }
        return parts.joined(separator: " · ")
    }
}
