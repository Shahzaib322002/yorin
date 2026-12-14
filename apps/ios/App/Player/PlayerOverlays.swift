import MediaCore
import SwiftUI

/// What floats over the video regardless of the controls: the skip and next pills, the up-next card, the resume
/// pill and toasts.
struct PlayerOverlays: View {
    let model: PlayerModel
    let landscape: Bool

    var body: some View {
        ZStack {
            if let center = model.session.trackingToasts {
                VStack {
                    MediaTrackToastOverlay(center: center, topPadding: landscape ? 64 : 44)
                    Spacer()
                }
            }
            VStack {
                if let undo = model.skipUndo {
                    skipUndoToast(undo)
                        .padding(.top, landscape ? 70 : 50)
                        .transition(.move(edge: .top).combined(with: .opacity))
                } else if let toast = model.toast {
                    ReaderToast(message: toast)
                        .padding(.top, landscape ? 70 : 50)
                        .transition(.move(edge: .top).combined(with: .opacity))
                }
                Spacer()
            }
            VStack {
                Spacer()
                HStack(alignment: .bottom) {
                    if let resumed = model.resumedAtMs {
                        resumePill(resumed)
                    }
                    Spacer()
                    trailingPill
                }
                .padding(.horizontal, landscape ? 28 : 12)
                .padding(.bottom, bottomInset)
            }
            if let line = model.torrentLoadingLine {
                // Under the spinner while a torrent opens, with the controls shown or not.
                Text(line)
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(.white)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
                    .background(.black.opacity(0.45), in: Capsule())
                    .offset(y: landscape ? 64 : 72)
                    .padding(.horizontal, 24)
                    .accessibilityIdentifier("player.torrentLoading")
                    .allowsHitTesting(false)
            }
            if let prompt = model.cellularPrompt {
                PlayerCellularCard(model: model, prompt: prompt)
                    .transition(.scale(scale: 0.92).combined(with: .opacity))
            }
            if let seconds = model.upNextCountdown, let next = model.nextEpisode {
                PlayerUpNextCard(model: model, next: next, seconds: seconds)
                    .transition(.scale(scale: 0.92).combined(with: .opacity))
            }
        }
        .animation(.spring(duration: 0.3), value: model.skipPill)
        .animation(.spring(duration: 0.3), value: model.showNextPill)
        .animation(.spring(duration: 0.3), value: model.resumedAtMs)
        .animation(.spring(duration: 0.3), value: model.upNextCountdown == nil)
        .animation(.easeOut(duration: 0.2), value: model.toast)
        .animation(.spring(duration: 0.3), value: model.skipUndo)
    }

    /// "Skipped intro · Undo" after an automatic skip.
    private func skipUndoToast(_ undo: SkipUndo) -> some View {
        HStack(spacing: 12) {
            Label(undo.message, systemImage: "forward.fill")
                .foregroundStyle(.white)
            Button("Undo") { model.undoSkip() }
                .fontWeight(.bold)
                .foregroundStyle(.yellow)
                .accessibilityIdentifier("player.skip.undo")
        }
        .font(.subheadline)
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .background { ReaderGlass(shape: Capsule(), tint: 0.55) }
    }

    /// Above the bottom bar while it shows. In portrait the bar is the time row (44 pt, with the full screen button
    /// at its right end) over the seek bar, so the pill has to clear all of it or it covers the button.
    private var bottomInset: CGFloat {
        guard model.controlsVisible else { return landscape ? 28 : 12 }
        return landscape ? 120 : 88
    }

    @ViewBuilder private var trailingPill: some View {
        if let segment = model.skipPill {
            pill(SkipLogic.label(segment.type), image: "forward.fill") { model.skipCurrentSegment() }
                .accessibilityIdentifier("player.skip")
        } else if model.showNextPill, model.nextEpisode != nil {
            pill("Next episode", image: "forward.end.fill") { model.playUpNextNow() }
                .accessibilityIdentifier("player.next")
        }
    }

    private func resumePill(_ position: Int64) -> some View {
        HStack(spacing: 10) {
            Text("Resumed at \(PlayerGestureMath.time(position))")
                .foregroundStyle(.white.opacity(0.85))
            Button("Start over") { model.startOver() }
                .fontWeight(.semibold)
                .foregroundStyle(.white)
        }
        .font(.footnote)
        .padding(.horizontal, 14)
        .padding(.vertical, 9)
        .background { ReaderGlass(shape: Capsule(), tint: 0.5) }
        .transition(.move(edge: .leading).combined(with: .opacity))
        .accessibilityIdentifier("player.resumed")
    }

