import MediaCore
import SwiftUI
import UIKit
import UserNotifications

/// Settings → Watching: player defaults, playback flow, audio and subtitles, quality and data.
struct WatchingSettingsView: View {
    @Environment(AppPreferences.self) private var preferences
    @Environment(\.openURL) private var openURL
    @Environment(\.scenePhase) private var scenePhase
    @Bindable var settings: PlayerSettings = .shared
    @Bindable var discover: DiscoverPreferences = .shared
    var torrents: TorrentSettings = .shared
    /// The system's notification permission, read when the page opens and when it returns to the foreground.
    @State private var notificationStatus: UNAuthorizationStatus = .notDetermined

    var body: some View {
        @Bindable var preferences = preferences
        Form {
            Section {
                Toggle(isOn: $settings.startInFullScreen) {
                    Text("Start in full screen")
                    Text("Opens straight into the full-screen player, turned sideways.")
                }
                .accessibilityIdentifier("settings.watching.startFullScreen")
                Picker(selection: $settings.playPress) {
                    ForEach(PlayPressBehavior.allCases) { Text($0.title).tag($0) }
                } label: {
                    Text("When I press Play")
                    Text(settings.playPress.detail)
                }
                .accessibilityIdentifier("settings.watching.playPress")
                Picker("When an episode opens", selection: $settings.resume) {
                    ForEach(ResumeBehavior.allCases) { Text($0.title).tag($0) }
                }
            } header: {
                Text("Opening an episode")
            } footer: {
                Text("Off by default: episodes open on the watch page, with the video on top and the episode list "
                    + "below. Leave full screen any time to get back to it. On iPad the player opens full screen in "
                    + "the window you use, without turning.")
            }
            .themedRows()
            Section {
                Picker("Double-tap to seek", selection: $settings.doubleTapStep) {
                    ForEach(PlayerSettings.doubleTapSteps, id: \.self) { Text("\($0) seconds").tag($0) }
                }
                Toggle("Picture in Picture on leaving the app", isOn: $settings.autoPiP)
                Toggle("Volume boost up to 200%", isOn: $settings.volumeBoost)
                Picker("Player engine", selection: $settings.engine) {
                    ForEach(PlayerEnginePreference.allCases) { Text($0.title).tag($0) }
                }
                .accessibilityIdentifier("settings.watching.engine")
            } header: {
                Text("Player")
            } footer: {
                Text(engineFooter)
            }
            .themedRows()
            Section {
                Toggle("Autoplay next episode", isOn: $settings.autoplay)
                Toggle("Skip filler on autoplay", isOn: $settings.skipFillerOnAutoplay)
                skipPicker("Skip intro", $settings.skipIntro)
                skipPicker("Skip outro", $settings.skipOutro)
                skipPicker("Skip recap", $settings.skipRecap)
                Picker("Mark watched at", selection: $settings.watchedThreshold) {
                    ForEach(PlayerSettings.watchedThresholds, id: \.self) { Text("\(Int($0 * 100))%").tag($0) }
                }
            } header: {
                Text("Playback flow")
            } footer: {
                Text("Button shows a Skip pill; Auto skips on its own with an Undo. An episode also counts as "
                    + "watched when its ending starts, if that comes first. Trackers update then.")
            }
            .themedRows()
            Section {
                Picker("Preferred audio", selection: $settings.audioPreference) {
                    ForEach(AudioPreference.allCases) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented)
                NavigationLink {
                    SubtitleLanguagesView(settings: settings)
                } label: {
                    LabeledContent("Subtitle languages", value: languagesSummary)
                }
                Toggle("Find missing subtitles on OpenSubtitles", isOn: $settings.onlineSubtitlesAuto)
                NavigationLink {
                    SubtitleStyleSettingsView(settings: settings)
                } label: {
                    Text("Subtitle style")
                }
                SubtitleStylePreview(style: settings.subtitleStyle)
                    .listRowInsets(EdgeInsets(top: 8, leading: 16, bottom: 8, trailing: 16))
            } header: {
                Text("Audio and subtitles")
            } footer: {
                Text("A title remembers the subtitle language and audio track you last picked for it. OpenSubtitles "
                    + "needs the title's IMDb id.")
            }
            .themedRows()
            Section {
                NavigationLink {
                    MediaStorageSettingsView()
                } label: {
                    LabeledContent(
                        "Downloads and storage",
                        value: formattedSize(MediaDownloadCenter.shared.totalBytes)
                    )
                }
                .accessibilityIdentifier("settings.watching.storage")
            } header: {
                Text("Offline")
            }
            .themedRows()
            Section {
                qualityPicker("Default quality on Wi-Fi", $settings.defaultQuality)
                qualityPicker("Default quality on cellular", $settings.defaultQualityCellular)
                Picker("Stream on cellular", selection: $settings.cellularPolicy) {
                    ForEach(CellularPolicy.allCases) { Text($0.title).tag($0) }
                }
            } header: {
                Text("Quality and data")
            } footer: {
                Text("Cellular includes Low Data Mode and personal hotspots.")
            }
            .themedRows()
            Section {
                NavigationLink {
                    TorrentSettingsView()
                } label: {
                    LabeledContent("Torrent streaming", value: torrents.enabled ? "On" : "Off")
                }
                .accessibilityIdentifier("settings.watching.torrent")
                NavigationLink {
                    TorBoxSettingsView()
                } label: {
                    LabeledContent("TorBox", value: TorBoxService.shared.connected ? "On" : "Off")
                }
                .accessibilityIdentifier("settings.watching.torbox")
                NavigationLink {
                    RealDebridSettingsView()
                } label: {
                    LabeledContent("Real-Debrid", value: RealDebridService.shared.connected ? "On" : "Off")
                }
                .accessibilityIdentifier("settings.watching.realdebrid")
            } header: {
                Text("Stremio add-ons")
            } footer: {
                Text("Peer-to-peer (P2P) playback of the torrent and magnet streams add-ons return, with a VPN "
                    + "by default. TorBox and Real-Debrid (debrid) play the ones they have cached from their "
                    + "servers instead.")
            }
            .themedRows()
            Section {
                Toggle("Notify me about new episodes", isOn: $preferences.mediaUpdateNotifications)
                    .accessibilityIdentifier("settings.watching.mediaNotifications")
                Button {
                    notificationAction()
                } label: {
                    LabeledContent("Notifications", value: notificationStatusText)
                }
                .accessibilityIdentifier("settings.watching.mediaNotifications.permission")
            } header: {
                Text("New episodes")
            } footer: {
                Text("When an automatic library update finds new episodes, Yorin posts one notification per title. "
                    + "Turning this off stops the episode notifications without changing the update schedule in "
                    + "Settings › Library.")
            }
            .themedRows()
            Section {
                NavigationLink {
                    EditDiscoverPage()
                } label: {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Edit Discover")
                        Text("Reorder or hide Discover's rows").font(.caption).foregroundStyle(.secondary)
                    }
                }
                .accessibilityIdentifier("settings.discover.edit")
                Toggle(isOn: $discover.adult) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Show adult titles")
                        Text("Includes AniList's 18+ titles in Discover, Schedule and search")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
            } header: {
                Text("Discover")
            }
            .themedRows()
        }
        .navigationTitle("Watching")
        .themedBackground()
        .accessibilityIdentifier("settings.watching")
        .task { await refreshNotificationStatus() }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active {
                Task { await refreshNotificationStatus() }
            }
        }
    }

    /// "On", "Off — turn on in Settings", or "Allow notifications".
    private var notificationStatusText: String {
        switch notificationStatus {
        case .authorized, .provisional, .ephemeral: "On"
        case .denied: "Off — turn on in Settings"
        default: "Allow notifications"
        }
    }

    /// Asks for permission when it was never asked (mirroring onboarding), opens the system Settings when denied.
    private func notificationAction() {
        switch notificationStatus {
        case .notDetermined:
            Task {
                await LibraryUpdater.requestNotificationPermission()
                await refreshNotificationStatus()
            }
        case .denied:
            if let url = URL(string: UIApplication.openNotificationSettingsURLString) {
                openURL(url)
            }
        default:
            break
        }
    }

    private func refreshNotificationStatus() async {
        notificationStatus = await UNUserNotificationCenter.current().notificationSettings().authorizationStatus
    }

    private var engineFooter: String {
        switch settings.engine {
        case .automatic:
            "Automatic plays HLS and MP4 with AVPlayer, and MKV, WebM and styled (ASS) subtitles with mpv. "
                + "A stream AVPlayer can't open gets another try with mpv."
        case .avPlayer:
            "MKV streams are skipped, and styled subtitles show as plain text."
        case .mpv:
            "Everything plays with mpv. Picture in Picture and AirPlay video need AVPlayer."
        }
    }

    private var languagesSummary: String {
        let names = settings.subtitleLanguages.map { MediaLanguage.displayName($0) }
        return names.isEmpty ? "None" : names.prefix(2).joined(separator: ", ") + (names.count > 2 ? " …" : "")
    }

    private func skipPicker(_ title: String, _ value: Binding<SkipMode>) -> some View {
        Picker(title, selection: value) {
            ForEach(SkipMode.allCases) { Text($0.title).tag($0) }
        }
    }

    private func qualityPicker(_ title: String, _ value: Binding<Int?>) -> some View {
        Picker(title, selection: value) {
            ForEach(PlayerSettings.qualityChoices, id: \.self) { height in
                Text(height.map { "\($0)p" } ?? "Auto").tag(height)
            }
        }
    }
}

