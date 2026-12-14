import MangaData
import SwiftUI

/// J2K's General settings, plus the tab bar's optional Search tab.
struct GeneralSettingsView: View {
    @Environment(AppPreferences.self) private var preferences
    @Bindable private var haptics = HapticsSettings.shared

    static let dateFormats = ["", "MM/dd/yy", "dd/MM/yy", "yyyy-MM-dd", "dd MMM yyyy", "MMM dd, yyyy"]

    var body: some View {
        @Bindable var preferences = preferences
        Form {
            Section {
                Picker("Starting screen", selection: $preferences.startingTab) {
                    ForEach(RootView.Tab.startable.filter { preferences.visibleTabs.contains($0) }) { tab in
                        Text(tab.title).tag(tab.rawValue)
                    }
                }
                Toggle(isOn: $preferences.showSearchTab) {
                    Text("Search tab")
                    Text("Global search in the tab bar")
                }
            } header: {
                Text("Navigation")
            }
            .themedRows()
            Section("Dates") {
                Picker("Date format", selection: $preferences.dateFormat) {
                    ForEach(Self.dateFormats, id: \.self) { format in
                        Text(format.isEmpty ? "Default" : formattedDate(Date(), pattern: format)).tag(format)
                    }
                }
            }
            .themedRows()
            Section {
                Toggle(isOn: $haptics.isEnabled) {
                    Text("Haptics")
                    Text("Light taps for actions like marking chapters read")
                }
            } header: {
                Text("Feedback")
            }
            .themedRows()
            HabitSettingsSection()
            Section {
                Toggle(isOn: $preferences.incognitoMode) {
                    Text("Incognito mode")
                    Text("Pauses reading history")
                }
            }
            .themedRows()
        }
        .navigationTitle("General")
        .navigationBarTitleDisplayMode(.inline)
        .themedBackground()
    }
}

/// J2K's Reader settings (the defaults; each series can override its reading mode).
struct ReaderSettingsView: View {
    @Environment(AppPreferences.self) private var preferences
    @AppStorage(ReaderCapture.longTapKey) private var longTap = true

    var body: some View {
        @Bindable var preferences = preferences
        Form {
            Section("General") {
                Picker("Default reading mode", selection: $preferences.defaultReadingMode) {
                    ForEach(ReadingMode.allCases.filter { $0 != .default }) { Text($0.title).tag($0) }
                }
                Picker("Background", selection: $preferences.readerBackground) {
                    ForEach(ReaderBackground.allCases) { Text($0.title).tag($0) }
                }
                Toggle("Show page number", isOn: $preferences.showPageNumber)
                Toggle("Keep screen on", isOn: $preferences.keepScreenOn)
                Toggle("Long tap for page actions", isOn: $longTap)
                Stepper(
                    "Preload \(preferences.readerPreloadSize) pages",
                    value: $preferences.readerPreloadSize,
                    in: 2 ... 20
                )
            }
            .themedRows()
            Section("Paged") {
                Picker("Tap zones", selection: $preferences.pagerNavigation) {
                    ForEach(TapNavigation.allCases) { Text($0.title).tag($0) }
                }
                Picker("Invert tapping", selection: $preferences.invertTapping) {
                    ForEach(TappingInvert.allCases) { Text($0.title).tag($0) }
                }
            }
            .themedRows()
            Section("Long strip") {
                Picker("Tap zones", selection: $preferences.webtoonNavigation) {
                    ForEach(TapNavigation.allCases) { Text($0.title).tag($0) }
                }
                Stepper(
                    "Side padding \(preferences.webtoonSidePadding)%",
                    value: $preferences.webtoonSidePadding,
                    in: 0 ... 25,
                    step: 5
                )
            }
            .themedRows()
            ReaderDisplaySettingsSections()
        }
        .navigationTitle("Reader")
        .navigationBarTitleDisplayMode(.inline)
        .themedBackground()
    }
}

/// J2K's Browse settings: the style, what Browse › Sources shows, global search scope, listing display and hidden
/// sources; Manage sources opens Settings › Sources.
struct BrowseSettingsView: View {
    @Environment(AppModel.self) private var app
    @Environment(AppPreferences.self) private var preferences
    @AppStorage(BrowseSourcesKeys.getMore) private var getMore = true
    @AppStorage(BrowseSourcesKeys.everyTypeAsTabs) private var everyTypeAsTabs = false