    private func pill(_ title: String, image: String, action: @escaping () -> Void) -> some View {
        Button {
            Haptics.play(.press)
            action()
        } label: {
            Label(title, systemImage: image)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.black)
                .padding(.horizontal, 16)
                .padding(.vertical, 10)
                .background(.white, in: Capsule())
                .shadow(color: .black.opacity(0.3), radius: 8, y: 2)
        }
        .buttonStyle(.plain)
        .transition(.move(edge: .trailing).combined(with: .opacity))
    }
}

/// "Up next in 5" with the next episode's still, Play now and Cancel.
struct PlayerUpNextCard: View {
    let model: PlayerModel
    let next: PlayerEpisode
    let seconds: Int

    var body: some View {
        HStack(spacing: 14) {
            PlayerEpisodeStill(episode: next, width: 150, artwork: model.session.artworkURL)
            VStack(alignment: .leading, spacing: 6) {
                Text("Up next in \(seconds)")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.white.opacity(0.7))
                    .contentTransition(.numericText(countsDown: true))
                Text(next.subtitle)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.white)
                    .lineLimit(2)
                HStack(spacing: 8) {
                    Button("Play now") { model.playUpNextNow() }
                        .buttonStyle(.borderedProminent)
                        .tint(.white)
                        .foregroundStyle(.black)
                        .accessibilityIdentifier("player.upnext.play")
                    Button("Cancel") { model.cancelUpNext() }
                        .buttonStyle(.bordered)
                        .tint(.white)
                        .accessibilityIdentifier("player.upnext.cancel")
                }
                .controlSize(.small)
            }
        }
        .padding(14)
        .frame(maxWidth: 420)
        .background { ReaderGlass(shape: RoundedRectangle(cornerRadius: 20, style: .continuous), tint: 0.55) }
        .animation(.default, value: seconds)
    }
}

/// When nothing would play: what happened, and the ways out.
struct PlayerDeadEndCard: View {
    let model: PlayerModel
    let close: () -> Void

    var body: some View {
        VStack(spacing: 12) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.system(size: 30))
                .foregroundStyle(.yellow)
            Text("Can't play this episode")
                .font(.headline)
            if case let .failed(message) = model.phase {
                Text(message)
                    .font(.footnote)
                    .foregroundStyle(.white.opacity(0.75))
                    .multilineTextAlignment(.center)
            }
            HStack(spacing: 10) {
                Button("Try again") { model.retry() }
                    .buttonStyle(.borderedProminent)
                    .tint(.white)
                    .foregroundStyle(.black)
                if model.streams.count > 1 {
                    Button("Choose another source") { model.open(.sources) }
                        .buttonStyle(.bordered)
                        .accessibilityIdentifier("player.deadend.sources")
                }
            }
            .tint(.white)
            HStack(spacing: 10) {
                if let stream = model.externalStreams.first {
                    PlayerExternalMenu(model: model, stream: stream) {
                        Label("Open in…", systemImage: "arrow.up.forward.app")
                    }
                    .buttonStyle(.bordered)
                }
                Button("Close", action: close)
                    .buttonStyle(.bordered)
            }
            .tint(.white)
        }
        .foregroundStyle(.white)
        .padding(22)
        .frame(maxWidth: 360)
        .background { ReaderGlass(shape: RoundedRectangle(cornerRadius: 22, style: .continuous), tint: 0.55) }
        .accessibilityIdentifier("player.deadend")
    }
}

/// While locked: nothing but an unlock button, shown for a moment after a tap.
struct PlayerLockOverlay: View {
    let model: PlayerModel
    let hud: PlayerGestureHUD

    var body: some View {
        ZStack {
            // Catches taps so they show the button instead of reaching the controls.
            Color.clear.contentShape(Rectangle()).onTapGesture { flashHint() }
            if hud.lockHint {
                Button {
                    model.toggleLock()
                    hud.lockHint = false
                    Haptics.play(.toggle)
                } label: {
                    Label("Unlock", systemImage: "lock.fill")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 18)
                        .padding(.vertical, 11)
                        .background { ReaderGlass(shape: Capsule(), tint: 0.5) }
                }
                .buttonStyle(.plain)
                .transition(.opacity)
            }
        }
        .animation(.easeOut(duration: 0.2), value: hud.lockHint)
    }

    private func flashHint() {
        hud.lockHint = true
        Task {
            try? await Task.sleep(for: .seconds(2.5))
            hud.lockHint = false
        }
    }
}

/// The double-tap ripple, the brightness/volume level, the scrub bubble and the 2× badge.
struct PlayerGestureHUDView: View {
    let model: PlayerModel
    let hud: PlayerGestureHUD

