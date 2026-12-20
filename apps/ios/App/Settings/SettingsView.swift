import SwiftUI

/// The Settings tab, grouped as Aidoku's settings: incognito mode at the top, the download
/// manager and stats (J2K's overflow menu items), then J2K's settings sections
/// (`SettingsMainController`) in J2K's order, and help and about at the bottom.
struct SettingsView: View {
    enum Section: String, CaseIterable, Identifiable, Hashable {
        case general, appearance, library, reader, habits, downloads, browse, tracking, discord, sync, backup, security,
             advanced,
             about

        var id: Self {
            self
        }

        var title: String {
            switch self {
            case .general: "General"
            case .appearance: "Appearance"
            case .library: "Library"
            case .reader: "Reader"
            case .habits: "Reading habits"
            case .downloads: "Downloads"
            case .browse: "Browse"
            case .tracking: "Tracking"
            case .discord: "Discord"
            case .sync: "Sync"
            case .backup: "Backup and restore"
            case .security: "Security"
            case .advanced: "Advanced"
            case .about: "About"
            }
        }

        var systemImage: String {
            switch self {
            case .general: "gearshape.fill"
            case .appearance: "paintbrush.fill"
            case .library: "books.vertical.fill"
            case .reader: "book.fill"
            case .habits: "flame.fill"
            case .downloads: "arrow.down.circle.fill"
            case .browse: "safari.fill"
            case .tracking: "arrow.triangle.2.circlepath"
            case .discord: SettingsIcon.assetPrefix + "DiscordMark"
            case .sync: "arrow.triangle.2.circlepath.icloud.fill"
            case .backup: "externaldrive.fill"
            case .security: "lock.fill"
            case .advanced: "wrench.and.screwdriver.fill"
            case .about: "info.circle.fill"
            }
        }

        /// iOS Settings-style icon colours.
        var color: Color {
            switch self {
            case .general: .gray
            case .appearance: .blue
            case .library: .red
            case .reader: .green
            case .habits: .orange
            case .downloads: .teal
            case .browse: .cyan
            case .tracking: .orange
            case .discord: Color(red: 0.345, green: 0.396, blue: 0.949)
            case .sync: .blue
            case .backup: .purple
            case .security: .indigo
            case .advanced: Color(white: 0.45)
            case .about: .gray
            }
        }

        /// Sections in groups, as the iOS Settings app splits its list.
        static let groups: [[Section]] = [
            [.general, .appearance],
            [.library, .reader, .habits, .downloads, .browse],
            [.tracking] + shownWhenAvailable(.discord) + [.sync, .backup],
            [.security, .advanced],
        ]

        /// Discord shows only in builds that carry the Discord Social SDK.
        static func shownWhenAvailable(_ section: Section) -> [Section] {
            section != .discord || DiscordPresenceCenter.isAvailable ? [section] : []
        }

        /// Settings inside this section, for J2K's settings search.
        var searchTerms: [String] {
            switch self {
            case .general: [
                    "Starting screen", "Date format", "Incognito mode", "Search tab", "Haptics",
                    "Pick up again", "Anime, Movies & TV", "Modes",
                ]
            case .appearance: [
                    "Theme",
                    "Light theme",
                    "Dark theme",
                    "Pure black dark mode",
                    "Night mode",
                    "App icon",
                    "Title pages",
                    "Button bar",
                    "Share button",
                    "Other title",
                    "Original title",
                    "Customize page",
                ]
            case .library: [
                    "Layout", "Unread badge", "Show all categories", "Number of items", "Automatic updates",
                    "Only on Wi-Fi", "Skip completed series", "Skip series with unread chapters", "Refresh covers",
                    "Categories to update", "Completed or dropped on a tracker", "What gets updated",
                    "Categories", "Smart categories", "Hide Default",
                ]
            case .reader: [
                    "Reading mode", "Background", "Page number", "Keep screen on", "Preload", "Tap zones",
                    "Invert tapping", "Side padding",
                ]
            case .habits: [
                    "Daily goal", "Daily reading goal", "From my queue", "Chapters a day", "Streak", "Reading lock",
                    "PIN", "Forgot PIN", "Stop reading when today's goal is met", "Chapter count in the reader",
                ]
            case .downloads: [
                    "Download new chapters", "Download ahead", "Auto-download categories", "Delete after reading",
                    "Delete when marked as read", "Queue",
                ]
            case .browse: [
                    "Browse style", "Traditional", "Modern", "Customize Browse", "Only search pinned sources",
                    "Hidden sources", "Get more below your sources", "Show every type as tabs", "Manage sources",
                    "Extension repositories", "Languages",
                ]
            case .tracking: TrackerID.mangaTrackers.map(\.name) + ["Movies & TV"] + TrackerID.tvTrackers.map(\.name)
                + ["Books", "Hardcover", "API token", "Novel sites", "Novel Updates", "NovelList"]
            case .discord: [
                    "Discord status", "Show on Discord", "Rich Presence", "Connect Discord", "Show titles",
                    "Show covers", "Hide 18+ titles", "View on AniList button",
                ]
            case .sync: ["Sync folder", "Sync now", "Sync automatically", "Devices", "Spotlight", "Handoff"]
            case .backup: ["Create backup", "Restore backup", "Automatic backups"]
            case .security: ["Require unlock", "Face ID", "Lock when idle", "Hide app contents", "Incognito mode"]
            case .advanced: ["Clear cover cache", "Clear database"]
            case .about: ["Version", "Source code", "Welcome screens"]
            }
        }
    }

