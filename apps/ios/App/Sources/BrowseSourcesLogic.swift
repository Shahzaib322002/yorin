import Foundation
import MediaCore

/// The four switches of "Show in Sources" (Browse › Sources, the sliders button) and the two Browse settings that
/// shape the list. Device settings, kept in `UserDefaults` and read with `@AppStorage` by every screen that shows
/// them, so a section's Hide button and the sheet flip the same value.
enum BrowseSourcesKeys {
    static let lastUsed = "browse_sources_show_last_used"
    static let pinned = "browse_sources_show_pinned"
    static let groupByLanguage = "browse_sources_group_by_language"
    /// Also Settings › Browse › "Get more below your sources".
    static let getMore = "browse_sources_show_get_more"
    /// Settings › Browse › "Show every type as tabs".
    static let everyTypeAsTabs = "browse_sources_every_type_as_tabs"
    /// The Discover | Sources segment (0 Discover, 1 Sources) of Traditional and Modern Browse.
    static let traditionalSegment = "browse_sources_segment_traditional"
    static let modernSegment = "browse_sources_segment_modern"
}

struct BrowseSourcesOptions: Equatable {
    var showLastUsed = true
    var showPinned = true
    var groupByLanguage = true
    var showGetMore = true
}

/// What Browse › Sources and Settings › Sources decide without a screen: which sources of the catalogs go in
/// Get more, how a repository's sources split into kinds and lists, and the words of the buttons.
enum SourcesLogic {
    /// One source a repository offers, reduced to what the rules read (so they are tested without extensions).
    struct Candidate: Hashable {
        let id: String
        let repository: String
        let name: String
        let lang: String
        let tabs: Set<ExtensionsTab>
        var installed = false
        var hasUpdate = false
        var runnable = true
        /// False for providers set up with their repository: they are never offered one by one.
        var installable = true
    }

    /// A repository the user added: its address, shown name and the kind it was detected as.
    struct Repo: Hashable {
        let url: String
        let name: String
        let tab: ExtensionsTab
    }

    /// One Get more card: a repository and the sources of the mode it still offers.
    struct Card: Equatable {
        let url: String
        let name: String
        /// Every source of the card, A to Z.
        let ids: [String]
        /// Language codes, the user's order.
        let languages: [String]
    }

    // MARK: Languages

    /// `multi`, `all` and an empty code are all `all`; the rest compare without case.
    static func languageKey(_ code: String) -> String {
        let lowered = code.lowercased()
        return lowered.isEmpty || lowered == "multi" ? "all" : lowered
    }

    /// Whether a source in `lang` is for one of the user's languages. No languages chosen means no filter.
    static func isInLanguages(_ lang: String, _ languages: Set<String>) -> Bool {
        if languages.isEmpty {
            return true
        }
        let wanted = Set(languages.map(languageKey))
        return wanted.contains(languageKey(lang))
    }

    // MARK: Get more

    /// Get more: for the mode's kind, a card per repository that still has sources to install in the user's
    /// languages, in the order of `repos` (then any unlisted repository, by name). Sources this device cannot run,
    /// providers, installed sources and names that miss the search are left out.
    static func getMore(
        _ candidates: [Candidate],
        repos: [Repo],
        tab: ExtensionsTab,
        languages: Set<String>,
        query: String = ""
    ) -> [Card] {
        let text = query.trimmingCharacters(in: .whitespaces)
        let offered = candidates.filter {
            !$0.installed && $0.runnable && $0.installable && $0.tabs.contains(tab)
                && isInLanguages($0.lang, languages)
                && (text.isEmpty || $0.name.localizedCaseInsensitiveContains(text))
        }
        var byRepo: [String: [Candidate]] = [:]
        for candidate in offered {
            byRepo[SourcesPageModel.key(candidate.repository), default: []].append(candidate)
        }
        var cards: [Card] = []
        var used = Set<String>()
        func card(url: String, name: String) {
            let key = SourcesPageModel.key(url)
            guard used.insert(key).inserted, let items = byRepo[key], !items.isEmpty else { return }
            let sorted = items.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
            let codes = SourceSections.sortedLanguages(Set(sorted.map { languageKey($0.lang) }))
            cards.append(Card(url: url, name: name, ids: sorted.map(\.id), languages: codes))
        }
        for repo in repos {
            card(url: repo.url, name: repo.name)
        }
        let unlisted = byRepo.keys.filter { !used.contains($0) }.sorted()
        for key in unlisted {
            if let first = byRepo[key]?.first {
                card(url: first.repository, name: first.repository)
            }
        }
        return cards
    }

    /// "12 not installed · English, Japanese".
    static func cardLine(count: Int, languages: [String]) -> String {
        let names = languages.map(SourceSections.languageName).joined(separator: ", ")
        return names.isEmpty ? "\(count) not installed" : "\(count) not installed · \(names)"
    }

    /// The first card shows its first three sources; "Show all N" opens the repository page.
    static let cardPreview = 3

    // MARK: Repositories