    var body: some View {
        ZStack {
            if let ripple = hud.ripple {
                rippleView(ripple)
            }
            if let level = hud.level {
                levelView(level)
            }
            if let target = hud.scrubTargetMs {
                scrubBubble(target)
            }
            if hud.boosted {
                VStack {
                    Label("2×", systemImage: "forward.fill")
                        .font(.footnote.weight(.bold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 6)
                        .background { ReaderGlass(shape: Capsule(), tint: 0.5) }
                        .padding(.top, 24)
                    Spacer()
                }
            }
        }
        .allowsHitTesting(false)
        .animation(.easeOut(duration: 0.15), value: hud.ripple)
        .animation(.easeOut(duration: 0.15), value: hud.level)
    }

    private func rippleView(_ ripple: PlayerGestureHUD.Ripple) -> some View {
        GeometryReader { geometry in
            let left = ripple.side == .left
            ZStack {
                Ellipse()
                    .fill(.white.opacity(0.12))
                    .frame(width: geometry.size.width * 0.7, height: geometry.size.height * 1.4)
                    .offset(x: left ? -geometry.size.width * 0.2 : geometry.size.width * 0.2)
                VStack(spacing: 4) {
                    Image(systemName: left ? "gobackward" : "goforward")
                        .font(.system(size: 26, weight: .semibold))
                        .symbolEffect(.bounce, value: ripple.id)
                    Text(PlayerGestureMath.seekLabel(ripple.seconds))
                        .font(.subheadline.monospacedDigit().weight(.bold))
                }
                .foregroundStyle(.white)
                .offset(x: left ? -geometry.size.width * 0.3 : geometry.size.width * 0.3)
            }
            .frame(width: geometry.size.width, height: geometry.size.height)
            .clipped()
        }
        .transition(.opacity)
    }

    private func levelView(_ level: PlayerGestureHUD.Level) -> some View {
        let (image, value): (String, Double) = switch level {
        case let .brightness(value): ("sun.max.fill", value)
        case let .volume(value): (value == 0 ? "speaker.slash.fill" : "speaker.wave.2.fill", value)
        }
        let boosted = value > 1.001
        return HStack(spacing: 10) {
            Image(systemName: boosted ? "speaker.wave.3.fill" : image).frame(width: 22)
            ZStack(alignment: .leading) {
                ProgressView(value: min(value, 1)).tint(.white)
                if boosted {
                    ProgressView(value: value - 1).tint(.orange)
                }
            }
            .frame(width: 120)
            Text("\(Int((value * 100).rounded()))%")
                .font(.caption.monospacedDigit().weight(.semibold))
                .frame(width: 38, alignment: .trailing)
        }
        .foregroundStyle(.white)
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .background { ReaderGlass(shape: Capsule(), tint: 0.5) }
    }

    private func scrubBubble(_ target: Int64) -> some View {
        let delta = target - model.positionMs
        let sign = delta < 0 ? "−" : "+"
        return VStack(spacing: 4) {
            PlayerEpisodeStill(episode: model.episode, width: 160, artwork: model.session.artworkURL)
            Text(PlayerGestureMath.time(target))
                .font(.title2.monospacedDigit().weight(.bold))
            Text("\(sign)\(PlayerGestureMath.time(abs(delta)))")
                .font(.caption.monospacedDigit())
                .foregroundStyle(.white.opacity(0.75))
        }
        .foregroundStyle(.white)
        .padding(.horizontal, 18)
        .padding(.vertical, 10)
        .background { ReaderGlass(shape: RoundedRectangle(cornerRadius: 16, style: .continuous), tint: 0.5) }
    }
}

/// "Stream on cellular?" before anything loads, per Settings → Watching.
struct PlayerCellularCard: View {
    let model: PlayerModel
    let prompt: CellularPrompt

    var body: some View {
        VStack(spacing: 10) {
            Image(systemName: "antenna.radiowaves.left.and.right")
                .font(.system(size: 28))
            Text("You're on cellular")
                .font(.headline)
            Text("Streaming \(prompt.episode.shortLabel) uses mobile data. Change this in Settings → Watching.")
                .font(.footnote)
                .foregroundStyle(.white.opacity(0.75))
                .multilineTextAlignment(.center)
            HStack(spacing: 10) {
                Button("Stream") { model.answerCellular(allow: true) }
                    .buttonStyle(.borderedProminent)
                    .tint(.white)
                    .foregroundStyle(.black)
                Button("Not now") { model.answerCellular(allow: false) }
                    .buttonStyle(.bordered)
                    .tint(.white)
            }
        }
        .foregroundStyle(.white)
        .padding(22)
        .frame(maxWidth: 360)
        .background { ReaderGlass(shape: RoundedRectangle(cornerRadius: 22, style: .continuous), tint: 0.55) }
        .accessibilityIdentifier("player.cellular")
    }
}
