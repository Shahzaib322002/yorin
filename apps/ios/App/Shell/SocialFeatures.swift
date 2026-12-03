import MangaData
import SwiftUI

/// The seam between the app and its social features (the Friends League, the Reading Arena,
/// Cards and suggestions), which only the Friends builds compile (`SHIORI_SOCIAL`, the
/// `App/Friends` folder).
///
/// Shared screens never name a social type: they ask `Social.features`, which is nil in the
/// plain build, so its screens, menus and lifecycle look exactly as if social never existed.
/// The one place that picks the implementation is `Social.make()` in `TachiyomiApp.swift`.
protocol SocialFeatures: Sendable {
    /// Signed in and set up (a backend is configured), so actions like "Make a card" show.
    @MainActor var isConfigured: Bool { get }

    // MARK: Lifecycle

    /// The app came to the foreground, or the reader closed a chapter: upload reads, refresh.
    @MainActor func appBecameActive(app: AppModel) async
    /// A background refresh: alerts for friends passing you, reactions and comments.
    @MainActor func backgroundRefresh(app: AppModel) async
    /// Hours between background refreshes social wants, or nil for none.
    @MainActor func backgroundRefreshHours() -> Int?
    /// Adds social's home screen quick actions (`QuickActions.register(_:)`).
    @MainActor func registerQuickActions()
    /// A delivered notification that stays silent while the app is open.
    func silencesNotification(identifier: String, userInfo: [AnyHashable: Any]) -> Bool
    /// Where a social `AppLink` (`.social(name)`) opens, or nil for a name it doesn't know.
    func linkDestination(_ name: String) -> (tab: RootView.Tab, path: [Route])?

    // MARK: Library and settings

    /// How the `.league` library section describes itself in Settings → Library.
    var leagueSection: SocialSectionInfo { get }
    /// The `.league` section's small drawing in the sections editor.
    @MainActor func leagueSectionIllustration(large: Bool) -> AnyView
    /// The `.league` section on the library's overview.
    @MainActor func libraryLeagueCard() -> AnyView
    /// The row of cards under the library's overview, when it shows.
    @MainActor func libraryCardsRow(enabled: Bool, narrowed: Bool) -> AnyView?
    /// The library toolbar's first social button (the Arena's trophy).
    @MainActor func libraryArenaButton() -> AnyView
    /// The library toolbar's cards button, shown while `isConfigured` and switched on.
    @MainActor func libraryCardsButton() -> AnyView
    /// Settings → Library: social's switches.
    @MainActor func librarySettingsSection() -> AnyView
    /// The main settings list: rows that open social pages.
    @MainActor func settingsRows() -> AnyView
    /// Debug launch arguments that open a social page from the library.
    @MainActor func libraryDidAppear(navigate: NavigateAction)

    // MARK: Manga and captures

    /// Items for the manga details "⋯" menu; `present` shows a sheet.
    @MainActor func mangaMenu(
        manga: MangaRecord?,
        sourceName: String,
        present: @escaping @MainActor (SocialSheet) -> Void
    ) -> AnyView
    /// Wraps the manga details page (toasts social actions leave).
    @MainActor func decorateMangaDetails(_ content: AnyView) -> AnyView
    /// The action that turns a capture into something social ("Make a card"), while available.
    @MainActor var captureAction: SocialAction? { get }
    /// The sheet `captureAction` opens for `image` of `series`.
    @MainActor func captureSheet(image: UIImage, series: ShotSeries) -> SocialSheet
}

/// Picks this build's social features once.
enum Social {
    /// This build's social features; nil in the plain build.
    static let features: (any SocialFeatures)? = make()

    /// Whether this build has social features at all.
    static var isEnabled: Bool {
        features != nil
    }
}

/// A sheet a social feature shows over a shared screen.
struct SocialSheet: Identifiable {
    let id = UUID()
    let view: AnyView
}

/// A button a social feature adds to a shared screen.
struct SocialAction {
    var title: String
    /// For tight rows, such as the long capture's buttons.
    var shortTitle: String
    var systemImage: String
}

/// A library section's title, explanation and icon for the sections editor.
struct SocialSectionInfo {
    var title: String
    var explanation: String
    var systemImage: String
}

/// The series a screenshot came from, for social actions on captures.
struct ShotSeries: Equatable, Sendable {
    var sourceID: Int64
    var mangaURL: String
    var title: String
    var sourceName: String
    var chapterName: String
    /// Nil when the chapter has no number.
    var chapterNumber: Double?
    /// The manga's raw genre string.
    var genre: String?
}

/// What the Library home shows from social features (Settings → Library), per device, all on
/// by default. Shared so the library can observe the switches; only social builds show them.
enum LibraryHomeSettings {
    static let arenaKey = "library_show_arena"
    static let cardsKey = "library_show_cards_button"
    /// The Library's cards row.
    static let cardsSectionKey = "library_show_cards_section"

    static func showsArena(_ defaults: UserDefaults = .standard) -> Bool {
        defaults.object(forKey: arenaKey) as? Bool ?? true
    }

    static func showsCardsButton(_ defaults: UserDefaults = .standard) -> Bool {
        defaults.object(forKey: cardsKey) as? Bool ?? true
    }

    static func showsCardsSection(_ defaults: UserDefaults = .standard) -> Bool {
        defaults.object(forKey: cardsSectionKey) as? Bool ?? true
    }
}

extension View {
    /// Shows a social feature's sheet.
    func socialSheet(_ sheet: Binding<SocialSheet?>) -> some View {
        self.sheet(item: sheet) { $0.view }
    }

    /// The manga details page as social features decorate it (`decorateMangaDetails`).
    @MainActor @ViewBuilder
    func socialMangaDetails() -> some View {
        if let social = Social.features {
            social.decorateMangaDetails(AnyView(self))
        } else {
            self
        }
    }
}
