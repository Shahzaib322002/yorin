import MangaData
import SwiftUI

/// The Friends builds' social features behind the `SocialFeatures` seam: the Friends League,
/// the Reading Arena, Cards and suggestions. `Social.make()` returns it when `SHIORI_SOCIAL`
/// is set.
struct FriendsSocialFeatures: SocialFeatures {
    @MainActor var isConfigured: Bool {
        FriendsStore.shared.isConfigured
    }

    // MARK: Lifecycle

    @MainActor func appBecameActive(app: AppModel) async {
        await FriendsStore.shared.appBecameActive(app: app)
    }

    @MainActor func backgroundRefresh(app: AppModel) async {
        await FriendsStore.shared.backgroundRefresh(app: app)
    }

    @MainActor func backgroundRefreshHours() -> Int? {
        ArenaAlertSettings.backgroundHours()
    }

    @MainActor func registerQuickActions() {
        QuickActions.registerFriendsActions()
    }

    func silencesNotification(identifier: String, userInfo: [AnyHashable: Any]) -> Bool {
        // Arena alerts (overtake, social) only matter when the app is closed; the Arena shows the
        // same news on screen.
        ArenaNotifier.isArenaAlert(identifier: identifier, userInfo: userInfo)
    }

    func linkDestination(_ name: String) -> (tab: RootView.Tab, path: [Route])? {
        switch name {
        case Self.cardsHubLink: (.library, [.cardsHub])
        default: nil
        }
    }

    /// The `AppLink` name of the Cards hub (quick action, notifications).
    static let cardsHubLink = "cards"

    // MARK: Library and settings

    var leagueSection: SocialSectionInfo {
        SocialSectionInfo(
            title: "Reading Arena",
            explanation: "Today's duel with your rival, the running challenge and your daily quests.",
            systemImage: "trophy.fill"
        )
    }

    @MainActor func leagueSectionIllustration(large: Bool) -> AnyView {
        AnyView(ArenaSectionIllustration(large: large))
    }

    @MainActor func libraryLeagueCard() -> AnyView {
        AnyView(ArenaLibraryCard())
    }

    @MainActor func libraryCardsRow(enabled: Bool, narrowed: Bool) -> AnyView? {
        guard CardsLibraryStrip.shows(enabled: enabled, configured: isConfigured, narrowed: narrowed) else {
            return nil
        }
        return AnyView(CardsLibraryStrip())
    }

    @MainActor func libraryArenaButton() -> AnyView {
        AnyView(ArenaToolbarButton())
    }

    @MainActor func libraryCardsButton() -> AnyView {
        AnyView(CardsToolbarButton())
    }

    @MainActor func librarySettingsSection() -> AnyView {
        AnyView(LibraryHomeSettingsSection())
    }

    @MainActor func settingsRows() -> AnyView {
        AnyView(NavigationLink(value: Route.arena) {
            SettingsLabel(
                "Reading Arena",
                subtitle: "Duel, quests and challenges",
                systemImage: "trophy.fill",
                color: .orange
            )
        })
    }

    @MainActor func libraryDidAppear(navigate: NavigateAction) {
        #if DEBUG
            if ProcessInfo.processInfo.arguments.contains("-friends-open") {
                navigate(.arena)
            }
        #endif
    }

    // MARK: Manga and captures

    @MainActor func mangaMenu(
        manga: MangaRecord?,
        sourceName: String,
        present: @escaping @MainActor (SocialSheet) -> Void
    ) -> AnyView {
        AnyView(SuggestMenuButton(manga: manga, sourceName: sourceName) { draft in
            present(SocialSheet(view: AnyView(
                NavigationStack { SuggestSheet(draft: draft) }
                    .presentationDetents([.medium, .large])
                    .formSheetSizing()
            )))
        })
    }

    @MainActor func decorateMangaDetails(_ content: AnyView) -> AnyView {
        AnyView(content.suggestionToast())
    }

    @MainActor var captureAction: SocialAction? {
        guard isConfigured else { return nil }
        return SocialAction(
            title: "Make a card",
            shortTitle: "Card",
            systemImage: "rectangle.portrait.on.rectangle.portrait.angled"
        )
    }

    @MainActor func captureSheet(image: UIImage, series: ShotSeries) -> SocialSheet {
        SocialSheet(view: AnyView(
            CardMakerSheet(request: CardMakeRequest(image: image, context: CardSeriesContext(series)))
                .presentationDetents([.large])
        ))
    }
}

extension CardSeriesContext {
    /// The card context for the series a capture came from.
    init(_ series: ShotSeries) {
        self.init(
            seriesTitle: series.title,
            sourceName: series.sourceName,
            chapterName: series.chapterName,
            chapterNumber: series.chapterNumber,
            genres: ReadUploadBuilder.genres(series.genre),
            seriesKey: FriendsHash.seriesKey(sourceID: series.sourceID, mangaURL: series.mangaURL)
        )
    }
}

/// Settings → Library: what the Library home shows from the Arena and Cards.
private struct LibraryHomeSettingsSection: View {
    @AppStorage(LibraryHomeSettings.arenaKey) private var showsArena = true
    @AppStorage(LibraryHomeSettings.cardsKey) private var showsCardsButton = true
    @AppStorage(LibraryHomeSettings.cardsSectionKey) private var showsCardsSection = true

    var body: some View {
        Section {
            Toggle("Show Arena on Library", isOn: $showsArena)
            Toggle("Show Cards on Library", isOn: $showsCardsSection)
            Toggle("Show Cards button on Library", isOn: $showsCardsButton)
        } header: {
            Text("Arena & Cards")
        } footer: {
            Text("Only on this device. \"Show Cards on Library\" adds a row of your latest cards to the "
                + "top of the library. The Arena stays one tap away from the trophy button and from Settings.")
        }
        .themedRows()
    }
}

/// The Arena card in the sections editor: two faces across a "VS" over a tug-of-war bar, on the
/// dark panel.
private struct ArenaSectionIllustration: View {
    let large: Bool
    @Environment(\.palette) private var palette

    var body: some View {
        VStack(spacing: large ? 4 : 2) {
            HStack(spacing: large ? 6 : 3) {
                Circle().fill(palette.primary.arenaVivid).frame(width: large ? 12 : 7)
                Spacer(minLength: 0)
                Text("VS").font(.system(size: large ? 7 : 4, weight: .black)).foregroundStyle(Color.orange)
                Spacer(minLength: 0)
                Circle().fill(Color.orange).frame(width: large ? 12 : 7)
            }
            HStack(spacing: 0) {
                Capsule().fill(palette.primary.arenaVivid)
                Capsule().fill(Color.orange).frame(width: large ? 30 : 12)
            }
            .frame(height: large ? 3 : 2)
        }
        .padding(.horizontal, large ? 10 : 5)
        .padding(.vertical, large ? 4 : 3)
        .background(Color(hex: 0x14112A), in: RoundedRectangle(cornerRadius: large ? 8 : 5, style: .continuous))
        .frame(maxHeight: .infinity)
    }
}
