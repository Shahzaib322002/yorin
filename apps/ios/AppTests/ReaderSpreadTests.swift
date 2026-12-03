import CoreGraphics
import Foundation
import Testing
@testable import Tachiyomi

struct ReaderSpreadTests {
    /// Pages `count` of chapter `chapter`, ids "c-i", followed by its transition.
    private func chapter(_ chapter: Int64, pages count: Int, wide: Set<Int> = []) -> [SpreadUnit] {
        (0 ..< count).map { SpreadUnit(id: "\(chapter)-\($0)", chapterID: chapter, wide: wide.contains($0)) }
            + [SpreadUnit(id: "transition-\(chapter)")]
    }

    private func ids(_ spreads: [ReaderSpread]) -> [[String]] {
        spreads.map(\.ids)
    }

    @Test func pairsPagesInReadingOrderWithTransitionsAlone() {
        let spreads = SpreadLayout.pair(chapter(1, pages: 5), shift: false)
        #expect(ids(spreads) == [["1-0", "1-1"], ["1-2", "1-3"], ["1-4"], ["transition-1"]])
        #expect(spreads.map(\.last) == ["1-1", "1-3", "1-4", "transition-1"])
    }

    @Test func widePagesStandAloneAndPairingRestartsAfterThem() {
        let spreads = SpreadLayout.pair(chapter(1, pages: 6, wide: [1, 4]), shift: false)
        #expect(ids(spreads) == [["1-0"], ["1-1"], ["1-2", "1-3"], ["1-4"], ["1-5"], ["transition-1"]])
    }

    @Test func shiftPutsEachChaptersFirstPageAlone() {
        let units = chapter(1, pages: 4) + chapter(2, pages: 3)
        #expect(ids(SpreadLayout.pair(units, shift: true)) == [
            ["1-0"], ["1-1", "1-2"], ["1-3"], ["transition-1"],
            ["2-0"], ["2-1", "2-2"], ["transition-2"],
        ])
        #expect(ids(SpreadLayout.pair(units, shift: false)) == [
            ["1-0", "1-1"], ["1-2", "1-3"], ["transition-1"],
            ["2-0", "2-1"], ["2-2"], ["transition-2"],
        ])
    }

    @Test func pagesOfDifferentChaptersNeverPair() {
        let units = [
            SpreadUnit(id: "1-0", chapterID: 1),
            SpreadUnit(id: "2-0", chapterID: 2),
            SpreadUnit(id: "2-1", chapterID: 2),
        ]
        #expect(ids(SpreadLayout.pair(units, shift: false)) == [["1-0"], ["2-0", "2-1"]])
    }

    @Test func screenOrderFollowsDirectionAndInversion() {
        let spread = ReaderSpread(ids: ["a", "b"])
        #expect(SpreadLayout.screenOrder(spread, rightToLeft: false, inverted: false) == ["a", "b"])
        // Right to left: the first page sits on the right.
        #expect(SpreadLayout.screenOrder(spread, rightToLeft: true, inverted: false) == ["b", "a"])
        #expect(SpreadLayout.screenOrder(spread, rightToLeft: false, inverted: true) == ["b", "a"])
        #expect(SpreadLayout.screenOrder(spread, rightToLeft: true, inverted: true) == ["a", "b"])
        #expect(SpreadLayout.screenOrder(ReaderSpread(ids: ["a"]), rightToLeft: true, inverted: false) == ["a"])
    }

    @Test func stepsMoveWholeSpreadsAndLandOnTheLaterPage() {
        let spreads = SpreadLayout.pair(chapter(1, pages: 5), shift: false)
        #expect(SpreadLayout.target(from: "1-0", step: 1, in: spreads) == "1-3")
        #expect(SpreadLayout.target(from: "1-1", step: 1, in: spreads) == "1-3")
        // Back from either page of a spread goes to the spread before, not its other page.
        #expect(SpreadLayout.target(from: "1-3", step: -1, in: spreads) == "1-1")
        #expect(SpreadLayout.target(from: "1-2", step: -1, in: spreads) == "1-1")
        #expect(SpreadLayout.target(from: "1-0", step: -1, in: spreads) == nil)
        #expect(SpreadLayout.target(from: "transition-1", step: 1, in: spreads) == nil)
        #expect(SpreadLayout.target(from: "missing", step: 1, in: spreads) == nil)
    }

    @Test func singleLayoutKeepsEveryItemAlone() {
        let units = chapter(1, pages: 3)
        #expect(ids(SpreadLayout.single(units)) == [["1-0"], ["1-1"], ["1-2"], ["transition-1"]])
        #expect(SpreadLayout.target(from: "1-1", step: -1, in: SpreadLayout.single(units)) == "1-0")
    }

    @Test func automaticLayoutDoublesOnlyInWideWindows() {
        #expect(PageLayout.automatic.showsSpreads(in: CGSize(width: 1376, height: 1032)))
        #expect(!PageLayout.automatic.showsSpreads(in: CGSize(width: 1032, height: 1376)))
        // A narrow Slide Over window, even if wider than tall, keeps one page.
        #expect(!PageLayout.automatic.showsSpreads(in: CGSize(width: 420, height: 400)))
        #expect(PageLayout.double.showsSpreads(in: CGSize(width: 400, height: 800)))
        #expect(!PageLayout.single.showsSpreads(in: CGSize(width: 1376, height: 1032)))
        #expect(PageLayout.allCases.map(\.rawValue) == [0, 1, 2])
    }

    @Test func spreadSizeScalesPagesToTheTallest() {
        let size = ZoomMath.spreadSize([CGSize(width: 1000, height: 1500), CGSize(width: 500, height: 750)])
        #expect(size == CGSize(width: 2000, height: 1500))
        #expect(ZoomMath.spreadSize([]) == .zero)
        #expect(ZoomMath.spreadSize([CGSize(width: 800, height: 1200)]) == CGSize(width: 800, height: 1200))
    }

    @MainActor @Test func pageLayoutSettingPersists() throws {
        let suite = "tests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let settings = ReaderSettings(defaults: defaults)
        #expect(!settings.invertDoublePages)
        #expect(!settings.shiftDoublePages)
        settings.pageLayout = .double
        settings.invertDoublePages = true
        settings.shiftDoublePages = true
        let reloaded = ReaderSettings(defaults: defaults)
        #expect(reloaded.pageLayout == .double)
        #expect(reloaded.invertDoublePages)
        #expect(reloaded.shiftDoublePages)
        #expect(defaults.integer(forKey: "page_layout") == 1)
    }
}
