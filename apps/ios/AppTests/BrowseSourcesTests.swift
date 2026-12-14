import Foundation
import Testing
@testable import Tachiyomi

/// Browse › Sources and Settings › Sources: how the list is grouped and ordered, which sources go in Get more, and
/// how a repository page splits its sources. Example names only.
struct BrowseSourcesTests {
    // MARK: The list

    private let sources = [
        SourceItem(id: 1, name: "Kumo Anime", lang: "en", supportsLatest: true),
        SourceItem(id: 2, name: "Hikari Stream", lang: "en", supportsLatest: true),
        SourceItem(id: 3, name: "Aozora", lang: "en", supportsLatest: true),
        SourceItem(id: 4, name: "Sakura Subs", lang: "en", supportsLatest: true),
        SourceItem(id: 5, name: "Yoru TV", lang: "ja", supportsLatest: true),
    ]

    private func titles(_ options: BrowseSourcesOptions, pinned: Set<String> = ["2"]) -> [SourceSections.Section] {
        SourceSections.make(
            sources: sources, pinned: pinned, hidden: [], languages: ["en", "ja"], lastUsed: 1, options: options
        )
    }

    @Test func defaultOrderIsLastUsedPinnedThenLanguages() {
        let sections = titles(BrowseSourcesOptions())
        #expect(sections.map(\.title) == [
            "Last used",
            "Pinned",
            SourceSections.languageName("en"),
            SourceSections.languageName("ja"),
        ])
        #expect(sections[0].sources.map(\.id) == [1])
        #expect(sections[1].sources.map(\.id) == [2])
        // Neither is repeated under its language.
        #expect(sections[2].sources.map(\.id) == [3, 4])
        #expect(sections[3].sources.map(\.id) == [5])
    }

    @Test func hidingLastUsedPutsItBackInItsLanguage() {
        var options = BrowseSourcesOptions()
        options.showLastUsed = false
        let sections = titles(options)
        #expect(sections.map(\.title).first == "Pinned")
        #expect(sections[1].sources.map(\.id) == [3, 1, 4])
    }

    @Test func hidingPinnedPutsThemBackInTheirLanguage() {
        var options = BrowseSourcesOptions()
        options.showPinned = false
        let sections = titles(options)
        #expect(sections.map(\.title).first == "Last used")
        #expect(sections.contains { $0.kind == .pinned } == false)
        #expect(sections[1].sources.map(\.id) == [3, 2, 4])
    }

    @Test func oneListIsAToZWithACount() {
        var options = BrowseSourcesOptions()
        options.groupByLanguage = false
        let sections = titles(options)
        #expect(sections.map(\.title) == ["Last used", "Pinned", "Sources · 3"])
        #expect(sections[2].sources.map(\.name) == ["Aozora", "Sakura Subs", "Yoru TV"])
        #expect(sections[2].id == "all")
    }

    @Test func oneListWithEverySectionOffIsEverySource() {
        let options = BrowseSourcesOptions(showLastUsed: false, showPinned: false, groupByLanguage: false)
        let sections = titles(options)
        #expect(sections.count == 1)
        #expect(sections[0].title == "Sources · 5")
        #expect(sections[0].sources.map(\.name) == ["Aozora", "Hikari Stream", "Kumo Anime", "Sakura Subs", "Yoru TV"])
    }

    @Test func serversStayInTheirOwnSectionInOneList() {
        let mac = SourceServer(id: 9, name: "Mac")
        let list = sources + [SourceItem(id: 6, name: "Lantern", lang: "en", supportsLatest: true, server: mac)]
        var options = BrowseSourcesOptions()
        options.groupByLanguage = false
        let sections = SourceSections.make(
            sources: list, pinned: [], hidden: [], languages: ["en", "ja"], lastUsed: -1, options: options
        )
        #expect(sections.map(\.title) == ["Mac · Suwayomi", "Sources · 5"])
    }

    @Test func aNothingToShowListHasNoSections() {
        let options = BrowseSourcesOptions(groupByLanguage: false)
        #expect(SourceSections.make(sources: [], pinned: [], hidden: [], languages: [], lastUsed: -1, options: options)
            .isEmpty)
    }

    // MARK: Languages

    @Test func languageKeysFoldMultiAndEmptyIntoAll() {
        #expect(SourcesLogic.languageKey("Multi") == "all")
        #expect(SourcesLogic.languageKey("") == "all")
        #expect(SourcesLogic.languageKey("EN") == "en")
        #expect(SourcesLogic.isInLanguages("multi", ["all"]))
        #expect(!SourcesLogic.isInLanguages("ja", ["en"]))
        #expect(SourcesLogic.isInLanguages("ja", []))
    }

    // MARK: Get more

    private func candidate(
        _ id: String, _ repo: String, lang: String = "en", tabs: Set<ExtensionsTab> = [.anime],
        installed: Bool = false, runnable: Bool = true, installable: Bool = true
    ) -> SourcesLogic.Candidate {
        SourcesLogic.Candidate(
            id: id, repository: repo, name: id, lang: lang, tabs: tabs,
            installed: installed, runnable: runnable, installable: installable
        )
    }

    private let repos = [
        SourcesLogic.Repo(url: "https://example.org/a/index.json", name: "Example Repo", tab: .anime),
        SourcesLogic.Repo(url: "https://example.org/b/index.json", name: "Other Example", tab: .anime),
        SourcesLogic.Repo(url: "https://example.org/c/index.json", name: "Quiet Example", tab: .anime),
    ]

    @Test func getMoreHasACardPerRepositoryWithSourcesLeft() {
        let items = [
            candidate("Ribbon", "https://example.org/a/index.json"),
            candidate("Moon Gate", "https://example.org/a/index.json"),
            candidate("Tsuki Dub", "https://example.org/a/index.json", lang: "ja"),
            candidate("Umi", "https://example.org/b/index.json"),
            candidate("Done", "https://example.org/c/index.json", installed: true),
        ]
        let cards = SourcesLogic.getMore(items, repos: repos, tab: .anime, languages: ["en", "ja"])
        #expect(cards.map(\.name) == ["Example Repo", "Other Example"])
        #expect(cards[0].ids == ["Moon Gate", "Ribbon", "Tsuki Dub"])
        #expect(cards[0].languages == ["en", "ja"])
        #expect(cards[1].ids == ["Umi"])
    }

    @Test func getMoreKeepsTheRepositoryOrderNotTheSize() {
        let items = [
            candidate("One", "https://example.org/a/index.json"),
            candidate("Two", "https://example.org/b/index.json"),
            candidate("Three", "https://example.org/b/index.json"),
        ]
        let cards = SourcesLogic.getMore(items, repos: repos, tab: .anime, languages: ["en"])
        #expect(cards.map(\.name) == ["Example Repo", "Other Example"])
    }

    @Test func getMoreLeavesOutWhatDoesNotBelong() {
        let items = [
            candidate("Wrong kind", "https://example.org/a/index.json", tabs: [.manga]),
            candidate("Wrong language", "https://example.org/a/index.json", lang: "fr"),
            candidate("Cannot run", "https://example.org/a/index.json", runnable: false),
            candidate("Provider", "https://example.org/a/index.json", installable: false),
            candidate("Keeper", "https://example.org/a/index.json"),
            candidate("Multi source", "https://example.org/a/index.json", lang: "multi"),
        ]
        let cards = SourcesLogic.getMore(items, repos: repos, tab: .anime, languages: ["en", "all"])
        #expect(cards.map(\.ids) == [["Keeper", "Multi source"]])
    }

    @Test func getMoreFollowsTheSearchAndTheSameAddressWrittenTwoWays() {
        let items = [
            candidate("Moon Gate", "http://example.org/a/index.json/"),
            candidate("Ribbon", "https://example.org/a/index.json"),
        ]
        let cards = SourcesLogic.getMore(items, repos: repos, tab: .anime, languages: ["en"], query: "moon")
        #expect(cards.count == 1)
        #expect(cards[0].ids == ["Moon Gate"])
    }

    @Test func aRepositoryTheUserDidNotListStillGetsACard() {
        let items = [candidate("Stray", "https://elsewhere.example/index.json")]
        let cards = SourcesLogic.getMore(items, repos: repos, tab: .anime, languages: ["en"])
        #expect(cards.map(\.ids) == [["Stray"]])
    }

    @Test func anAnimeAndMoviesSourceIsOfferedInBothModes() {
        let items = [candidate("Both", "https://example.org/a/index.json", tabs: [.anime, .moviesTV])]
        #expect(SourcesLogic.getMore(items, repos: repos, tab: .anime, languages: ["en"]).count == 1)
        #expect(SourcesLogic.getMore(items, repos: repos, tab: .moviesTV, languages: ["en"]).count == 1)
        #expect(SourcesLogic.getMore(items, repos: repos, tab: .manga, languages: ["en"]).isEmpty)
    }

    @Test func cardLineNamesTheLanguages() {
        #expect(SourcesLogic.cardLine(count: 12, languages: ["en", "ja"])
            == "12 not installed · \(SourceSections.languageName("en")), \(SourceSections.languageName("ja"))")
        #expect(SourcesLogic.cardLine(count: 1, languages: []) == "1 not installed")
        #expect(SourcesLogic.cardPreview == 3)
    }

    // MARK: Repository page

    private let mixed: [SourcesLogic.Candidate] = [
        SourcesLogic.Candidate(id: "m1", repository: "r", name: "Atlas", lang: "en", tabs: [.manga], installed: true),
        SourcesLogic.Candidate(id: "m2", repository: "r", name: "Beacon", lang: "en", tabs: [.manga]),
        SourcesLogic.Candidate(
            id: "a1", repository: "r", name: "Kumo Anime", lang: "en", tabs: [.anime], installed: true, hasUpdate: true
        ),
        SourcesLogic.Candidate(id: "a2", repository: "r", name: "Aozora", lang: "en", tabs: [.anime], installed: true),
        SourcesLogic.Candidate(id: "a3", repository: "r", name: "Moon Gate", lang: "en", tabs: [.anime]),
        SourcesLogic.Candidate(id: "a4", repository: "r", name: "Tsuki Dub", lang: "ja", tabs: [.anime]),
        SourcesLogic.Candidate(id: "a5", repository: "r", name: "Umi", lang: "fr", tabs: [.anime]),
        SourcesLogic.Candidate(id: "a6", repository: "r", name: "Broken", lang: "en", tabs: [.anime], runnable: false),
    ]

    @Test func kindsListTheKindsARepositoryHasWithCounts() {
        let kinds = SourcesLogic.kinds(mixed)
        #expect(kinds.map(\.tab) == [.manga, .anime])
        #expect(kinds.map(\.count) == [2, 6])
    }

    @Test func progressCountsOneKindOrAll() {
        #expect(SourcesLogic.progress(mixed, tab: .anime) == .init(installed: 2, total: 6, updates: 1))
        #expect(SourcesLogic.progress(mixed, tab: .manga) == .init(installed: 1, total: 2, updates: 0))
        #expect(SourcesLogic.progress(mixed, tab: nil) == .init(installed: 3, total: 8, updates: 1))
        #expect(SourcesLogic.installedLine(.init(installed: 18, total: 41)) == "18 of 41 installed")
        #expect(SourcesLogic.progress([], tab: nil).fraction == 0)
        #expect(SourcesLogic.updatesLine(1) == "1 update")
        #expect(SourcesLogic.updatesLine(2) == "2 updates")
    }

    @Test func listsShowInstalledWithUpdatesFirstAndNotInstalledInYourLanguages() {
        let lists = SourcesLogic.lists(mixed, tab: .anime, languages: ["en", "ja"])
        #expect(lists.installed == ["a1", "a2"])
        #expect(lists.updates == ["a1"])
        // French is not yours and the broken one does not run here.
        #expect(lists.notInstalled == ["a3", "a4"])
    }

    @Test func allKindsListsEveryKind() {
        let lists = SourcesLogic.lists(mixed, tab: nil, languages: ["en"])
        #expect(lists.installed == ["a1", "a2", "m1"])
        #expect(lists.notInstalled == ["m2", "a3"])
    }

    @Test func installAllNamesTheLanguage() {
        #expect(SourcesLogic
            .installAllTitle(count: 12, languages: ["en"]) == "Install all \(SourceSections.languageName("en")) (12)")
        #expect(SourcesLogic.installAllTitle(count: 4, languages: ["en", "ja"]) == "Install all in your languages (4)")
        #expect(SourcesLogic.installAllTitle(count: 4, languages: []) == "Install all in your languages (4)")
    }

    // MARK: Settings › Sources

    @Test func sectionsFollowTheModesThatAreOn() {
        #expect(SourcesLogic.sectionTabs(modes: [.novels, .manga]) == [.manga, .novels])
        #expect(SourcesLogic.sectionTabs(modes: [.anime, .moviesTV]) == [.anime, .moviesTV])
        #expect(SourcesLogic.sectionTabs(modes: [.moviesTV]) == [.moviesTV])
    }

    @Test func aRepositoryWithSeveralKindsIsInEachSection() {
        let list = [
            SourcesLogic.Repo(url: "https://example.org/r", name: "Example Repo", tab: .manga),
            SourcesLogic.Repo(url: "https://example.org/new", name: "Fresh Example", tab: .anime),
            SourcesLogic.Repo(url: "https://example.org/novels", name: "Example Novels", tab: .novels),
        ]
        let items = mixed.map { source in
            SourcesLogic.Candidate(
                id: source.id, repository: "https://example.org/r", name: source.name, lang: source.lang,
                tabs: source.tabs
            )
        }
        #expect(SourcesLogic.repos(list, items: items, tab: .manga).map(\.name) == ["Example Repo"])
        // The index of Fresh Example has not loaded, so it stays in the section of its own kind.
        #expect(SourcesLogic.repos(list, items: items, tab: .anime).map(\.name) == ["Example Repo", "Fresh Example"])
        #expect(SourcesLogic.repos(list, items: items, tab: .novels).map(\.name) == ["Example Novels"])
        #expect(SourcesLogic.repos(list, items: items, tab: .moviesTV).isEmpty)
    }

    @Test func addOnsServeAnimeOnlyWhenTheyTakeAnimeIDs() {
        #expect(SourcesLogic.addonTabs(servesAnime: true) == [.anime, .moviesTV])
        #expect(SourcesLogic.addonTabs(servesAnime: false) == [.moviesTV])
    }

    @Test func summariesJoinWhatThereIs() {
        #expect(SourcesLogic.summary([(5, "source"), (2, "add-on")]) == "5 sources and 2 add-ons")
        #expect(SourcesLogic.summary([(0, "source"), (3, "add-on")]) == "3 add-ons")
        #expect(SourcesLogic.summary([(3, "plugin"), (1, "catalog")]) == "3 plugins and 1 catalog")
        #expect(SourcesLogic.summary([(0, "plugin")]) == nil)
        #expect(SourcesLogic.count(1, "source") == "1 source")
    }

    // MARK: Device settings

    @Test func theViewOptionsAreAllOnByDefault() {
        let options = BrowseSourcesOptions()
        #expect(options.showLastUsed && options.showPinned && options.groupByLanguage && options.showGetMore)
        #expect(Set([
            BrowseSourcesKeys.lastUsed, BrowseSourcesKeys.pinned, BrowseSourcesKeys.groupByLanguage,
            BrowseSourcesKeys.getMore, BrowseSourcesKeys.everyTypeAsTabs,
            BrowseSourcesKeys.traditionalSegment, BrowseSourcesKeys.modernSegment,
        ]).count == 7)
    }
}
