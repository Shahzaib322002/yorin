import Testing
@testable import MangaCore

struct LibraryCategoryPagingTests {
    @Test func hiddenCategoriesDrop() {
        #expect(LibraryCategoryPaging.visible([0, 1, 2, -1], hidden: [1, -1]) == [0, 2])
    }

    @Test func hidingEverythingShowsEverything() {
        #expect(LibraryCategoryPaging.visible([0, 1], hidden: [0, 1]) == [0, 1])
        #expect(LibraryCategoryPaging.visible([Int](), hidden: [1]) == [])
    }

    @Test func noSelectionIsTheFirst() {
        #expect(LibraryCategoryPaging.selection(nil, current: [3, 4]) == 3)
        #expect(LibraryCategoryPaging.selection(nil as Int?, current: []) == nil)
    }

    @Test func selectionThatStaysIsKept() {
        #expect(LibraryCategoryPaging.selection(4, previous: [3, 4], current: [5, 4]) == 4)
    }

    @Test func vanishedSelectionMovesToTheNextSurvivor() {
        #expect(LibraryCategoryPaging.selection(2, previous: [1, 2, 3, 4], current: [1, 3, 4]) == 3)
        #expect(LibraryCategoryPaging.selection(2, previous: [1, 2, 3, 4], current: [1, 4]) == 4)
    }

    @Test func vanishedLastSelectionMovesBack() {
        #expect(LibraryCategoryPaging.selection(4, previous: [1, 2, 3, 4], current: [1, 2, 3]) == 3)
    }

    @Test func unknownSelectionIsTheFirst() {
        #expect(LibraryCategoryPaging.selection(9, previous: [1, 2], current: [1, 2]) == 1)
        #expect(LibraryCategoryPaging.selection(9, previous: [9], current: [5, 6]) == 5)
    }

    @Test func swipesMoveWithoutWrapping() {
        let ids = [0, 1, -1]
        #expect(LibraryCategoryPaging.neighbor(of: 0, in: ids, step: 1) == 1)
        #expect(LibraryCategoryPaging.neighbor(of: 1, in: ids, step: 1) == -1)
        #expect(LibraryCategoryPaging.neighbor(of: -1, in: ids, step: 1) == nil)
        #expect(LibraryCategoryPaging.neighbor(of: 0, in: ids, step: -1) == nil)
        #expect(LibraryCategoryPaging.neighbor(of: nil, in: ids, step: 1) == 1)
        #expect(LibraryCategoryPaging.neighbor(of: 1, in: [Int](), step: 1) == nil)
    }
}
