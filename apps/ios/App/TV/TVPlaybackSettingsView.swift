import MediaCore
import SwiftUI

/// Settings › Playback: the player engine, quality, audio and subtitles, and the next-episode card. Stored under the
/// same keys the iPhone's player settings use (`TVPlayerSettings`).
struct TVPlaybackSettingsView: View {
    @State private var revision = 0

    var body: some View {
        let _ = revision
        ScrollView(.vertical, showsIndicators: false) {
            VStack(alignment: .leading, spacing: TVTheme.space5) {
                TVHeader(title: "Playback", subtitle: "How videos start on this Apple TV.")
                VStack(alignment: .leading, spacing: TVTheme.space2) {
                    TVSectionTitle(text: "Video")
                    TVChoiceRow(
                        id: "pb.engine", title: "Player", first: true,
                        detail: "Automatic uses mpv for MKV and styled subtitles.",
                        choices: PlayerEnginePreference.allCases, selection: TVPlayerSettings.engine,
                        label: \.title
                    ) { TVPlayerSettings.engine = $0; revision += 1 }
                    TVChoiceRow(
                        id: "pb.quality", title: "Preferred quality", detail: "Picked first when a source offers it.",
                        choices: TVPlayerSettings.qualityChoices, selection: TVPlayerSettings.quality,
                        label: TVPlayerSettings.qualityTitle
                    ) { TVPlayerSettings.quality = $0; revision += 1 }
                    TVToggleRow(
                        id: "pb.autoplay", title: "Play next episode automatically",
                        detail: "Off keeps the Up next card waiting for you.", isOn: TVPlayerSettings.autoplayNext
                    ) { TVPlayerSettings.autoplayNext.toggle(); revision += 1 }
                }
                .focusSection()
                VStack(alignment: .leading, spacing: TVTheme.space2) {
                    TVSectionTitle(text: "Audio and subtitles")
                    TVChoiceRow(
                        id: "pb.kind", title: "Sub or dub", detail: "For anime that lists both.",
                        choices: AudioPreference.allCases, selection: AudioPreference(kind: TVPlayerSettings.kind),
                        label: \.title
                    ) { TVPlayerSettings.kind = $0.kind; revision += 1 }
                    TVChoiceRow(
                        id: "pb.audio", title: "Audio language", detail: "Picked first when a stream names its audio.",
                        choices: [nil] + TVPlayerSettings.languages.map { Optional($0.code) },
                        selection: TVPlayerSettings.audioLanguage, label: TVPlayerSettings.languageName
                    ) { TVPlayerSettings.audioLanguage = $0; revision += 1 }
                    TVChoiceRow(
                        id: "pb.subs", title: "Subtitles", detail: "Chosen when a stream has them in this language.",
                        choices: ["off"] + TVPlayerSettings.languages.map(\.code),
                        selection: TVPlayerSettings.subtitlesOff ? "off" : TVPlayerSettings.subtitleLanguage,
                        label: { $0 == "off" ? "Off" : TVPlayerSettings.languageName($0) }
                    ) { TVPlayerSettings.subtitleLanguage = $0; revision += 1 }
                }
                .focusSection()
            }
            .padding(.leading, TVTheme.contentInset)
            .padding(.trailing, TVTheme.safeSide)
            .padding(.vertical, TVTheme.safeVertical)
            .frame(maxWidth: 1700, alignment: .leading)
        }
        .modifier(TVRestoreFocus(target: .item("pb.engine")))
    }
}
