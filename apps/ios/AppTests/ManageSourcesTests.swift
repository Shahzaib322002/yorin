import Foundation
import Testing
@testable import Tachiyomi

struct ManageSourcesLogicTests {
    private let repo = ManagedSourceItem(
        kind: .mangaRepository(url: "https://example.org/repo/index.json", aidoku: false),
        section: .repositories,
        title: "Example"
    )
    private let other = ManagedSourceItem(
        kind: .mangaRepository(url: "https://other.org/index.json", aidoku: false),
        section: .repositories,
        title: "Other"
    )
    private var items: [ManagedSourceItem] {
        [
            repo,
            other,
            ManagedSourceItem(
                kind: .mangaPackage(entryID: "js:a"),
                section: .sources,
                title: "Alpha",
                subtitle: "English",
                repository: "http://EXAMPLE.org/repo/index.json/",
                sourceIDs: [1, 2]
            ),
            ManagedSourceItem(
                kind: .mangaPackage(entryID: "js:b"),
                section: .sources,
                title: "Beta",
                repository: "https://example.org/repo/index.json",
                sourceIDs: [3]
            ),
            ManagedSourceItem(
                kind: .mangaPackage(entryID: "aix:c"),
                section: .sources,
                title: "Gamma",
                repository: "https://other.org/index.json",
                sourceIDs: [4]
            ),
            ManagedSourceItem(kind: .suwayomiServer(9), section: .servers, title: "Home", sourceIDs: [5]),
        ]
    }

    @Test func repositoryAddressesCompareLoosely() {
        #expect(ManageSourcesLogic.sameRepository("https://a.org/x/", "HTTP://a.org/x"))
        #expect(!ManageSourcesLogic.sameRepository("https://a.org/x", "https://a.org/y"))
    }

    @Test func findsTheSourcesARepositoryInstalled() {
        let sources = ManageSourcesLogic.sources(of: repo, in: items).map(\.title)
        #expect(sources == ["Alpha", "Beta"])
        #expect(ManageSourcesLogic.sources(of: items[2], in: items).isEmpty, "a source has no sources of its own")
    }

    @Test func removalTakesSourcesFirstAndOnlyWhenAsked() {
        let with = ManageSourcesLogic.removal(of: [repo], in: items, includeSources: true)
        #expect(with.map(\.title) == ["Alpha", "Beta", "Example"])
        let without = ManageSourcesLogic.removal(of: [repo], in: items, includeSources: false)
        #expect(without.map(\.title) == ["Example"])
        // A source selected along with its repository is removed once.
        let both = ManageSourcesLogic.removal(of: [items[2], repo], in: items, includeSources: true)
        #expect(both.map(\.title) == ["Alpha", "Beta", "Example"])
        #expect(ManageSourcesLogic.extraSources(of: [items[2], repo], in: items).map(\.title) == ["Beta"])
    }

    @Test func countsLibraryTitlesOncePerSource() {
        let counts: [Int64: Int] = [1: 4, 2: 1, 3: 10, 5: 2]
        let plan = ManageSourcesLogic.removal(of: [repo], in: items, includeSources: true)
        #expect(ManageSourcesLogic.libraryCount(plan, counts: counts) == 15)
        #expect(ManageSourcesLogic.libraryCount([items[5]], counts: counts) == 2)
        #expect(ManageSourcesLogic.libraryCount([repo], counts: counts) == 0)
    }

    @Test func searchGroupingAndCollapse() {
        #expect(ManageSourcesLogic.filter(items, query: "english").map(\.title) == ["Alpha"])
        #expect(ManageSourcesLogic.filter(items, query: "  ").count == items.count)
        let groups = ManageSourcesLogic.grouped(items)
        #expect(groups.map(\.section) == [.repositories, .sources, .servers])
        #expect(groups[1].items.map(\.title) == ["Alpha", "Beta", "Gamma"])
        #expect(ManageSourcesLogic.startsCollapsed(count: 40, searching: false))
        #expect(!ManageSourcesLogic.startsCollapsed(count: 40, searching: true))
        #expect(!ManageSourcesLogic.startsCollapsed(count: 3, searching: false))
        #expect(ManageSourcesLogic.title(for: [repo]) == "Remove “Example”?")
        #expect(ManageSourcesLogic.title(for: [repo, other]) == "Remove 2 items?")
    }

    @Test func repositoryGroups() {
        let repos = items.filter(\.isRepository)
        var rows = items.filter { $0.section == .sources }
        rows.append(ManagedSourceItem(
            kind: .mangaPackage(entryID: "js:z"),
            section: .sources,
            title: "Zeta",
            isBroken: true
        ))
        rows.append(ManagedSourceItem(kind: .mangaPackage(entryID: "js:y"), section: .sources, title: "Aaa"))
        let groups = ManageSourcesLogic.repositoryGroups(rows, repositories: repos)
        #expect(groups.map(\.title) == ["Example", "Other", "Other sources"])
        #expect(groups[0].items.map(\.title) == ["Alpha", "Beta"])
        #expect(groups[2].items.map(\.title) == ["Zeta", "Aaa"], "broken first")
        let big = ManageSourcesLogic.SourceGroup(id: "g", title: "g", items: Array(repeating: rows[0], count: 9))
        #expect(!ManageSourcesLogic.isExpanded(group: big, searching: false, flipped: []))
        #expect(ManageSourcesLogic.isExpanded(group: big, searching: false, flipped: ["g"]))
        #expect(ManageSourcesLogic.isExpanded(group: big, searching: true, flipped: []))
    }
}
