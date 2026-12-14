import Foundation
import SwiftUI

/// The kinds of title page with a layout of their own.
enum TitlePageKind: String, CaseIterable, Identifiable, Codable {
    case manga, anime, movies, books

    var id: String {
        rawValue
    }

    var title: String {
        switch self {
        case .manga: "Manga"
        case .anime: "Anime"
        case .movies: "Movies"
        case .books: "Books"
        }
    }
}

/// How the button bar under the title looks.
enum TitleBarStyle: String, CaseIterable, Identifiable, Codable {
    /// One glass capsule, the buttons side by side with hairline dividers.
    case connected
    /// A card per button, the label under the icon (the look before this setting existed).
    case tiles
    /// Round buttons with the label under.
    case compact

    var id: String {
        rawValue
    }

    var title: String {
        switch self {
        case .connected: "Connected"
        case .tiles: "Tiles"
        case .compact: "Compact"
        }
    }

    /// How many buttons fit: the bar shows the first ones and leaves the rest out.
    var maxButtons: Int {
        switch self {
        case .connected: 5
        case .tiles: 4
        case .compact: 5
        }
    }
}

/// The colour of the bar's icons and labels.
enum TitleIconColor: String, CaseIterable, Identifiable, Codable {
    /// The theme's accent.
    case theme
    /// The text colour, for every glyph; a button that is on shows it with its filled symbol.
    case white

    var id: String {
        rawValue
    }

    var title: String {
        self == .theme ? "Theme colour" : "White"
    }
}

/// The actions a button in the bar can run. Each page offers the ones that apply to it.
enum TitleAction: String, CaseIterable, Identifiable, Codable {
    case library, tracking, webView, share, trailer, download, selectChapters, edit

    var id: String {
        rawValue
    }

    var title: String {
        switch self {
        case .library: "Library"
        case .tracking: "Tracking"
        case .webView: "WebView"
        case .share: "Share"
        case .trailer: "Trailer"
        case .download: "Download"
        case .selectChapters: "Select"
        case .edit: "Edit"
        }
    }

    var systemImage: String {
        switch self {
        case .library: "heart"
        case .tracking: "arrow.triangle.2.circlepath"
        case .webView: "globe"
        case .share: "square.and.arrow.up"
        case .trailer: "play.rectangle"
        case .download: "arrow.down.circle"
        case .selectChapters: "checkmark.circle"
        case .edit: "pencil"
        }
    }

    /// The actions a kind of page can show, in the order the Add menu lists them.
    static func available(for kind: TitlePageKind) -> [TitleAction] {
        switch kind {
        case .manga: [.library, .tracking, .webView, .share, .download, .selectChapters, .edit]
        case .anime: [.library, .tracking, .webView, .share, .download, .selectChapters]
        case .movies: [.library, .tracking, .trailer, .webView, .share, .download, .selectChapters]
        case .books: [.library, .tracking, .webView, .share, .download]
        }
    }
}

/// One entry of a page's ⋯ menu that can be hidden or moved. `id` also names it in the saved layout.
struct TitleMenuItem: Identifiable, Hashable {
    let id: String
    let title: String
    let systemImage: String

    /// The entries each kind of page has, in their default order. A page leaves out the ones that don't apply
    /// to the title in front of it. An id that is also a bar action (`download`, `edit`…) moves out of the menu
    /// while that action is in the bar.
    static func items(for kind: TitlePageKind) -> [TitleMenuItem] {
        func item(_ id: String, _ title: String, _ icon: String) -> TitleMenuItem {
            TitleMenuItem(id: id, title: title, systemImage: icon)
        }
        switch kind {
        case .manga:
            let manga = [
                item("selectChapters", "Select chapters", "checkmark.circle"),
                item("editCategories", "Edit categories", "folder"),
                item("edit", "Edit", "pencil"),
                item("sourceSettings", "Source settings", "gearshape"),
                item("migrate", "Migrate", "arrow.left.arrow.right"),
                item("social", "Suggest to a friend", "person.2"),
                item("recommend", "Recommend to a friend", "paperplane"),
                item("markAllRead", "Mark all as read", "eye"),
                item("download", "Download", "arrow.down.circle"),
            ]
            // The plain build has no social features, so its menu has no friend entry.
            return Social.features == nil ? manga.filter { $0.id != "social" } : manga
        case .anime, .movies:
            return [
                item("refresh", "Refresh", "arrow.clockwise"),
                item("markWatched", "Mark as watched", "checkmark.circle"),
                item("download", "Download", "arrow.down.circle"),
                item("editCategories", "Edit categories", "folder"),
                item("tracking", "Tracking", "arrow.triangle.2.circlepath"),
                item("matchAniList", "Match with AniList", "link"),
                item("recommend", "Recommend to a friend", "paperplane"),
                item("share", "Share", "square.and.arrow.up"),
                item("openBrowser", "Open in browser", "safari"),
            ]
        case .books:
            return [
                item("webView", "Open in WebView", "globe"),
                item("searchElsewhere", "Search elsewhere", "magnifyingglass"),
                item("details", "Find details", "link"),
                item("editCategories", "Edit categories", "folder"),
                item("download", "Download", "arrow.down.circle"),
                item("sourceTools", "Refresh and kind", "arrow.clockwise"),
                item("markRead", "Mark all as read", "checkmark.circle"),
            ]
        }
    }
}

