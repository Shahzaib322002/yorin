import SwiftUI

/// The in-player settings: the same switches as Settings → Watching that matter mid-episode.
struct PlayerSettingsPanel: View {
    let model: PlayerModel
    @Bindable var settings: PlayerSettings

    var body: some View {
        VStack(spacing: 10) {
            PlayerChoiceRow(
                title: "Sleep timer",
                detail: model.sleepTimer.map { $0.label(at: Date()) } ?? "Off",
                selected: false
            ) { model.open(.sleepTimer) }
            PlayerSectionHeader(title: "Gestures")
            Picker("Double-tap seek", selection: $settings.doubleTapStep) {
                ForEach(PlayerSettings.doubleTapSteps, id: \.self) { Text("\($0) s").tag($0) }
            }
            .pickerStyle(.segmented)
            toggle("Volume boost up to 200%", $settings.volumeBoost)
            PlayerSectionHeader(title: "Playback")
            toggle("Autoplay next episode", $settings.autoplay)
            toggle("Skip filler on autoplay", $settings.skipFillerOnAutoplay)
            Picker("When an episode opens", selection: $settings.resume) {
                ForEach(ResumeBehavior.allCases) { Text($0.title).tag($0) }
            }
            .pickerStyle(.menu)
            .frame(maxWidth: .infinity, alignment: .leading)
            PlayerSectionHeader(title: "Skip")
            skipRow("Intro", $settings.skipIntro)
            skipRow("Outro", $settings.skipOutro)
            skipRow("Recap", $settings.skipRecap)
            PlayerSectionHeader(title: "Watched at")
            Picker("Watched at", selection: $settings.watchedThreshold) {
                ForEach(PlayerSettings.watchedThresholds, id: \.self) { Text("\(Int($0 * 100))%").tag($0) }
            }
            .pickerStyle(.segmented)
            if model.session.incognito {
                Label("Incognito: progress isn't saved", systemImage: "eyeglasses")
                    .font(.footnote)
                    .foregroundStyle(.white.opacity(0.7))
                    .padding(.top, 8)
            }
            Text("More in Settings → Watching.")
                .font(.caption)
                .foregroundStyle(.white.opacity(0.55))
                .padding(.top, 6)
        }
        .padding(.top, 8)
    }

    private func skipRow(_ title: String, _ value: Binding<SkipMode>) -> some View {
        HStack {
            Text(title)
            Spacer()
            Picker(title, selection: value) {
                ForEach(SkipMode.allCases) { Text($0.title).tag($0) }
            }
            .pickerStyle(.segmented)
            .frame(width: 210)
        }
    }

    private func toggle(_ title: String, _ value: Binding<Bool>) -> some View {
        Toggle(title, isOn: value)
            .padding(.vertical, 4)
    }
}
