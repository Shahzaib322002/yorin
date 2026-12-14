import Testing
@testable import NovelRuntime

struct NovelSearchOrderTests {
    @Test func resultsFirstInArrivalOrderThenChecksThenEmptyLast() {
        let rows: [(id: Int64, standing: NovelSearchStanding)] = [
            (1, .empty), (2, .needsCheck), (3, .results), (4, .failed), (5, .results), (6, .loading),
        ]
        #expect(NovelSearchOrder.order(rows, arrival: [5, 1, 3]) == [5, 3, 6, 2, 4, 1])
    }

    @Test func tiesKeepTheInstalledOrder() {
        let rows: [(id: Int64, standing: NovelSearchStanding)] = [(1, .empty), (2, .empty), (3, .needsCheck)]
        #expect(NovelSearchOrder.order(rows, arrival: []) == [3, 1, 2])
    }
}
