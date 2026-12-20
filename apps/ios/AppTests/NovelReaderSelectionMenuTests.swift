import Testing
import UIKit
@testable import Tachiyomi

@MainActor
struct NovelReaderSelectionMenuTests {
    @Test func theReaderAddsHighlightAndReadAloudToTheSystemMenu() {
        var highlighted = 0
        var read = 0
        let menu = NovelReaderWKWebView.selectionMenu(highlight: { highlighted += 1 }, readAloud: { read += 1 })
        let actions = menu.children.compactMap { $0 as? UIAction }
        #expect(actions.map(\.title) == ["Highlight", "Read aloud from here"])
        #expect(menu.options.contains(.displayInline))
    }
}
