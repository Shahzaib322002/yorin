import ExtensionRuntime
import Foundation
import MangaCore
import MediaCore
import MediaRuntime
import NovelRuntime
import SourceRuntime

/// One thing installed or set up, whatever it is: a manga or anime source, a novel plugin, an add-on, a plugin
/// repository or a server. The page lists these together.
struct SourceListItem: Identifiable, Hashable {
    enum Target: Hashable {
        /// An installed manga package by its entry ID (`js:<pkg>`, `aix:<id>`).
        case manga(entryID: String)
        /// An extension running on this iPhone (Mihon or Aniyomi), by its package.
        case local(pkg: String)
        case media(Int64)
        case novel(sourceID: Int64, pluginID: String)
        case addon(key: String)
        case pluginRepo(url: String)
        /// A CloudStream repository on a Yorin server (this iPhone's engine or a paired one).
        case cloudStreamRepo(serverID: Int64, url: String)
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
    /// A header the page lists it under (a CloudStream repository's name), nil for the plain Add-ons list.
    var group: String?

    /// A plugin or CloudStream repository: listed under Repositories, apart from the sources it provides.
    var isRepository: Bool {
        switch target {
        case .pluginRepo, .cloudStreamRepo: true
        default: false
        }
    }

    var isCloudStreamRepo: Bool {
        if case .cloudStreamRepo = target {
            true
        } else {
            false
        }
    }

    var isServer: Bool {
        switch target {
        case .jellyfin, .share, .suwayomi, .bookServer: true
        default: false
        }
    }

    var isSource: Bool {
        switch target {
        case .manga, .local, .media, .novel: true
        default: false
        }
    }
}

/// A source a repository offers, from any of the three catalogs.
struct AvailableItem: Identifiable, Hashable {
    enum Origin: Hashable {
        case manga(SourceEntry)
        /// An extension of a Mihon or Aniyomi repository, installed on this iPhone.
        case local(LocalAvailableExtension, repository: String)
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

    init(_ entry: LocalAvailableExtension, repository: String, installed: Bool, hasUpdate: Bool) {
        origin = .local(entry, repository: repository)
        id = "local:\(entry.pkg)"
        name = entry.displayName
        lang = entry.lang
        detail = "\(SourceSections.languageName(entry.lang)) · v\(entry.versionName)"
        badge = entry.isAnime ? "ANIME" : "MANGA"
        iconURL = entry.iconUrl.flatMap(URL.init(string:))
        tabs = [entry.isAnime ? .anime : .manga]
        self.repository = repository
        runnable = entry.isSupportedLib
        self.installed = installed
        self.hasUpdate = hasUpdate
        unverified = false
        // SAFE is a value too; only NSFW and MIXED (some sources are adult) count as 18+.
        let warning = entry.contentWarning?.uppercased() ?? ""
        nsfw = warning.hasSuffix("NSFW") || warning.hasSuffix("MIXED")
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
    /// A Mihon (Manga) or Aniyomi (Anime) repository whose extensions run on this iPhone: the tab it is listed in.
    var onDevice: ExtensionsTab?

    var id: String {
        url
    }

    var tab: ExtensionsTab {
        if let onDevice {
            return onDevice
        }
        switch kind {
        case .mangaRepo, .aidokuList: return .manga
        case .novelRepo: return .novels
        default: return .moviesTV
        }
    }

    var formatLabel: String {
        if let onDevice {
            return onDevice == .anime ? "Aniyomi repo" : "Mihon repo"
        }
        switch kind {
        case .mangaRepo: return "Manga repo"
        case .aidokuList: return "Aidoku list"
        case .mediaRepo: return "Anime and movie repo"
        case .novelRepo: return "Book plugin repo"
        case .nuvioRepo: return "Nuvio repo"
        case .skystreamRepo: return "SkyStream repo"
        default: return "Repo"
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
