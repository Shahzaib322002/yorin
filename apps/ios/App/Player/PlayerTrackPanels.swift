import MediaCore
import SwiftUI

/// Audio renditions, every subtitle track (the source's, the stream's own and OpenSubtitles), the delay, two-tap
/// sync and a way into the style sheet.
struct PlayerTracksPanel: View {
    let model: PlayerModel

    var body: some View {
        VStack(spacing: 8) {
            if model.availableKinds.count > 1 {
                PlayerSectionHeader(title: model.availableKinds.contains(.raw) ? "Version" : "Sub / Dub")
                PlayerKindPicker(model: model)
            }
            if model.audioOptions.count > 1 {
                PlayerSectionHeader(title: "Audio")
                ForEach(model.audioOptions) { option in
                    PlayerChoiceRow(
                        title: option.name,
                        detail: option.language.map { MediaLanguage.displayName($0) },
                        selected: model.selectedAudioID == option.id
                    ) { model.chooseAudio(option.id) }
                }
            }
            PlayerSectionHeader(title: "Subtitles")
            PlayerChoiceRow(title: "Off", selected: model.selectedSubtitle == nil) { model.chooseSubtitle(nil) }
            ForEach(model.allSubtitleTracks, id: \.url) { ref in
                PlayerChoiceRow(
                    title: ref.label,
                    detail: detail(ref),
                    selected: model.selectedSubtitle == ref
                ) { model.chooseSubtitle(ref) }
            }
            HStack(spacing: 8) {
                panelButton("Search OpenSubtitles", image: "magnifyingglass") { model.open(.onlineSubtitles) }
                panelButton("Style", image: "textformat") { model.open(.subtitleStyle) }
            }
            .padding(.top, 4)
            if model.selectedSubtitle != nil {
                PlayerSubtitleTiming(model: model)
            }
        }
        .padding(.top, 8)
    }

    private func detail(_ ref: SubtitleRef) -> String? {
        let language = ref.lang.map { MediaLanguage.displayName($0) }
        let origin: String? = if SubtitleSelection.embeddedIndex(ref) != nil {
            "In the stream"
        } else if model.onlineSubtitles.contains(ref) {
            "OpenSubtitles"
        } else {
            nil
        }
        let parts = [language == ref.label ? nil : language, origin].compactMap(\.self)
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    private func panelButton(_ title: String, image: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(title, systemImage: image)
                .font(.subheadline.weight(.semibold))
                .frame(maxWidth: .infinity)
                .padding(.vertical, 10)
                .background(.white.opacity(0.1), in: Capsule())
        }
        .buttonStyle(.plain)
    }
}

/// The delay stepper and two-tap sync.
struct PlayerSubtitleTiming: View {
    let model: PlayerModel

    var body: some View {
        VStack(spacing: 8) {
            PlayerSectionHeader(title: "Timing")
            HStack {
                Button { model.setSubtitleDelay(model.subtitleDelayMs - 100) } label: {
                    Image(systemName: "minus.circle.fill").font(.title2)
                }
                .accessibilityLabel("Earlier")
                Slider(
                    value: Binding(
                        get: { Double(model.subtitleDelayMs) / 1000 },
                        set: { model.setSubtitleDelay(Int64(($0 * 10).rounded() * 100)) }
                    ),
                    in: -10 ... 10
                )
                Button { model.setSubtitleDelay(model.subtitleDelayMs + 100) } label: {
                    Image(systemName: "plus.circle.fill").font(.title2)
                }
                .accessibilityLabel("Later")
            }
            .buttonStyle(.plain)
            HStack {
                Text(String(format: "%+.1f s", Double(model.subtitleDelayMs) / 1000))
                    .font(.subheadline.monospacedDigit().weight(.semibold))
                if abs(model.subtitleSkew - 1) > 0.0005 {
                    Text(String(format: "· %.3f×", model.subtitleSkew))
                        .font(.subheadline.monospacedDigit())
                        .foregroundStyle(.white.opacity(0.7))
                }
                Spacer()
                if model.subtitleDelayMs != 0 || model.subtitleSkew != 1 {
                    Button("Reset") { model.resetSync() }.font(.subheadline)
                }
            }
            HStack(spacing: 8) {
                syncButton("Voice heard", image: "waveform", mark: .voice)
                syncButton("Subtitle seen", image: "captions.bubble.fill", mark: .subtitle)
            }
            Text(hint)
                .font(.caption)
                .foregroundStyle(.white.opacity(0.6))
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private var hint: String {
        switch model.syncSession.waitingFor {
        case .voice: "Now tap Voice heard when the line is spoken."
        case .subtitle: "Now tap Subtitle seen when its subtitle appears."
        case nil: "Out of sync? Tap Voice heard when a line is spoken and Subtitle seen when it shows, in "
            + "either order. Do it again a few minutes later to fix drift too."
        }
    }

    private func syncButton(_ title: String, image: String, mark: SubtitleSyncSession.Mark) -> some View {
        let waiting = model.syncSession.waitingFor == mark
        return Button { model.markSync(mark) } label: {
            Label(title, systemImage: image)
                .font(.subheadline.weight(.semibold))
                .frame(maxWidth: .infinity)
                .padding(.vertical, 11)
                .background(.white.opacity(waiting ? 0.3 : 0.1), in: RoundedRectangle(cornerRadius: 12))
        }
        .buttonStyle(.plain)
        .accessibilityHint("Two-tap subtitle sync")
    }
}
