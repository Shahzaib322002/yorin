import SwiftUI

/// The Settings tab, grouped as Aidoku's settings: incognito mode at the top, the download
/// manager and stats (J2K's overflow menu items), then J2K's settings sections
/// (`SettingsMainController`) in J2K's order, and help and about at the bottom.
struct SettingsView: View {
    enum Section: String, CaseIterable, Identifiable, Hashable {
        case general, appearance, library, reader, downloads, browse, tracking, sync, backup, security, advanced, about

        var id: Self {
            self
        }

        var title: String {
            switch self {
            case .general: "General"
            case .appearance: "Appearance"
            case .library: "Library"
            case .reader: "Reader"
            case .downloads: "Downloads"
            case .browse: "Browse"
            case .tracking: "Tracking"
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
            case .downloads: "arrow.down.circle.fill"
            case .browse: "safari.fill"
            case .tracking: "arrow.triangle.2.circlepath"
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
            case .downloads: .teal
            case .browse: .cyan
            case .tracking: .orange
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
            [.library, .reader, .downloads, .browse],
            [.tracking, .sync, .backup],
            [.security, .advanced],
        ]

        /// Settings inside this section, for J2K's settings search.
        var searchTerms: [String] {
            switch self {
            case .general: [
                    "Starting screen", "Date format", "Incognito mode", "Search tab", "Haptics", "Daily reading goal",
                    "Pick up again", "Anime, Movies & TV", "Modes",
                ]
            case .appearance: ["Theme", "Light theme", "Dark theme", "Pure black dark mode", "Night mode", "App icon"]
            case .library: [
                    "Layout", "Unread badge", "Show all categories", "Number of items", "Automatic updates",
                    "Only on Wi-Fi", "Skip completed series", "Skip series with unread chapters", "Refresh covers",
                    "Categories to update", "Completed or dropped on a tracker", "What gets updated",
                ]
            case .reader: [
                    "Reading mode", "Background", "Page number", "Keep screen on", "Preload", "Tap zones",
                    "Invert tapping", "Side padding",
                ]
            case .downloads: [
                    "Download new chapters", "Download ahead", "Auto-download categories", "Delete after reading",
                    "Delete when marked as read", "Queue",
                ]
            case .browse: [
                    "Browse style", "Traditional", "Modern", "Customize Browse", "Only search pinned sources",
                    "Hidden sources", "Extension repositories", "Languages",
                ]
            case .tracking: TrackerID.mangaTrackers.map(\.name) + ["Movies & TV"] + TrackerID.tvTrackers.map(\.name)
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
        case downloads, stats, watching, videoDownloads, sendToTV, account, friends
    }

    @Environment(AppModel.self) private var app
    @Environment(AppPreferences.self) private var preferences
    @Environment(\.openURL) private var openURL
    @State private var query = ""

    var body: some View {
        @Bindable var preferences = preferences
        List {
            if query.isEmpty {
                // At the top, as the Apple Account row in iOS Settings, with Friends under it once signed in.
                if app.account.isAvailable {
                    SwiftUI.Section {
                        AccountSettingsRow()
                        if app.account.isSignedIn {
                            AccountFriendsSettingsRow()
                        }
                    }
                    .themedRows()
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
                    FeatureSwitchRow(feature: .media)
                    if MediaModeStore.shared.featureEnabled {
                        NavigationLink(value: Page.watching) {
                            SettingsLabel(
                                "Watching",
                                subtitle: "Player, subtitles, quality and data",
                                systemImage: "play.rectangle.fill",
                                color: .pink
                            )
                        }
                        .accessibilityIdentifier("settings.watching.row")
                    }
                } footer: {
                    Text("Watch anime, shows and movies next to your manga. Pick a mode from the chip in Library.")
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
            if !query.isEmpty, matches.isEmpty {
                ContentUnavailableView.search(text: query)
            }
        }
        .navigationDestination(for: Page.self) { page in
            switch page {
            case .downloads: DownloadsView()
            case .stats: StatsView()
            case .watching: WatchingSettingsView()
            case .videoDownloads: MediaDownloadsView()
            case .sendToTV: SendToTVView()
            case .account: AccountSettingsView()
            case .friends: AccountFriendsView()
            }
        }
        .navigationDestination(for: Section.self) { section in
            switch section {
            case .general: GeneralSettingsView()
            case .appearance: AppearanceSettingsView()
            case .library: LibrarySettingsView()
            case .reader: ReaderSettingsView()
            case .downloads: DownloadSettingsView()
            case .browse: BrowseSettingsView()
            case .tracking: TrackingSettingsView()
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
        }
        .themedRows()
    }

    private var matches: [(section: Section, term: String)] {
        Section.allCases.flatMap { section in
            section.searchTerms.filter { $0.localizedCaseInsensitiveContains(query) }.map { (section, $0) }
        }
    }

    private func label(_ section: Section) -> some View {
        SettingsLabel(section.title, systemImage: section.systemImage, color: section.color)
    }
}
