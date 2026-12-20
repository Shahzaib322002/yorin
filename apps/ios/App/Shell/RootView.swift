import MangaCore
import SwiftUI

/// The main screen: a bottom tab bar in the style of Aidoku, with J2K's Library, Recents and
/// Browse, a global Search tab (can be turned off in Settings) and Settings, which also holds
/// what J2K keeps behind its overflow menu (stats, downloads, help, about).
struct RootView: View {
    /// Raw values are the `startingTab` preference's indices; Library, Recents and Browse keep
    /// J2K's.
    enum Tab: Int, CaseIterable, Identifiable {
        case library, recents, browse, search, settings

        var id: Self {
            self
        }

        var title: String {
            switch self {
            case .library: "Library"
            case .recents: "Recents"
            case .browse: "Browse"
            case .search: "Search"
            case .settings: "Settings"
            }
        }

        var systemImage: String {
            switch self {
            case .library: "books.vertical.fill"
            case .recents: "clock.fill"
            case .browse: "safari.fill"
            case .search: "magnifyingglass"
            case .settings: "gearshape.fill"
            }
        }

        /// The Library tab's icon follows the mode.
        func systemImage(mode: MediaMode) -> String {
            self == .library ? mode.libraryTabImage : systemImage
        }

        /// Tabs that can be the starting screen.
        static let startable: [Tab] = [.library, .recents, .browse, .search]
    }

    @Environment(AppModel.self) private var model
    @Environment(AppPreferences.self) private var preferences
    @Environment(\.horizontalSizeClass) private var sizeClass
    @State private var selection: Tab = .library
    @State private var appliedStartingTab = false
    /// Each tab's navigation stack, kept here so the tab bar and the iPad sidebar share them.
    @State private var paths: [Tab: NavigationPath] = [:]
    /// Each (tab, mode)'s stack while another mode is showing.
    @State private var modePaths = ModePathStore()
    private var modes = MediaModeStore.shared

    var body: some View {
        shell
            .shellKeyCommands(selection: $selection)
            .continuityNavigation(selection: $selection, paths: $paths)
            .deepLinkNavigation(selection: $selection, paths: $paths)
            .onAppear {
                // J2K's starting screen, applied once per launch.
                guard !appliedStartingTab else { return }
                appliedStartingTab = true
                selection = preferences.startingRootTab
            }
            .onChange(of: selection) { _, tab in
                if tab == .search {
                    SearchOpenSignal.shared.opened()
                }
            }
            .onChange(of: modes.mode) { old, new in
                paths = modePaths.swap(paths, from: old, to: new)
            }
            .onChange(of: MediaTabSwitch.shared.requested) { _, tab in
                if let tab {
                    selection = tab
                    MediaTabSwitch.shared.requested = nil
                }
            }
            .onChange(of: MediaTabSwitch.shared.requestedRoute) { _, route in
                if let route {
                    paths[selection, default: NavigationPath()].append(route)
                    MediaTabSwitch.shared.requestedRoute = nil
                }
            }
        #if DEBUG
            .task { await SourcesDebugSample.openRequested() }
        #endif
            .task(id: modes.featureEnabled) {
                // Media sources load only once the feature is on.
                if modes.featureEnabled {
                    await model.media.start()
                    // Anime tracker changes made offline go out now, then whenever they're due.
                    await model.mediaTracking.processQueue()
                    model.mediaTracking.scheduleRetry()
                }
            }
            .onChange(of: preferences.showSearchTab) { _, shown in
                if !shown, selection == .search {
                    selection = .settings
                }
            }
            .overlay(alignment: .top) {
                if let error = model.startupError {
                    StartupErrorBanner(message: error)
                }
            }
            .overlay(alignment: .top) {
                MediaTrackToastOverlay(center: model.mediaTracking.toasts)
            }
            .alert(
                RuntimeUpdateNotice.title,
                isPresented: Binding(
                    get: { model.localExtensions.download.pendingUpdateNotice != nil },
                    set: {
                        if !$0 {
                            model.localExtensions.download.acknowledgeUpdateNotice()
                        }
                    }
                )
            ) {
                Button("OK") {}
            } message: {
                Text(RuntimeUpdateNotice.message(version: model.localExtensions.download.pendingUpdateNotice ?? 0))
            }
            // First-launch welcome screens, over the tabs so their navigation is kept.
            .onboardingOverlay()
            // Once after an update: the latest release's highlights.
            .whatsNewSheet()
            // The first visit to Anime or Movies & TV (after What's new), and the mode chip's one-time tip.
            .mediaOnboarding()
            // A newer release of this build in the releases repo (AppUpdater), after What's new.
            .appUpdateSheet()
    }

