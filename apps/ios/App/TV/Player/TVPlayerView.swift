import AVKit
import MediaCore
import SwiftUI

/// The full-screen player: AVPlayerViewController for AVPlayer streams (the system transport bar with Sources,
/// Subtitles, Audio and Speed in it), the mpv surface with its own remote overlay for MKV and styled subtitles, our
/// subtitle layer, the states (opening, failed) and the next-episode card.
struct TVPlayerScreen: View {
    @State private var model: TVPlayerModel
    @Environment(\.dismiss) private var dismiss

    init(session: PlaybackSession) {
        _model = State(initialValue: TVPlayerModel(session: session))
    }

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            switch model.engineKind {
            case .avPlayer:
                TVAVPlayer(model: model).ignoresSafeArea()
            case .mpv:
                TVMPVSurface(model: model).ignoresSafeArea()
            }
            TVSubtitleLayer(model: model)
            TVPlayerStates(model: model)
            if let center = model.session.trackingToasts {
                TVTrackToasts(center: center)
            }
            if let seconds = model.countdown, let next = model.nextEpisode {
                TVNextEpisodeCard(
                    episode: next,
                    seconds: seconds,
                    countsDown: TVPlayerSettings.autoplayNext,
                    play: model.playNextNow,
                    cancel: model.cancelCountdown
                )
            }
        }
        .background(Color.black)
        .preferredColorScheme(.dark)
        .task {
            model.close = { dismiss() }
            await model.start()
        }
        .onDisappear {
            model.stop()
        }
        .onExitCommand { dismiss() }
    }
}

/// External and embedded subtitle lines in the system's caption look, above the transport bar while it is up.
private struct TVSubtitleLayer: View {
    let model: TVPlayerModel