/// How one kind of title page is laid out: the button bar, the top right, the ⋯ menu and the title.
struct TitlePageLayout: Codable, Equatable {
    var barStyle: TitleBarStyle = .connected
    var iconColor: TitleIconColor = .theme
    /// The bar's buttons in order; the bar shows those that apply to the title, up to the style's maximum.
    var barButtons: [TitleAction]
    /// Share sits next to ⋯ at the top right (and leaves the bar).
    var topShare = true
    /// ⋯ menu entries the reader hid, and the order they chose; entries not listed keep their default place after.
    var menuHidden: [String] = []
    var menuOrder: [String] = []
    /// A second title under the name, when the title has another one.
    var showOtherTitle = true

    /// Library · Tracking · WebView everywhere, with the Trailer for movies and TV; books as they were, Share moved
    /// to the top right.
    static func defaults(for kind: TitlePageKind) -> TitlePageLayout {
        switch kind {
        case .manga, .anime: TitlePageLayout(barButtons: [.library, .tracking, .webView])
        case .movies: TitlePageLayout(barButtons: [.library, .tracking, .trailer, .webView])
        case .books: TitlePageLayout(barButtons: [.library, .tracking, .webView])
        }
    }

    /// Connected puts the label beside the icon up to three buttons, and under it for four or five.
    static func labelsBeside(count: Int) -> Bool {
        count <= 3
    }

    /// The bar's buttons for a page that offers `available` for this title (a title without a trailer leaves
    /// Trailer out), in the chosen order, cut to what the style fits.
    func shownButtons(available: Set<TitleAction>) -> [TitleAction] {
        let wanted = barButtons.filter { available.contains($0) && !(topShare && $0 == .share) }
        return Array(wanted.prefix(barStyle.maxButtons))
    }

    /// The ⋯ menu entries to show, in order: `defaults` (what the page has, in its own order) arranged by
    /// `menuOrder`, without the hidden ones and the action entries, which `pinned` lists.
    func menuItems(defaults: [String], inBar: [TitleAction]) -> [String] {
        arranged(defaults.filter { !Self.isAction($0) }).filter { !menuHidden.contains($0) }
    }

    /// Whether a menu entry id names a bar action.
    static func isAction(_ id: String) -> Bool {
        TitleAction(rawValue: id) != nil
    }

    /// The actions the ⋯ menu carries at its top: every action not in the bar (removed, cut by the style's maximum)
    /// and, with Share at the top right, not Share. A page gives each one it offers a menu entry; they can't be hidden.
    static func pinned(inBar: [TitleAction], topShare: Bool) -> [TitleAction] {
        let taken = taken(inBar: inBar, topShare: topShare)
        return TitleAction.allCases.filter { !taken.contains($0.rawValue) }
    }

    /// `defaults` in the chosen order, hidden ones included: the saved order first, entries it doesn't know after.
    /// Dropping `taken` from a list shown to the reader leaves the rest in this order.
    func arranged(_ defaults: [String]) -> [String] {
        menuOrder.filter(defaults.contains) + defaults.filter { !menuOrder.contains($0) }
    }

    /// `full` with the elements of `shown` replaced, in their places, by `reordered` (the same elements moved), so
    /// the ones that weren't shown keep their position.
    static func merged<T: Hashable>(_ full: [T], shown: [T], reordered: [T]) -> [T] {
        let shownSet = Set(shown)
        var next = reordered.makeIterator()
        return full.map { shownSet.contains($0) ? (next.next() ?? $0) : $0 }
    }