    /// What a repository offers of one kind (all kinds when `tab` is nil), as "18 of 41 installed" needs it.
    struct Progress: Equatable {
        var installed = 0
        var total = 0
        var updates = 0

        var fraction: Double {
            total == 0 ? 0 : Double(installed) / Double(total)
        }
    }

    static func progress(_ items: [Candidate], tab: ExtensionsTab?) -> Progress {
        var result = Progress()
        for item in items where tab == nil || item.tabs.contains(tab ?? .all) {
            result.total += 1
            if item.installed {
                result.installed += 1
                if item.hasUpdate {
                    result.updates += 1
                }
            }
        }
        return result
    }

    /// "18 of 41 installed"; the update count is added by the row ("· 2 updates").
    static func installedLine(_ progress: Progress) -> String {
        "\(progress.installed) of \(progress.total) installed"
    }

    static func updatesLine(_ count: Int) -> String {
        "\(count) update\(count == 1 ? "" : "s")"
    }

    /// The kinds a repository has, in the order of the chips, each with its count of sources (all languages).
    static func kinds(_ items: [Candidate]) -> [(tab: ExtensionsTab, count: Int)] {
        [ExtensionsTab.manga, .anime, .moviesTV, .novels].compactMap { tab in
            let count = items.count { $0.tabs.contains(tab) }
            return count == 0 ? nil : (tab, count)
        }
    }

    /// The repository page's two lists for a kind (all kinds when nil): installed sources (all languages, so no
    /// update is out of reach) and the not installed ones in the user's languages that this device can run.
    struct Lists: Equatable {
        var installed: [String]
        var notInstalled: [String]
        var updates: [String]
    }

    static func lists(_ items: [Candidate], tab: ExtensionsTab?, languages: Set<String>) -> Lists {
        let ofKind = items.filter { tab == nil || $0.tabs.contains(tab ?? .all) }
        func byName(_ list: [Candidate]) -> [Candidate] {
            list.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
        }
        // Updates first, as the board lists them, then A to Z.
        let installed = ofKind.filter(\.installed).sorted {
            $0.hasUpdate != $1.hasUpdate
                ? $0.hasUpdate
                : $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending
        }
        let missing = byName(ofKind.filter {
            !$0.installed && $0.runnable && $0.installable && isInLanguages($0.lang, languages)
        })
        return Lists(
            installed: installed.map(\.id),
            notInstalled: missing.map(\.id),
            updates: installed.filter(\.hasUpdate).map(\.id)
        )
    }

    /// "Install all English (12)"; with several languages, "Install all in your languages (12)".
    static func installAllTitle(count: Int, languages: Set<String>) -> String {
        let keys = Set(languages.map(languageKey))
        if keys.count == 1, let only = keys.first {
            return "Install all \(SourceSections.languageName(only)) (\(count))"
        }
        return "Install all in your languages (\(count))"
    }

    // MARK: Settings › Sources

    /// The sections of Settings › Sources: one per mode that is on, in the order of the mode chip.
    static func sectionTabs(modes: [MediaMode]) -> [ExtensionsTab] {
        MediaMode.allCases.filter(modes.contains).map { ExtensionsTab(mode: $0) }
    }

    /// The repositories of a section: those with sources of the kind, or whose own kind it is while their index
    /// has not loaded. A repository with several kinds is in each of them.
    static func repos(_ repos: [Repo], items: [Candidate], tab: ExtensionsTab) -> [Repo] {
        repos.filter { repo in
            let key = SourcesPageModel.key(repo.url)
            let mine = items.filter { SourcesPageModel.key($0.repository) == key }
            return mine.isEmpty ? repo.tab == tab : mine.contains { $0.tabs.contains(tab) }
        }
    }

    /// Whether a Stremio-compatible add-on shows in the Anime list and the Movies & TV list. Anime takes only the
    /// ones that answer anime ids; Movies & TV takes every one.
    /// A CloudStream extension whose types are known (`cloudStream`) goes by them instead: anime types list it under
    /// Anime, anything else under Movies & TV, mixed in both.
    static func addonTabs(servesAnime: Bool, cloudStream: CloudStreamModes.Serves? = nil) -> Set<ExtensionsTab> {
        if let cloudStream {
            var tabs: Set<ExtensionsTab> = []
            if cloudStream.anime {
                tabs.insert(.anime)
            }
            if cloudStream.moviesTV {
                tabs.insert(.moviesTV)
            }
            return tabs
        }
        return servesAnime ? [.anime, .moviesTV] : [.moviesTV]
    }

    /// "5 sources", "1 add-on".
    static func count(_ number: Int, _ noun: String) -> String {
        "\(number) \(noun)\(number == 1 ? "" : "s")"
    }

    /// "5 sources and 2 add-ons": the parts that are not zero, joined; nil when all are zero.
    static func summary(_ parts: [(Int, String)]) -> String? {
        let named = parts.filter { $0.0 > 0 }.map { count($0.0, $0.1) }
        switch named.count {
        case 0: return nil
        case 1: return named[0]
        default: return named.dropLast().joined(separator: ", ") + " and " + (named.last ?? "")
        }
    }
}
