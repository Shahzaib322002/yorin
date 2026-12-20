import AVFoundation
import NovelCore
import SwiftUI

/// The small glass pill at the top while the book is read aloud: back and the chapter.
struct NovelReadAloudTopPill: View {
    let model: NovelReaderModel
    let onBack: () -> Void

    var body: some View {
        HStack(spacing: 2) {
            NovelBarButton(symbol: "chevron.backward", label: "Back", action: onBack)
            Text(model.chapterLine)
                .font(.footnote.weight(.semibold))
                .lineLimit(1)
                .padding(.trailing, 12)
        }
        .padding(.horizontal, 4)
        .background { ReaderGlass(shape: Capsule(), tint: 0.5).shadow(color: .black.opacity(0.4), radius: 12, y: 4) }
        .foregroundStyle(.white)
        .environment(\.colorScheme, .dark)
        .accessibilityElement(children: .contain)
    }
}

/// The read-aloud panel: the voice, how far the chapter is, speed, the previous and next sentence, play or pause and
/// the sleep timer. The page behind it follows the spoken sentence (the reader highlights it).
struct NovelReadAloudPanel: View {
    @Bindable var model: NovelReaderModel

    private var speaker: NovelSpeaker {
        model.speaker
    }

    /// The chosen voice's name; empty for the system voice.
    private var voiceName: String {
        let id = model.settings.ttsVoice
        return id.isEmpty ? "" : AVSpeechSynthesisVoice(identifier: id)?.name ?? ""
    }

    var body: some View {
        VStack(spacing: 10) {
            HStack {
                Label {
                    Text(voiceName.isEmpty ? "Reading aloud" : "Reading aloud \u{B7} \(voiceName)").lineLimit(1)
                } icon: {
                    Image(systemName: "speaker.wave.2").foregroundStyle(Color.novelsAccent)
                }
                .labelStyle(.titleAndIcon)
                Spacer(minLength: 8)
                Text(timeLine).monospacedDigit().lineLimit(1)
            }
            .font(.caption)
            .foregroundStyle(.white.opacity(0.72))
            ProgressView(value: min(1, max(0, model.progression)))
                .tint(Color.novelsAccent)
                .accessibilityLabel("Progress in the chapter")
                .accessibilityValue("\(Int(model.progression * 100)) percent")
            if let sentence = speaker.current?.text {
                Text(sentence)
                    .font(.footnote)
                    .foregroundStyle(.white.opacity(0.85))
                    .lineLimit(2)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .accessibilityHidden(true)
            } else if speaker.waitingForSentences {
                Text("Reading aloud…")
                    .font(.footnote)
                    .foregroundStyle(.white.opacity(0.72))
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            HStack {
                speedMenu
                Spacer(minLength: 0)
                HStack(spacing: 10) {
                    control("backward.end.fill", "Previous sentence") { speaker.skip(-1) }
                    Button { speaker.togglePause() } label: {
                        Image(systemName: speaker.state == .playing ? "pause.fill" : "play.fill")
                            .font(.system(size: 22, weight: .semibold))
                            .foregroundStyle(Color.novelsOnAccent)
                            .frame(width: 56, height: 56)
                            .background(Color.novelsAccent, in: Circle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(speaker.state == .playing ? "Pause reading aloud" : "Resume reading aloud")
                    control("forward.end.fill", "Next sentence") { speaker.skip(1) }
                }
                Spacer(minLength: 0)
                sleepMenu
            }
            Button { model.toggleReadAloud() } label: {
                Text("Stop reading aloud")
                    .font(.footnote.weight(.semibold))
                    .frame(maxWidth: .infinity, minHeight: 36)
                    .background(.white.opacity(0.1), in: Capsule())
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
        .readerBar()
        .padding(.horizontal, 10)
        .foregroundStyle(.white)
        .tint(Color.novelsAccent)
        .environment(\.colorScheme, .dark)
        .dynamicTypeSize(...DynamicTypeSize.accessibility2)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Read aloud")
    }

    private var timeLine: String {
        guard let minutesLeft = model.minutesLeft else { return "" }
        return NovelReadingMath.timeLeftLabel(minutes: Double(minutesLeft))
    }

    private func control(_ symbol: String, _ label: LocalizedStringKey, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 20))
                .frame(width: 44, height: 44)
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
    }

    private var speedMenu: some View {
        Menu {
            Picker("Speed", selection: $model.settings.ttsRate) {
                ForEach([0.75, 1.0, 1.25, 1.5, 1.75, 2.0], id: \.self) { rate in
                    Text(String(format: "%g×", rate)).tag(rate)
                }
            }
            Picker("Voice", selection: $model.settings.ttsVoice) {
                Text("System default").tag("")
                ForEach(NovelSpeaker.voices(), id: \.id) { voice in
                    Text("\(voice.name) (\(voice.language))").tag(voice.id)
                }
            }
        } label: {
            Text(String(format: "%g×", model.settings.ttsRate))
                .font(.footnote.weight(.semibold).monospacedDigit())
                .padding(.horizontal, 12)
                .frame(minWidth: 44, minHeight: 36)
                .background(.white.opacity(0.14), in: Capsule())
        }
        .accessibilityLabel("Speed and voice")
        .accessibilityValue(String(format: "%g times", model.settings.ttsRate))
    }

    private var sleepMenu: some View {
        Menu {
            Section("Sleep timer") {
                ForEach(NovelSleepTimer.choices, id: \.self) { option in
                    Button {
                        model.sleepTimer.set(model.sleepTimer.option == option ? nil : option)
                    } label: {
                        if model.sleepTimer.option == option {
                            Label(String(localized: NovelSleepTimer.title(option)), systemImage: "checkmark")
                        } else {
                            Text(NovelSleepTimer.title(option))
                        }
                    }
                }
                if model.sleepTimer.option != nil {
                    Button("Off", role: .destructive) { model.sleepTimer.set(nil) }
                }
            }
        } label: {
            Image(systemName: model.sleepTimer.option == nil ? "moon" : "moon.fill")
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(model.sleepTimer.option == nil ? Color.white : Color.novelsAccent)
                .frame(width: 40, height: 40)
                .background(.white.opacity(0.14), in: Circle())
        }
        .accessibilityLabel("Sleep timer")
    }
}