/// The subtitle languages (`docs/subtitle-languages.md`): yours first, in order (drag to reorder, swipe to remove),
/// then every language to tick, with search.
struct SubtitleLanguagesView: View {
    @Bindable var settings: PlayerSettings
    @State private var query = ""

    /// Every language, alphabetical by name.
    static let choices: [String] = MediaLanguage.pickerCodes
        .sorted { MediaLanguage.displayName($0) < MediaLanguage.displayName($1) }

    static func matches(_ code: String, query: String) -> Bool {
        let text = query.trimmingCharacters(in: .whitespaces)
        return text.isEmpty || MediaLanguage.displayName(code).localizedCaseInsensitiveContains(text)
            || code.localizedCaseInsensitiveContains(text)
    }

    var body: some View {
        List {
            Section {
                ForEach(settings.subtitleLanguages.filter { Self.matches($0, query: query) }, id: \.self) { code in
                    row(code, chosen: true)
                }
                .onMove { settings.subtitleLanguages.move(fromOffsets: $0, toOffset: $1) }
                .onDelete { settings.subtitleLanguages.remove(atOffsets: $0) }
                .moveDisabled(!query.isEmpty)
            } header: {
                Text("Your languages")
            } footer: {
                Text("The player lists subtitles in these languages. Others stay one tap away under Show all "
                    + "languages. Subtitles without a language are always shown under Other. The first one a stream "
                    + "has is picked; without any, subtitles start off.")
            }
            .themedRows()
            Section("All languages") {
                let others = Self.choices.filter { code in
                    !settings.subtitleLanguages.contains { MediaLanguage.matches($0, code) }
                        && Self.matches(code, query: query)
                }
                ForEach(others, id: \.self) { code in
                    Button {
                        Haptics.play(.selection)
                        settings.subtitleLanguages.append(code)
                    } label: {
                        row(code, chosen: false)
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("settings.subtitleLanguages.add.\(code)")
                }
            }
            .themedRows()
        }
        .environment(\.editMode, .constant(.active))
        .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always), prompt: "Search languages")
        .navigationTitle("Subtitle languages")
        .themedBackground()
    }

    private func row(_ code: String, chosen: Bool) -> some View {
        HStack(spacing: 12) {
            Text(SubtitleLanguages.flag(code) ?? "💬").frame(width: 28)
            Text(MediaLanguage.displayName(code))
            Spacer(minLength: 0)
            Image(systemName: chosen ? "checkmark.circle.fill" : "plus.circle")
                .foregroundStyle(chosen ? AnyShapeStyle(.tint) : AnyShapeStyle(.secondary))
        }
        .contentShape(Rectangle())
    }
}

/// The style editor with its live preview pinned on top.
struct SubtitleStyleSettingsView: View {
    @Bindable var settings: PlayerSettings

    var body: some View {
        VStack(spacing: 0) {
            SubtitleStylePreview(style: settings.subtitleStyle)
                .padding(16)
            ScrollView {
                SubtitleStyleControls(settings: settings, inPlayer: false)
                    .padding(16)
            }
        }
        .navigationTitle("Subtitle style")
        .themedBackground()
    }
}
