import SwiftUI

/// J2K's Library settings: display defaults and library updates.
struct LibrarySettingsView: View {
    @AppStorage(DetailsExtras.moreLikeThisKey) private var showMoreLikeThis = true
    @AppStorage(DetailsExtras.personalKey) private var showPersonalRows = false
    @State private var confirmingStremioDisconnect = false
    @Environment(AppModel.self) private var app
    @Environment(AppPreferences.self) private var preferences

    /// `-uitest-stremio-demo <state>` (debug builds): the Import section goes first, for screenshots.
    private static var stremioDemo: Bool {
        #if DEBUG
            ProcessInfo.processInfo.arguments.contains("-uitest-stremio-demo")
        #else
            false
        #endif
    }

    static let intervals = [0, 6, 12, 24, 48, 72, 168]

    var body: some View {
        @Bindable var preferences = preferences
        @Bindable var insights = LibraryInsightsSettings.shared
        @Bindable var titles = TitleAliases.shared
        let updateSettings = LibraryUpdateSettings.shared
        Form {
            if Self.stremioDemo {
                ImportSettingsSection(confirmingDisconnect: $confirmingStremioDisconnect)
            }
            Section("Display") {
                Picker("Layout", selection: $preferences.libraryLayout) {
                    ForEach(LibraryLayout.allCases) { Text($0.title).tag($0) }
                }
                Picker("Unread badge", selection: $preferences.unreadBadge) {
                    ForEach(UnreadBadge.allCases) { Text($0.title).tag($0) }
                }
                Toggle("Download badge", isOn: $preferences.downloadBadge)
                Toggle("Tracker status badge", isOn: $insights.statusBadges)
                NavigationLink {
                    LibrarySectionsView()
                } label: {
                    LabeledContent("Library sections", value: LibrarySectionsView.summary)
                }
                NavigationLink(value: Route.smartCategories) {
                    LabeledContent("Categories", value: SmartCategoriesView.summary)
                }
                Picker("Category layout", selection: $preferences.categoryLayout) {
                    ForEach(LibraryCategoryLayout.allCases) { Text($0.title).tag($0) }
                }
                Toggle("Show number of items", isOn: $preferences.categoryItemCounts)
                Picker("Category header", selection: $preferences.categoryHeaderBehaviour) {
                    ForEach(LibraryCategoryHeaderBehaviour.allCases) { Text($0.title).tag($0) }
                }
            }
            .themedRows()
            Section {
                Toggle("English titles", isOn: $titles.englishOn)
            } footer: {
                Text("Anime and manga show their English name when AniList or MyAnimeList has one.")
            }
            .themedRows()
            Section {
                Toggle("Mark stalled series", isOn: $insights.stalledEnabled)
                Toggle("Score and notes on series pages", isOn: $showPersonalRows)
                Toggle("\"More like this\" on series pages", isOn: $showMoreLikeThis)
                if insights.stalledEnabled {
                    Picker("Not read for", selection: $insights.stalledDays) {
                        ForEach(LibraryInsightsSettings.dayChoices, id: \.self) { Text("\($0) days").tag($0) }
                    }
                }
            } header: {
                Text("Stalled series")
            } footer: {
                Text("Series you started but haven't read for a while, with chapters still unread, get a small "
                    + "moon badge and a \"Stalled\" filter in the library's filter bar.")
            }
            .themedRows()
            Section {
                Toggle("Warn about duplicates", isOn: $preferences.warnDuplicatesOnAdd)
            } header: {
                Text("Adding to library")
            } footer: {
                Text("Before adding a manga, check the library for an entry with the same name on any source.")
            }
            .themedRows()
            if !Self.stremioDemo {
                ImportSettingsSection(confirmingDisconnect: $confirmingStremioDisconnect)
            }
            Section {
                Picker("Automatic updates", selection: $preferences.libraryUpdateInterval) {
                    ForEach(Self.intervals, id: \.self) { hours in
                        Text(Self.intervalTitle(hours)).tag(hours)
                    }
                }
                .onChange(of: preferences.libraryUpdateInterval) { _, hours in
                    LibraryUpdater.scheduleBackgroundUpdate(intervalHours: hours)
                }
                Toggle("Only on Wi-Fi", isOn: $preferences.libraryUpdateOnlyOnWiFi)
                NavigationLink(value: Route.libraryUpdateCategories) {
                    LabeledContent("Categories", value: LibraryUpdateSettings.summary(
                        included: updateSettings.includedCategories,
                        excluded: updateSettings.excludedCategories
                    ))
                }
                ForEach(UpdateRestriction.allCases) { restriction in
                    Toggle(restriction.title, isOn: Binding(
                        get: { preferences.libraryUpdateRestrictions.contains(restriction.rawValue) },
                        set: { on in
                            if on {
                                preferences.libraryUpdateRestrictions.insert(restriction.rawValue)
                            } else {
                                preferences.libraryUpdateRestrictions.remove(restriction.rawValue)
                            }
                        }
                    ))
                }
                NavigationLink(value: Route.libraryUpdatePreview) {
                    Label("What gets updated", systemImage: "list.bullet.rectangle")
                }
                Toggle("Refresh details and covers", isOn: $preferences.libraryUpdateRefreshDetails)
                Button("Update library now") {
                    Task { await LibraryUpdater.requestNotificationPermission() }
                    app.updater.start(app: app, preferences: preferences)
                }
                .disabled(app.updater.isRunning)
            } header: {
                Text("Updates")
            } footer: {
                Text(lastUpdateText +
                    " iOS decides when background updates run; they are reliable only while the app is open.")
            }
            .themedRows()
            SourceHealthSettingsSection()
            Social.features?.librarySettingsSection()
        }
        .modifier(StremioImportPresentation(confirmingDisconnect: $confirmingStremioDisconnect))
        .navigationTitle("Library")
        .navigationBarTitleDisplayMode(.inline)
        .themedBackground()
    }

    private var lastUpdateText: String {
        guard preferences.lastLibraryUpdate > 0 else { return "Never updated." }
        let date = Date(timeIntervalSince1970: preferences.lastLibraryUpdate)
        return "Last updated \(date.formatted(.relative(presentation: .named)))."
    }

    static func intervalTitle(_ hours: Int) -> String {
        switch hours {
        case 0: "Manual"
        case 168: "Weekly"
        case 24: "Daily"
        case 48: "Every 2 days"
        case 72: "Every 3 days"
        default: "Every \(hours) hours"
        }
    }
}

/// The daily source health check's switch and the way to its screen.
private struct SourceHealthSettingsSection: View {
    @Environment(AppModel.self) private var app
    @Environment(AppPreferences.self) private var preferences

    var body: some View {
        @Bindable var health = app.health
        Section {
            Toggle("Daily source health check", isOn: $health.checksEnabled)
                .onChange(of: health.checksEnabled) {
                    LibraryUpdater.scheduleBackgroundUpdate(intervalHours: preferences.libraryUpdateInterval)
                }
            NavigationLink(value: Route.sourceHealth) {
                Label("Source health", systemImage: "stethoscope")
            }
        } header: {
            Text("Source health")
        } footer: {
            Text("Once a day, fetch one library series' chapters from each source and notify you when a "
                + "source starts failing or needs a Cloudflare check. Follows \"Only on Wi-Fi\".")
        }
        .themedRows()
    }
}