    var body: some View {
        TimelineView(.periodic(from: .now, by: 0.15)) { _ in
            let lines = model.subtitleLines(atMs: model.engine.positionMs)
            VStack {
                Spacer()
                if !lines.isEmpty {
                    VStack(spacing: 4) {
                        ForEach(Array(lines.enumerated()), id: \.offset) { _, line in
                            Text(line)
                                .font(.system(size: 46, weight: .semibold))
                                .foregroundStyle(.white)
                                .multilineTextAlignment(.center)
                                .shadow(color: .black, radius: 4)
                                .padding(.horizontal, 20)
                                .padding(.vertical, 4)
                                .background(Color.black.opacity(0.35), in: RoundedRectangle(cornerRadius: 8))
                        }
                    }
                    .padding(.bottom, model.phase == .paused ? 260 : 90)
                    .padding(.horizontal, 160)
                }
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// Opening, failure and the failover notice.
private struct TVPlayerStates: View {
    let model: TVPlayerModel

    var body: some View {
        ZStack {
            switch model.phase {
            case .resolving, .loading:
                VStack(spacing: 24) {
                    ProgressView().scaleEffect(2)
                    Text(model
                        .phase == .resolving ? "Finding streams…" : "Opening \(model.activeStream?.label ?? "stream")…")
                        .font(TVTheme.Fonts.bodyMedium)
                        .foregroundStyle(TVTheme.text)
                    if let notice = model.notice {
                        Text(notice).font(TVTheme.Fonts.caption).foregroundStyle(TVTheme.secondary)
                    }
                }
                .padding(48)
                .background(Color.black.opacity(0.6), in: RoundedRectangle(cornerRadius: 24))
            case let .failed(message):
                VStack(spacing: 28) {
                    Image(systemName: "exclamationmark.triangle").font(.system(size: 72))
                        .foregroundStyle(TVTheme.secondary)
                    Text("Can't play this").font(TVTheme.Fonts.headline).foregroundStyle(TVTheme.text)
                    Text(message).font(TVTheme.Fonts.body).foregroundStyle(TVTheme.secondary)
                        .multilineTextAlignment(.center).frame(maxWidth: 900)
                    HStack(spacing: 32) {
                        Button("Try again") { Task { await model.play(episode: model.episode) } }
                        Button("Back") { model.close() }
                    }
                }
                .padding(64)
                .background(Color.black.opacity(0.85), in: RoundedRectangle(cornerRadius: 32))
            default:
                EmptyView()
            }
        }
    }
}

/// "Next episode in 10": Play now, or Cancel to close the player.
struct TVNextEpisodeCard: View {
    let episode: PlayerEpisode
    let seconds: Int
    var countsDown = true
    let play: () -> Void
    let cancel: () -> Void

    var body: some View {
        VStack {
            Spacer()
            HStack(spacing: 40) {
                VStack(alignment: .leading, spacing: 8) {
                    Text(countsDown ? "Next episode in \(seconds) s" : "Up next")
                        .font(TVTheme.Fonts.captionMedium).foregroundStyle(TVTheme.secondary)
                    Text(episode.subtitle)
                        .font(TVTheme.Fonts.headline).foregroundStyle(TVTheme.text).lineLimit(2)
                }
                Spacer(minLength: 40)
                Button(action: play) { Label("Play now", systemImage: "play.fill") }
                    .buttonStyle(TVPrimaryButtonStyle())
                Button("Cancel", action: cancel)
            }
            .padding(48)
            .frame(maxWidth: 1500)
            .background(TVTheme.surface.opacity(0.96), in: RoundedRectangle(cornerRadius: 32))
            .padding(.bottom, 300)
        }
    }
}

// MARK: - AVPlayerViewController

struct TVAVPlayer: UIViewControllerRepresentable {
    let model: TVPlayerModel

    func makeCoordinator() -> Coordinator {
        Coordinator(model: model)
    }

    func makeUIViewController(context: Context) -> AVPlayerViewController {
        let controller = AVPlayerViewController()
        controller.player = model.engine.player
        controller.delegate = context.coordinator
        controller.showsPlaybackControls = true
        controller.videoGravity = .resizeAspect
        // One subtitle control: ours (Off, embedded tracks and the external files the stream brings, which the system
        // can't show). An empty list of allowed languages leaves the system's own subtitle options out of the bar.
        controller.allowedSubtitleOptionLanguages = []
        return controller
    }

    func updateUIViewController(_ controller: AVPlayerViewController, context: Context) {
        _ = model.menuVersion
        if controller.player !== model.engine.player {
            controller.player = model.engine.player
        }
        controller.transportBarCustomMenuItems = context.coordinator.menus()
        context.coordinator.applyProposal(to: controller)
    }

    @MainActor
    final class Coordinator: NSObject, @MainActor AVPlayerViewControllerDelegate {
        let model: TVPlayerModel
        private var proposalFor: Int64?

        init(model: TVPlayerModel) {
            self.model = model
        }

        func menus() -> [UIMenuElement] {
            let sources = model.streams.filter(\.supported).prefix(40).map { ranked in
                UIAction(
                    title: [ranked.stream.label, ranked.stream.quality].compactMap(\.self).joined(separator: " · "),
                    state: ranked.stream == model.activeStream ? .on : .off
                ) { [model] _ in model.select(ranked.stream) }
            }
            var subtitles: [UIMenuElement] = [
                UIAction(
                    title: "Off",
                    state: model.selectedExternal == nil && model.selectedEmbedded == nil ? .on : .off
                ) {
                    [model] _ in
                    model.selectExternal(nil)
                    model.selectEmbedded(nil)
                },
            ]
            subtitles += model.embeddedSubtitles.map { option in
                UIAction(title: option.name, state: model.selectedEmbedded == option.id ? .on : .off) { [model] _ in
                    model.selectEmbedded(option.id)
                }
            }
            subtitles += model.externalSubtitles.map { ref in
                UIAction(title: ref.label, state: model.selectedExternal == ref ? .on : .off) { [model] _ in
                    model.selectExternal(ref)
                }
            }
            let audio = model.audioOptions.map { option in
                UIAction(title: option.name, state: model.selectedAudioID == option.id ? .on : .off) { [model] _ in
                    model.selectAudio(option.id)
                }
            }
            let speeds: [Float] = [0.5, 0.75, 1, 1.25, 1.5, 2]
            let speed = speeds.map { value in
                UIAction(title: "\(value.formatted())×", state: model.rate == value ? .on : .off) { [model] _ in
                    model.setRate(value)
                }
            }
            var items = [
                UIMenu(title: "Sources", image: UIImage(systemName: "rectangle.stack"), children: sources),
                UIMenu(title: "Subtitles", image: UIImage(systemName: "captions.bubble"), children: subtitles),
            ]
            if audio.count > 1 {
                items.append(UIMenu(title: "Audio", image: UIImage(systemName: "speaker.wave.2"), children: audio))
            }
            items.append(UIMenu(title: "Speed", image: UIImage(systemName: "speedometer"), children: speed))
            return items
        }

        /// The system "Next episode" proposal in the last 30 s of an episode that has one.
        func applyProposal(to controller: AVPlayerViewController) {
            guard let next = model.nextEpisode, model.durationMs > 60000,
                  let item = controller.player?.currentItem, proposalFor != model.episode.id else { return }
            proposalFor = model.episode.id
            let time = CMTime(value: model.durationMs - TVPlayerModel.proposalWindowMs, timescale: 1000)
            let proposal = AVContentProposal(
                contentTimeForTransition: time,
                title: "Next episode · \(next.subtitle)",
                previewImage: nil
            )
            item.nextContentProposal = proposal
        }

        func playerViewController(_: AVPlayerViewController, shouldPresent _: AVContentProposal) -> Bool {
            true
        }

        func playerViewController(_: AVPlayerViewController, didAccept _: AVContentProposal) {
            model.playNextNow()
        }

        func playerViewController(_: AVPlayerViewController, didReject _: AVContentProposal) {}
    }
}
