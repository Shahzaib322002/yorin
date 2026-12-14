import MediaCore
import SwiftUI

/// mpv's picture with the remote overlay: click = play or pause, left and right (and swipes) = 10 s, up = menus,
/// Menu = back. Shown for MKV and styled subtitles; AVPlayer streams use the system player instead.
struct TVMPVSurface: View {
    let model: TVPlayerModel
    @State private var controlsUntil = Date.now.addingTimeInterval(4)
    @State private var now = Date.now
    @FocusState private var focused: Bool
    @State private var menusShown = false

    private var showsControls: Bool {
        model.phase == .paused || menusShown || now < controlsUntil
    }

    var body: some View {
        ZStack {
            if let view = model.engine.videoView {
                EngineVideoSurface(view: view, fit: .fit, setFit: { model.engine.setVideoFit($0) })
            }
            Color.clear
                .contentShape(Rectangle())
                .focusable()
                .focused($focused)
                .onTapGesture { model.togglePlay(); poke() }
                .onPlayPauseCommand { model.togglePlay(); poke() }
                .onMoveCommand { direction in
                    switch direction {
                    case .left: model.seek(by: -10000); poke()
                    case .right: model.seek(by: 10000); poke()
                    case .up: menusShown = true; poke()
                    default: poke()
                    }
                }
            if showsControls {
                controls.transition(.opacity)
            }
        }
        .animation(.easeOut(duration: 0.2), value: showsControls)
        .task {
            focused = true
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(500))
                now = .now
            }
        }
    }

    private func poke() {
        controlsUntil = Date.now.addingTimeInterval(4)
        now = .now
    }

    private var controls: some View {
        VStack(spacing: 24) {
            Spacer()
            if menusShown {
                HStack(spacing: 24) {
                    Menu("Sources") {
                        ForEach(
                            Array(model.streams.filter(\.supported).prefix(40).enumerated()),
                            id: \.offset
                        ) { _, ranked in
                            Button([ranked.stream.label, ranked.stream.quality].compactMap(\.self)
                                .joined(separator: " · ")) {
                                    model.select(ranked.stream)
                                }
                        }
                    }
                    Menu("Subtitles") {
                        Button("Off") { model.selectExternal(nil); model.selectEmbedded(nil) }
                        ForEach(model.embeddedSubtitles) { option in
                            Button(option.name) { model.selectEmbedded(option.id) }
                        }
                        ForEach(model.externalSubtitles, id: \.url) { ref in
                            Button(ref.label) { model.selectExternal(ref) }
                        }
                    }
                    if model.audioOptions.count > 1 {
                        Menu("Audio") {
                            ForEach(model.audioOptions) { option in
                                Button(option.name) { model.selectAudio(option.id) }
                            }
                        }
                    }
                    Menu("Speed") {
                        ForEach([Float(0.5), 0.75, 1, 1.25, 1.5, 2], id: \.self) { value in
                            Button("\(value.formatted())×") { model.setRate(value) }
                        }
                    }
                    if model.proposesNext, model.nextEpisode != nil {
                        Button("Next episode") { model.playNextNow() }
                    }
                }
            }
            VStack(alignment: .leading, spacing: 14) {
                Text(model.session.title).font(TVTheme.Fonts.bodyMedium).foregroundStyle(.white)
                if model.session.showsEpisodes {
                    Text(model.episode.subtitle).font(TVTheme.Fonts.caption).foregroundStyle(.white.opacity(0.7))
                }
                ProgressView(value: Double(model.positionMs), total: Double(max(model.durationMs, 1)))
                    .tint(.white)
                HStack {
                    Text(Self.clock(model.positionMs))
                    Spacer()
                    Text(Self.clock(max(model.durationMs - model.positionMs, 0), minus: true))
                }
                .font(TVTheme.Fonts.caption).foregroundStyle(.white.opacity(0.7))
            }
            .padding(.horizontal, 120)
            .padding(.bottom, 80)
            .background(LinearGradient(colors: [.clear, .black.opacity(0.75)], startPoint: .top, endPoint: .bottom))
        }
    }

    static func clock(_ ms: Int64, minus: Bool = false) -> String {
        let total = Int(ms / 1000)
        let text = total >= 3600
            ? String(format: "%d:%02d:%02d", total / 3600, total % 3600 / 60, total % 60)
            : String(format: "%d:%02d", total / 60, total % 60)
        return minus ? "-" + text : text
    }
}
