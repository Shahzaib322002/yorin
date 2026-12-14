import Foundation
import Testing
@testable import Tachiyomi

struct TitlePageSettingsTests {
    @Test func `defaults per type`() {
        #expect(TitlePageLayout.defaults(for: .manga).barButtons == [.library, .tracking, .webView])
        #expect(TitlePageLayout.defaults(for: .anime).barButtons == [.library, .tracking, .webView])
        #expect(TitlePageLayout.defaults(for: .movies).barButtons == [.library, .tracking, .trailer, .webView])
        let manga = TitlePageLayout.defaults(for: .manga)
        #expect(manga.barStyle == .connected && manga.iconColor == .theme)
        #expect(manga.topShare && manga.showOtherTitle)
    }

    @Test func `style limits and label placement`() {
        #expect(TitleBarStyle.tiles.maxButtons == 4)
        #expect(TitleBarStyle.compact.maxButtons == 5)
        #expect(TitlePageLayout.labelsBeside(count: 3))
        #expect(!TitlePageLayout.labelsBeside(count: 4))
        var layout = TitlePageLayout(barButtons: [.library, .tracking, .webView, .download, .edit, .selectChapters])
        layout.topShare = false
        let all = Set(TitleAction.allCases)
        #expect(layout.shownButtons(available: all).count == 5)
        layout.barStyle = .tiles
        #expect(layout.shownButtons(available: all) == [.library, .tracking, .webView, .download])
        // What the page doesn't offer is skipped before cutting.
        #expect(layout.shownButtons(available: [.library, .edit]) == [.library, .edit])
    }

    @Test func `share leaves the bar while it is at the top right`() {
        var layout = TitlePageLayout(barButtons: [.library, .share])
        #expect(layout.shownButtons(available: [.library, .share]) == [.library])
        layout.topShare = false
        #expect(layout.shownButtons(available: [.library, .share]) == [.library, .share])
    }

    @Test func `menu order hidden and moved entries`() {
        var layout = TitlePageLayout.defaults(for: .manga)
        let defaults = ["a", "b", "c", "download"]
        // Action entries are pinned at the top, not part of the hide and reorder list.
        #expect(layout.menuItems(defaults: defaults, inBar: []) == ["a", "b", "c"])
        layout.menuOrder = ["c", "zzz", "a"]
        layout.menuHidden = ["b", "download"]
        #expect(layout.menuItems(defaults: defaults, inBar: []) == ["c", "a"])
        #expect(layout.arranged(defaults) == ["c", "a", "b", "download"])
        #expect(layout.menuItems(defaults: ["share", "a"], inBar: []) == ["a"])
    }

    @Test func `actions not in the bar are pinned to the menu`() {
        var layout = TitlePageLayout(barButtons: [.library, .tracking, .webView, .download, .edit, .selectChapters])
        let inBar = layout.shownButtons(available: Set(TitleAction.allCases))
        let pinned = TitlePageLayout.pinned(inBar: inBar, topShare: layout.topShare)
        // Cut by the maximum (Select), never added (Trailer), and not Share while it is at the top right.
        #expect(pinned == [.trailer, .selectChapters])
        layout.topShare = false
        #expect(TitlePageLayout.pinned(inBar: inBar, topShare: false) == [.share, .trailer, .selectChapters])
    }

    @Test func `moving shown entries keeps the others in place`() {
        #expect(TitlePageLayout.merged(["a", "x", "b", "c"], shown: ["a", "b", "c"], reordered: ["c", "a", "b"])
            == ["c", "x", "a", "b"])
    }

    @Test func `layouts decode what they know and keep it`() {
        let json = """
        {"barStyle":"tiles","barButtons":["download","hologram","library"],"menuHidden":["x"],"futureField":1}
        """
        let layout = TitlePageSettings.decode(json, kind: .manga)
        #expect(layout.barStyle == .tiles)
        #expect(layout.barButtons == [.download, .library])
        #expect(layout.menuHidden == ["x"])
        // Missing fields take their defaults.
        #expect(layout.topShare && layout.showOtherTitle && layout.iconColor == .theme && layout.menuOrder.isEmpty)
        let odd = TitlePageSettings.decode(#"{"barStyle":"future","topShare":false}"#, kind: .manga)
        #expect(odd.barStyle == .connected && !odd.topShare)
    }

    @Test func `plain build lists no friend entry`() {
        let ids = TitleMenuItem.items(for: .manga).map(\.id)
        #expect(ids.contains("social") == (Social.features != nil))
    }

    @Test func `other title only when it differs`() {
        #expect(TitlePageLayout.otherTitle(shown: "Moonlit Archive", other: "月光のアーカイブ", enabled: true) == "月光のアーカイブ")
        #expect(TitlePageLayout.otherTitle(shown: "Moonlit Archive", other: "月光のアーカイブ", enabled: false) == nil)
        #expect(TitlePageLayout.otherTitle(shown: "Moonlit Archive", other: " moonlit archive ", enabled: true) == nil)
        #expect(TitlePageLayout.otherTitle(shown: "A", other: nil, enabled: true) == nil)
        #expect(TitlePageLayout.otherTitle(shown: "A", other: "  ", enabled: true) == nil)
    }

    @Test func `layouts round trip and sync`() {
        var layout = TitlePageLayout.defaults(for: .books)
        layout.barStyle = .compact
        layout.menuHidden = ["details"]
        let json = TitlePageSettings.encode(layout)
        #expect(TitlePageSettings.decode(json, kind: .books) == layout)
        #expect(TitlePageSettings.decode("junk", kind: .movies) == .defaults(for: .movies))
        for key in TitlePageSettings.layoutKeys {
            #expect(SyncedSettings.kinds[key] == .string)
        }
        #expect(SyncedSettings.kinds[TitlePageSettings.sameKey] == .bool)
    }
}
