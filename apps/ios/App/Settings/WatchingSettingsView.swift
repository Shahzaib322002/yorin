import MediaCore
import SwiftUI

/// Settings → Watching: player defaults, playback flow, audio and subtitles, quality and data.
struct WatchingSettingsView: View {
    @Bindable var settings: PlayerSettings = .shared
    @Bindable var discover: DiscoverPreferences = .shared

    var body: some View {
        Form {
            Section {
                Picker("When an episode opens", selection: $settings.resume) {
                    ForEach(ResumeBehavior.allCases) { Text($0.title).tag($0) }
                }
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

/// The ordered list of subtitle languages: drag to reorder, swipe to remove, add from a list.
struct SubtitleLanguagesView: View {
    @Bindable var settings: PlayerSettings

    static let choices = [
        "en",
        "es",
        "es-419",
        "pt-br",
        "pt",
        "fr",
        "de",
        "it",
        "ru",
        "ar",
        "tr",
        "pl",
        "id",
        "vi",
        "th",
        "ja",
        "ko",
        "zh",
        "nl",
        "sv",
        "cs",
        "hu",
        "ro",
        "el",
        "he",
        "hi",
        "uk",
        "et",
        "fi",
    ]

    var body: some View {
        List {
            Section {
                ForEach(settings.subtitleLanguages, id: \.self) { code in
                    Text(MediaLanguage.displayName(code))
                }
                .onMove { settings.subtitleLanguages.move(fromOffsets: $0, toOffset: $1) }
                .onDelete { settings.subtitleLanguages.remove(atOffsets: $0) }
            } footer: {
                Text("The first language a stream has is picked. Without any, subtitles start off.")
            }
            .themedRows()
            Section("Add") {
                ForEach(Self.choices.filter { !settings.subtitleLanguages.contains($0) }, id: \.self) { code in
                    Button {
                        settings.subtitleLanguages.append(code)
                    } label: {
                        Label(MediaLanguage.displayName(code), systemImage: "plus.circle.fill")
                    }
                }
            }
            .themedRows()
        }
        .environment(\.editMode, .constant(.active))
        .navigationTitle("Subtitle languages")
        .themedBackground()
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