    /// A sidebar on iPad in a regular width window; the tab bar on phones and narrow windows.
    @ViewBuilder
    private var shell: some View {
        if AdaptiveLayout.isPadRegular(sizeClass) {
            SidebarShell(selection: $selection, paths: $paths)
        } else {
            TabView(selection: $selection) {
                ForEach(preferences.visibleTabs) { tab in
                    TabRoot(tab: tab, path: Binding { paths[tab] ?? NavigationPath() } set: { paths[tab] = $0 })
                        .tabItem { Label(tab.title, systemImage: tab.systemImage(mode: modes.mode)) }
                        .tag(tab)
                        .badge(badge(for: tab))
                }
            }
        }
    }

    /// Active downloads, unseen recommendations and friend requests show as a badge on Settings, where the download
    /// manager and Friends live; library sources that are failing on Browse, where Source health is.
    private func badge(for tab: Tab) -> Int {
        switch tab {
        case .settings: model.downloads.queue.count + model.account.badgeCount
        case .browse: model.health.problemCount
        default: 0
        }
    }
}

/// One tab's navigation stack and the pages it can push.
private struct TabRoot: View {
    let tab: RootView.Tab
    @Binding var path: NavigationPath

    var body: some View {
        NavigationStack(path: $path) {
            TabContent(tab: tab)
                .appRoutes()
        }
        .environment(\.navigate, NavigateAction { path.append($0) })
    }
}

/// A tab's first page: the manga screens, or the media ones while Anime or Movies & TV is the mode. Switching modes
/// crossfades.
struct TabContent: View {
    let tab: RootView.Tab

    private var modes = MediaModeStore.shared

    init(tab: RootView.Tab) {
        self.tab = tab
    }

    var body: some View {
        let mode = modes.mode
        Group {
            if mode.isNovels, tab != .settings {
                NovelTabContent(tab: tab)
            } else if mode.isMedia, tab != .settings {
                MediaTabContent(tab: tab, mode: mode)
            } else {
                mangaContent
            }
        }
        .mediaModeToolbar(enabled: tab != .settings)
        .id(tab == .settings ? MediaMode.manga : mode)
        .transition(.opacity)
    }

    @ViewBuilder
    private var mangaContent: some View {
        switch tab {
        case .library:
            // Not collapsing into the bar, where the title ran into the mode chip and the action pills.
            LibraryView().libraryTitleOutOfBar(tab.title)
        case .recents: RecentsView().navigationTitle(tab.title)
        case .browse: BrowseScreen(mode: .manga)
        case .search:
            if modes.chipEnabled {
                // Scope capsules (All · Manga · Anime · Movies & TV) while media is on.
                ScopedSearchView(mode: .manga)
            } else {
                SearchTabView()
            }
        case .settings: SettingsView()
        }
    }
}

/// Shown when the library database could not be opened; the app then runs on an empty
/// in-memory database so nothing is overwritten.
private struct StartupErrorBanner: View {
    let message: String

    var body: some View {
        Text("Your library could not be opened: \(message)")
            .font(.footnote)
            .padding(8)
            .frame(maxWidth: .infinity)
            .background(.red.opacity(0.9))
            .foregroundStyle(.white)
    }
}

#Preview {
    RootView()
        .themedRoot()
        .environment(AppModel.preview())
        .environment(AppPreferences(defaults: UserDefaults(suiteName: "preview")!))
}

private extension View {
    /// The Library's title stays out of the bar: on iOS 18 and later it is inline and removed, so the mode chip's pill
    /// has the same leading edge as on Recents, Browse and Search (the inline-large title made room for itself and
    /// pushed the pill in); before, inline-large keeps it from running into the chip.
    @ViewBuilder
    func libraryTitleOutOfBar(_ title: String) -> some View {
        if #available(iOS 18.0, *) {
            // The title stays for the back button of pushed screens, but never shows in the bar, at any scroll
            // position.
            navigationTitle(title).toolbarTitleDisplayMode(.inline).toolbar(removing: .title)
        } else {
            // Before iOS 18 the bar cannot drop the title: an empty one shows nothing.
            navigationTitle("").toolbarTitleDisplayMode(.inlineLarge)
        }
    }
}