    /// Pages that are not J2K settings sections.
    enum Page: Hashable {
        case downloads, stats, watching, videoDownloads, sendToTV, account, friends, torrentStreaming, torbox,
            realdebrid, sources, bookSources, modes
    }

    /// A setting on one of the `Page`s, for the search: what it is called, the words that also find it, and where it
    /// is ("Watching").
    struct PageSearchEntry {
        let title: String
        let location: String
        let keywords: [String]
        let page: Page
        let systemImage: String
        let color: Color

        func matches(_ query: String) -> Bool {
            let query = query.trimmingCharacters(in: .whitespaces)
            guard !query.isEmpty else { return false }
            return ([title] + keywords).contains { $0.localizedCaseInsensitiveContains(query) }
        }
    }

    /// Settings outside the sections that the search finds.
    static let pageSearchEntries: [PageSearchEntry] = {
        let torrent = ["torrent", "torrents", "P2P", "peer-to-peer", "BitTorrent", "magnet", "VPN", "seeding"]
        let location = "Watching › Torrent streaming"
        return [
            PageSearchEntry(
                title: "Modes",
                location: "Settings",
                keywords: ["Manga", "Anime", "Movies & TV", "Books", "Show", "Hide", "Turn off", "mode switch"],
                page: .modes,
                systemImage: "square.grid.2x2.fill",
                color: .pink
            ),
            PageSearchEntry(
                title: "Torrent streaming",
                location: "Watching",
                keywords: torrent + ["Stremio", "infoHash"],
                page: .torrentStreaming,
                systemImage: "point.3.connected.trianglepath.dotted",
                color: .orange
            ),
            PageSearchEntry(
                title: "Only with a VPN",
                location: location,
                keywords: torrent,
                page: .torrentStreaming,
                systemImage: "lock.shield.fill",
                color: .green
            ),
            PageSearchEntry(
                title: "Torrent upload",
                location: location,
                keywords: ["upload", "seeding", "share", "P2P"],
                page: .torrentStreaming,
                systemImage: "arrow.up.circle.fill",
                color: .blue
            ),
            PageSearchEntry(
                title: "Torrent cache",
                location: location,
                keywords: ["cache", "clear", "storage", "magnet", "P2P"],
                page: .torrentStreaming,
                systemImage: "internaldrive.fill",
                color: .purple
            ),
            PageSearchEntry(
                title: "When I press Play",
                location: "Watching",
                keywords: [
                    "Play", "Continue with last source", "Last source", "Always ask", "Ask where to watch",
                    "Where to watch", "Play the best stream", "Best stream", "Best match", "autoplay",
                ],
                page: .watching,
                systemImage: "play.circle.fill",
                color: .pink
            ),
            PageSearchEntry(
                title: "TorBox",
                location: "Watching",
                keywords: ["debrid", "API key", "cached", "torrent", "Stremio"],
                page: .torbox,
                systemImage: "bolt.horizontal.circle.fill",
                color: .teal
            ),
            PageSearchEntry(
                title: "Real-Debrid",
                location: "Watching",
                keywords: ["debrid", "API key", "cached", "torrent", "Stremio"],
                page: .realdebrid,
                systemImage: "bolt.horizontal.circle.fill",
                color: .teal
            ),
        ]
    }()

