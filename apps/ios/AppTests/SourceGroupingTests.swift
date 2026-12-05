import Testing
@testable import Tachiyomi

struct SourceGroupingTests {
    @Test func ourSourcesAndAidokuAreListedApart() {
        let mixed = [
            SourceItem(id: 1, name: "Weeb Central", lang: "en", supportsLatest: true, runtime: "JS"),
            SourceItem(id: 2, name: "Bato", lang: "en", supportsLatest: true, runtime: "Aidoku"),
            SourceItem(id: 3, name: "MangaDex", lang: "all", supportsLatest: true, runtime: "Aidoku"),
            SourceItem(id: 4, name: "Comix", lang: "en", supportsLatest: true, runtime: "JS"),
        ]
        let sections = SourceSections.make(
            sources: mixed,
            pinned: [],
            hidden: [],
            languages: ["all", "en"],
            lastUsed: 0
        )
        let english = SourceSections.languageName("en")
        #expect(sections.map(\.title) == [
            "Our sources · \(english)", "Aidoku · \(SourceSections.languageName("all"))", "Aidoku · \(english)",
        ])
        #expect(sections[0].sources.map(\.id) == [4, 1])
        #expect(sections[2].sources.map(\.id) == [2])
    }

    /// Suwayomi sources are listed under their server (every language), before the installed ones, and are searched.
    @Test func suwayomiSourcesGroupUnderTheirServer() {
        let mac = SourceServer(id: 7, name: "Mac")
        let sources = [
            SourceItem(id: 1, name: "Weeb Central", lang: "en", supportsLatest: true, runtime: "JS"),
            SourceItem(id: 2, name: "Rawkuma", lang: "ja", supportsLatest: true, runtime: "Suwayomi", server: mac),
            SourceItem(id: 3, name: "Asura", lang: "en", supportsLatest: true, runtime: "Suwayomi", server: mac),
            SourceItem(id: 4, name: "Lector", lang: "es", supportsLatest: true, runtime: "JS"),
        ]
        let sections = SourceSections.make(sources: sources, pinned: ["3"], hidden: [], languages: ["en"], lastUsed: 0)
        #expect(sections.map(\.title) == [
            "Pinned", "Mac · Suwayomi", "Our sources · \(SourceSections.languageName("en"))",
        ])
        #expect(sections[0].sources.map(\.id) == [3])
        #expect(sections[1].sources.map(\.id) == [2])
        let searched = GlobalSearchModel.searchableSources(
            sources, pinned: [], hidden: [], languages: ["en"], onlyPinned: false
        )
        #expect(searched.map(\.id) == [3, 2, 1])
        #expect(SourceSections.servers(sources).map(\.server) == [mac])
    }
}
