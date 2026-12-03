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
}