    var body: some View {
        @Bindable var preferences = preferences
        Form {
            BrowseStyleSettingsSection()
            Section("Global search") {
                Toggle("Only search pinned sources", isOn: $preferences.onlySearchPinned)
            }
            .themedRows()
            Section("Display") {
                Toggle("Show sources as a list", isOn: $preferences.browseAsList)
            }
            .themedRows()
            Section("Hidden sources") {
                let hidden = app.sources.filter { preferences.hiddenSources.contains(String($0.id)) }
                if hidden.isEmpty {
                    Text("None").foregroundStyle(.secondary)
                }
                ForEach(hidden, id: \.id) { source in
                    HStack {
                        Text(source.displayName)
                        Spacer()
                        Button("Show") { preferences.hiddenSources.remove(String(source.id)) }
                            .buttonStyle(.borderless)
                    }
                }
            }
            .themedRows()
            Section {
                Toggle(isOn: $getMore) {
                    VStack(alignment: .leading, spacing: 1) {
                        Text("Get more below your sources")
                        Text("Install from each repository right in Browse").font(.caption).foregroundStyle(.secondary)
                    }
                }
                .accessibilityIdentifier("settings.browse.getMore")
                Toggle(isOn: $everyTypeAsTabs) {
                    VStack(alignment: .leading, spacing: 1) {
                        Text("Show every type as tabs")
                        Text("Manga, Anime, Movies & TV and Books together").font(.caption).foregroundStyle(.secondary)
                    }
                }
                .accessibilityIdentifier("settings.browse.everyType")
            } header: {
                Text("Sources in Browse")
            } footer: {
                Text("Off: Browse shows the sources of the mode you are in. To add anime sources, switch to Anime.")
            }
            .themedRows()
            Section {
                NavigationLink(value: SettingsView.Page.sources) {
                    VStack(alignment: .leading, spacing: 1) {
                        Text("Manage sources")
                        Text("Repositories, add-ons, servers, languages").font(.caption).foregroundStyle(.secondary)
                    }
                }
                .accessibilityIdentifier("settings.browse.manage")
            }
            .themedRows()
        }
        .navigationTitle("Browse")
        .navigationBarTitleDisplayMode(.inline)
        .themedBackground()
    }
}

/// J2K's Security settings.
struct SecuritySettingsView: View {
    @Environment(AppPreferences.self) private var preferences

    var body: some View {
        @Bindable var preferences = preferences
        Form {
            Section {
                Toggle("Require unlock", isOn: $preferences.useBiometrics)
                if preferences.useBiometrics {
                    Picker("Lock when idle", selection: $preferences.lockAfter) {
                        Text("Always").tag(0)
                        Text("After 1 minute").tag(1)
                        Text("After 2 minutes").tag(2)
                        Text("After 5 minutes").tag(5)
                        Text("After 10 minutes").tag(10)
                        Text("Only on launch").tag(-1)
                    }
                }
            } footer: {
                Text("Uses Face ID, Touch ID or your passcode.")
            }
            .themedRows()
            Section {
                Picker("Hide app contents", selection: $preferences.secureScreen) {
                    ForEach(SecureScreenMode.allCases) { Text($0.title).tag($0) }
                }
            } footer: {
                Text("Hides the library in the app switcher.")
            }
            .themedRows()
            Section {
                Toggle(isOn: $preferences.incognitoMode) {
                    Text("Incognito mode")
                    Text("Pauses reading history")
                }
            }
            .themedRows()
        }
        .navigationTitle("Security")
        .navigationBarTitleDisplayMode(.inline)
        .themedBackground()
    }
}

/// J2K's Advanced settings: caches and database clean-up.
struct AdvancedSettingsView: View {
    @Environment(AppModel.self) private var app
    @State private var message: String?
    @State private var confirmingClear = false

    var body: some View {
        Form {
            Section {
                Button("Clear cover cache") {
                    Task {
                        await ImageLoader.shared.clear()
                        message = "Cover cache cleared."
                    }
                }
                Button("Clear database", role: .destructive) { confirmingClear = true }
            } footer: {
                Text("Clearing the database removes manga that are not in your library and have no reading history.")
            }
            .themedRows()
            if let message {
                Section {
                    Label(message, systemImage: "checkmark.circle.fill").foregroundStyle(.secondary)
                }
                .themedRows()
            }
        }
        .navigationTitle("Advanced")
        .navigationBarTitleDisplayMode(.inline)
        .themedBackground()
        .confirmationDialog("Clear database?", isPresented: $confirmingClear) {
            Button("Clear", role: .destructive) {
                Task {
                    let removed = await (try? app.database.deleteNonLibraryManga()) ?? 0
                    message = "Removed \(removed) manga."
                }
            }
        }
    }
}

/// A date in J2K's chosen pattern (`app_date_format`), or the system's medium style when empty.
func formattedDate(_ date: Date, pattern: String) -> String {
    guard !pattern.isEmpty else { return date.formatted(date: .abbreviated, time: .omitted) }
    let formatter = DateFormatter()
    formatter.dateFormat = pattern
    return formatter.string(from: date)
}