    /// The page entries `query` finds.
    static func pageMatches(_ query: String) -> [PageSearchEntry] {
        pageSearchEntries.filter { $0.matches(query) }
    }

    @Environment(AppModel.self) private var app
    @Environment(AppPreferences.self) private var preferences
    @Environment(\.openURL) private var openURL
    @State private var query = ""
    #if DEBUG
        /// `-uitest-habits-settings`: opens Reading habits, for screenshots.
        @State private var opensHabits = ProcessInfo.processInfo.arguments.contains(HabitsDebugSeed.settingsArgument)
        /// `-uitest-stremio-demo <state>`: opens Settings › Library with a canned Stremio import state.
        @State private var opensLibrary = ProcessInfo.processInfo.arguments.contains("-uitest-stremio-demo")
    #endif

    var body: some View {
        @Bindable var preferences = preferences
        List {
            if query.isEmpty {
                // At the top, as the Apple Account row in iOS Settings, with Friends under it once signed in.
                // Always here, so the place stays the account's even in a build without the account backend.
                SwiftUI.Section {
                    AccountSettingsRow()
                    if app.account.isAvailable, app.account.isSignedIn {
                        AccountFriendsSettingsRow()
                    }
                }
                .themedRows()
                // One place for repos, add-ons and servers, highlighted near the top.
                SwiftUI.Section {
                    NavigationLink(value: Page.sources) {
                        SettingsLabel(
                            "Sources",
                            subtitle: "\(app.sources.count) installed · repos, add-ons, servers",
                            systemImage: "puzzlepiece.extension.fill",
                            color: .purple
                        )
                    }
                    .accessibilityIdentifier("settings.sources.row")
                    .listRowBackground(Color.accentColor.opacity(0.14))
                } footer: {
                    Text("Each type of title lists its own sources in Browse; adding and removing them happens here.")
                }
                SwiftUI.Section {
                    Toggle(isOn: $preferences.incognitoMode) {
                        SettingsLabel(
                            "Incognito mode",
                            subtitle: "Pauses reading history",
                            systemImage: "eyeglasses",
                            color: Color(white: 0.3)
                        )
                    }
                }
                .themedRows()
                SwiftUI.Section {
                    NavigationLink(value: Page.modes) {
                        SettingsLabel(
                            "Modes",
                            subtitle: MediaModeStore.shared.modeFlags.onModes.map(\.title).joined(separator: ", "),
                            systemImage: "square.grid.2x2.fill",
                            color: .pink
                        )
                    }
                    .accessibilityIdentifier("settings.modes.row")
                } footer: {
                    Text(
                        "Watch anime and shows, or read books, next to your manga. Pick a mode from the chip."
                    )
                }
                .themedRows()
                SwiftUI.Section {
                    NavigationLink(value: Page.downloads) {
                        HStack {
                            SettingsLabel("Download manager", systemImage: "tray.and.arrow.down.fill", color: .blue)
                            Spacer()
                            if !app.downloads.queue.isEmpty {
                                Text("\(app.downloads.queue.count)")
                                    .font(.footnote.weight(.semibold).monospacedDigit())
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                    if MediaModeStore.shared.featureEnabled {
                        NavigationLink(value: Page.videoDownloads) {
                            HStack {
                                SettingsLabel(
                                    "Video downloads",
                                    systemImage: "arrow.down.circle.fill",
                                    color: .purple
                                )
                                Spacer()
                                if !MediaDownloadCenter.shared.active.isEmpty {
                                    Text("\(MediaDownloadCenter.shared.active.count)")
                                        .font(.footnote.weight(.semibold).monospacedDigit())
                                        .foregroundStyle(.secondary)
                                }
                            }
                        }
                    }
                    NavigationLink(value: Page.stats) {
                        SettingsLabel("Statistics", systemImage: "chart.bar.xaxis", color: .pink)
                    }
                    NavigationLink(value: Page.sendToTV) {
                        SettingsLabel(
                            "Send to TV",
                            subtitle: "Set up Yorin on an Android TV from this phone",
                            systemImage: "tv",
                            color: .indigo
                        )
                    }
                    Social.features?.settingsRows()
                }
                .themedRows()
                ForEach(Section.groups, id: \.self) { group in
                    SwiftUI.Section {
                        ForEach(group) { section in
                            NavigationLink(value: section) { label(section) }
                        }
                    }
                    .themedRows()
                }
                SwiftUI.Section {
                    Button {
                        if let url = URL(string: "https://yorin.app/#faq") {
                            openURL(url)
                        }
                    } label: {
                        HStack {
                            SettingsLabel("Help", systemImage: "questionmark", color: .blue)
                                .foregroundStyle(.primary)
                            Spacer()
                            Image(systemName: "arrow.up.right").font(.footnote).foregroundStyle(.tertiary)
                        }
                    }
                    NavigationLink(value: Section.about) {
                        HStack {
                            label(.about)
                            Spacer()
                            Text("v\(Bundle.main.shortVersion)").foregroundStyle(.secondary)
                        }
                    }
                }
                .themedRows()
            } else {
                searchResults
            }
        }
        .listStyle(.insetGrouped)
        .navigationTitle("Settings")
        .searchable(text: $query, prompt: "Search settings")
        .themedBackground()
        .overlay {
            if !query.isEmpty, matches.isEmpty, Self.pageMatches(query).isEmpty {
                ContentUnavailableView.search(text: query)
            }
        }
        #if DEBUG
        .navigationDestination(isPresented: $opensHabits) { ReadingHabitsSettingsView() }
        .navigationDestination(isPresented: $opensLibrary) { LibrarySettingsView() }
        #endif
        .navigationDestination(for: Page.self) { page in
            switch page {
            case .downloads: DownloadsView()
            case .stats: StatsView()
            case .watching: WatchingSettingsView()
            case .videoDownloads: MediaDownloadsView()
            case .sendToTV: SendToTVView()
            case .account: AccountSettingsView()
            case .friends: AccountFriendsView()
            case .torrentStreaming: TorrentSettingsView()
            case .torbox: TorBoxSettingsView()
            case .realdebrid: RealDebridSettingsView()
            case .sources: SettingsSourcesPage()
            case .bookSources: SettingsSourcesPage(jump: .novels)
            case .modes: ManageModesView(showsSettings: true)
            }
        }
        .navigationDestination(for: Section.self) { section in
            switch section {
            case .general: GeneralSettingsView()
            case .appearance: AppearanceSettingsView()
            case .library: LibrarySettingsView()
            case .reader: ReaderSettingsView()
            case .habits: ReadingHabitsSettingsView()
            case .downloads: DownloadSettingsView()
            case .browse: BrowseSettingsView()
            case .tracking: TrackingSettingsView()
            case .discord: DiscordSettingsView()
            case .sync: SyncSettingsView()
            case .backup: BackupSettingsView()
            case .security: SecuritySettingsView()
            case .advanced: AdvancedSettingsView()
            case .about: AboutView()
            }
        }
    }

    /// J2K's settings search: matching settings, each opening its section.
    private var searchResults: some View {
        SwiftUI.Section {
            ForEach(Array(matches.enumerated()), id: \.offset) { _, match in
                let (section, term) = match
                NavigationLink(value: section) {
                    SettingsLabel(term, subtitle: section.title, systemImage: section.systemImage, color: section.color)
                }
            }
            ForEach(Array(Self.pageMatches(query).enumerated()), id: \.offset) { _, entry in
                NavigationLink(value: entry.page) {
                    SettingsLabel(
                        entry.title,
                        subtitle: entry.location,
                        systemImage: entry.systemImage,
                        color: entry.color
                    )
                }
            }
        }
        .themedRows()
    }

    private var matches: [(section: Section, term: String)] {
        Section.allCases.flatMap(Section.shownWhenAvailable).flatMap { section in
            section.searchTerms.filter { $0.localizedCaseInsensitiveContains(query) }.map { (section, $0) }
        }
    }

    @ViewBuilder
    private func label(_ section: Section) -> some View {
        if section == .habits {
            HabitsSettingsRowLabel(section: section)
        } else {
            SettingsLabel(section.title, systemImage: section.systemImage, color: section.color)
        }
    }
}