    /// Menu entries that live elsewhere on the page: the bar's actions, and Share at the top right.
    static func taken(inBar: [TitleAction], topShare: Bool) -> Set<String> {
        Set(inBar.map(\.rawValue)).union(topShare ? ["share"] : [])
    }

    /// The second title to show under `shown`: `other` when it is switched on and really differs.
    static func otherTitle(shown: String, other: String?, enabled: Bool) -> String? {
        guard enabled, let other else { return nil }
        let clean = other.trimmingCharacters(in: .whitespacesAndNewlines)
        let same = clean.compare(
            shown.trimmingCharacters(in: .whitespacesAndNewlines),
            options: [.caseInsensitive, .diacriticInsensitive]
        ) == .orderedSame
        return clean.isEmpty || same ? nil : clean
    }
}

/// Reads leniently so settings from a newer version (an action this one doesn't know, a field it lacks) keep
/// what is understood instead of resetting the layout.
extension TitlePageLayout {
    private enum CodingKeys: String, CodingKey {
        case barStyle, iconColor, barButtons, topShare, menuHidden, menuOrder, showOtherTitle
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        func value<T: Decodable>(_ key: CodingKeys) -> T? {
            (try? c.decodeIfPresent(T.self, forKey: key)) ?? nil
        }
        barStyle = value(.barStyle) ?? .connected
        iconColor = value(.iconColor) ?? .theme
        let buttons: [String]? = value(.barButtons)
        barButtons = buttons.map { $0.compactMap(TitleAction.init(rawValue:)) }
            ?? Self.defaults(for: .manga).barButtons
        topShare = value(.topShare) ?? true
        menuHidden = value(.menuHidden) ?? []
        menuOrder = value(.menuOrder) ?? []
        showOtherTitle = value(.showOtherTitle) ?? true
    }
}

/// Where the layouts are stored, in UserDefaults as JSON (one value per kind, and one shared by all kinds), so
/// settings sync carries them.
enum TitlePageSettings {
    static let sameKey = "title_page_same"
    static let sharedKey = "title_page_all"

    static func key(_ kind: TitlePageKind) -> String {
        "title_page_\(kind.rawValue)"
    }

    /// Every key that holds a layout, for the synced settings.
    static var layoutKeys: [String] {
        TitlePageKind.allCases.map(key) + [sharedKey]
    }

    static func decode(_ json: String, kind: TitlePageKind) -> TitlePageLayout {
        guard let data = json.data(using: .utf8),
              let layout = try? JSONDecoder().decode(TitlePageLayout.self, from: data) else {
            return .defaults(for: kind)
        }
        return layout
    }

    static func encode(_ layout: TitlePageLayout) -> String {
        let data = (try? JSONEncoder().encode(layout)) ?? Data()
        return String(data: data, encoding: .utf8) ?? ""
    }
}

/// A page's (or the editor's) layout, read from and written to the defaults; views using it update when it changes,
/// also when settings sync writes it.
struct TitleLayout: DynamicProperty {
    let kind: TitlePageKind
    @AppStorage(TitlePageSettings.sameKey) private var same = false
    @AppStorage(TitlePageSettings.sharedKey) private var shared = ""
    @AppStorage private var own: String

    init(_ kind: TitlePageKind) {
        self.kind = kind
        _own = AppStorage(wrappedValue: "", TitlePageSettings.key(kind))
    }

    /// Whether every kind uses one layout.
    var sameForEveryType: Bool {
        get { same }
        nonmutating set {
            // Switching on makes this kind's layout the shared one.
            if newValue, !same {
                shared = own.isEmpty ? TitlePageSettings.encode(.defaults(for: kind)) : own
            } else if !newValue, same, !shared.isEmpty {
                // Switching off keeps the edits made while it was on in this kind.
                own = shared
            }
            same = newValue
        }
    }

    var value: TitlePageLayout {
        get { TitlePageSettings.decode(same ? shared : own, kind: kind) }
        nonmutating set {
            let json = TitlePageSettings.encode(newValue)
            if same {
                shared = json
            } else {
                own = json
            }
        }
    }

    func reset() {
        let json = TitlePageSettings.encode(.defaults(for: kind))
        if same {
            shared = json
        } else {
            own = json
        }
    }
}
