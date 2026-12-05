import Testing
@testable import MangaCore

struct DefaultCategoryCoverageTests {
    @Test func offKeepsDefault() {
        #expect(!DefaultCategoryCoverage.hidesDefault(enabled: false, defaultItems: [1, 2], smartGroups: [[1, 2]]))
    }

    @Test func hidesWhenEveryTitleIsCovered() {
        #expect(DefaultCategoryCoverage.hidesDefault(
            enabled: true,
            defaultItems: [1, 2, 3],
            smartGroups: [[1, 9], [2, 3]]
        ))
    }

    @Test func showsWhenOneTitleIsUncovered() {
        #expect(!DefaultCategoryCoverage.hidesDefault(
            enabled: true,
            defaultItems: [1, 2, 4],
            smartGroups: [[1], [2, 3]]
        ))
    }

    @Test func needsAVisibleSmartCategory() {
        #expect(!DefaultCategoryCoverage.hidesDefault(enabled: true, defaultItems: [Int](), smartGroups: []))
        #expect(!DefaultCategoryCoverage.hidesDefault(enabled: true, defaultItems: [1], smartGroups: []))
    }

    @Test func emptyDefaultHidesBesideASmartCategory() {
        #expect(DefaultCategoryCoverage.hidesDefault(enabled: true, defaultItems: [Int](), smartGroups: [[]]))
    }
}
