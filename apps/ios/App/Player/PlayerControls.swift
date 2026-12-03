import AVKit
import SwiftUI

/// The player's chrome: one soft scrim top and bottom; a back button, two-line title and round icon buttons on
/// top; previous · play disc · next in the middle; the time, a "+10s" chip and the seek bar, then grouped icon
/// capsules at the bottom. Portrait (inline) keeps the essentials and a full screen button.
struct PlayerControls: View {
    let model: PlayerModel
    let pip: PlayerPiP
    let landscape: Bool
    var regularWidth = false
    let close: () -> Void

    var body: some View {
        ZStack {
            scrim.allowsHitTesting(false)
            VStack(spacing: 0) {
                topBar
                Spacer(minLength: 0)
                bottomBar
            }
            .padding(.horizontal, landscape ? 28 : 10)
            .padding(.top, landscape ? 16 : 6)
            .padding(.bottom, landscape ? 14 : 4)
            PlayerTransport(model: model, compact: !landscape)
        }
    }

    private var scrim: some View {
        VStack(spacing: 0) {
            LinearGradient(colors: [.black.opacity(0.7), .clear], startPoint: .top, endPoint: .bottom)
                .frame(height: landscape ? 150 : 70)
            Color.black.opacity(0.18)
            LinearGradient(colors: [.clear, .black.opacity(0.8)], startPoint: .top, endPoint: .bottom)
                .frame(height: landscape ? 190 : 80)
        }
    }

    // MARK: Top

    private var topBar: some View {
        HStack(spacing: 10) {
            PlayerIconButton(
                systemImage: landscape ? "chevron.backward" : "chevron.down",
                label: "Close",
                action: close
            )
            VStack(alignment: .leading, spacing: 1) {
                MarqueeText(text: TitleAliases.shared.display(model.session.title, kind: TitleAliases.kind(model.session.kind)), font: .subheadline.weight(.semibold))
                if model.session.showsEpisodes {
                    Text(model.episode.subtitle)
                        .font(.caption)
                        .foregroundStyle(.white.opacity(0.7))
                        .lineLimit(1)
                }
            }
            .foregroundStyle(.white)
            Spacer(minLength: 4)
            if let timer = model.sleepTimer {
                PlayerSleepBadge(timer: timer) { model.open(.sleepTimer) }
            }
            HStack(spacing: 4) {
                if pip.isPossible {
                    PlayerIconButton(systemImage: "pip.enter", label: "Picture in Picture", plain: true) {
                        pip.toggle()
                    }
                }
                AirPlayButton()
                    .frame(width: 38, height: 38)
                    .accessibilityLabel("AirPlay")
                if landscape {
                    PlayerIconButton(systemImage: "lock.open", label: "Lock controls", plain: true) {
                        model.toggleLock()
                    }
                }
                if regularWidth, landscape {
                    PlayerIconButton(
                        systemImage: "sidebar.right",
                        label: model.sidePanelVisible ? "Hide episodes" : "Show episodes",
                        plain: true
                    ) {
                        withAnimation(.snappy) { model.sidePanelVisible.toggle() }
                    }
                }
                PlayerIconButton(systemImage: "gearshape", label: "Player settings", plain: true) {
                    model.open(.settings)
                }
            }
            .padding(.horizontal, 4)
            .background { ReaderGlass(shape: Capsule(), tint: 0.3) }
        }
    }

    // MARK: Bottom

    private var bottomBar: some View {
        VStack(spacing: landscape ? 10 : 2) {
            HStack(spacing: 8) {
                PlayerTimeText(clock: model.clock)
                Spacer()
                PlayerStepChip(model: model)
                if !landscape {
                    PlayerIconButton(
                        systemImage: "arrow.up.left.and.arrow.down.right",
                        label: "Full screen",
                        plain: true
                    ) { PlayerOrientation.enterFullScreen() }
                        .accessibilityIdentifier("player.fullscreen")
                }
            }
            PlayerSeekBar(model: model)
            if landscape {
                actionRow
            }
        }
    }

    private var actionRow: some View {
        HStack(spacing: 10) {
            PlayerIconGroup {
                PlayerIconButton(systemImage: "gauge.with.needle", label: "Speed", plain: true) { model.open(.speed) }
                PlayerIconButton(systemImage: "captions.bubble", label: "Audio and subtitles", plain: true) {
                    model.open(.audioSubtitles)
                }
                .accessibilityIdentifier("player.tracks")
                PlayerIconButton(systemImage: "slider.horizontal.3", label: "Quality", plain: true) {
                    model.open(.quality)
                }
                PlayerIconButton(systemImage: "server.rack", label: "Sources", plain: true) { model.open(.sources) }
            }
            if model.rate != 1 {
                Text(PlayerFormat.rate(model.rate))
                    .font(.caption.weight(.bold).monospacedDigit())
                    .foregroundStyle(.white)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background { ReaderGlass(shape: Capsule(), tint: 0.3) }
            }
            Spacer(minLength: 8)
            PlayerIconGroup {
                if model.session.showsEpisodes {
                    PlayerIconButton(systemImage: "rectangle.stack", label: "Episodes", plain: true) {
                        model.open(.episodes)
                    }
                }
                PlayerIconButton(systemImage: model.fit.systemImage, label: model.fit.title, plain: true) {
                    model.cycleFit()
                }
                PlayerIconButton(
                    systemImage: "arrow.down.right.and.arrow.up.left",
                    label: "Exit full screen",
                    plain: true
                ) { PlayerOrientation.exitFullScreen() }
                    .accessibilityIdentifier("player.exitFullscreen")
                Menu {
                    Button("Sleep timer", systemImage: "moon.zzz") { model.open(.sleepTimer) }
                    Button("Subtitle style", systemImage: "textformat") { model.open(.subtitleStyle) }
                    Button("OpenSubtitles", systemImage: "magnifyingglass") { model.open(.onlineSubtitles) }
                    Button("Player settings", systemImage: "gearshape") { model.open(.settings) }
                } label: {
                    PlayerIconFace(systemImage: "ellipsis", plain: true)
                }
                .accessibilityLabel("More")
            }
        }
    }
}

/// A round icon button: on a glass disc, or plain inside a group capsule.
struct PlayerIconButton: View {
    let systemImage: String
    let label: String
    var plain = false
    let action: () -> Void

    var body: some View {
        Button {
            Haptics.play(.press)
            action()
        } label: {
            PlayerIconFace(systemImage: systemImage, plain: plain)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
        .accessibilityShowsLargeContentViewer { Label(label, systemImage: systemImage) }
    }
}

struct PlayerIconFace: View {
    let systemImage: String
    var plain = false

    var body: some View {
        Image(systemName: systemImage)
            .font(.system(size: 17, weight: .semibold))
            .foregroundStyle(.white)
            .frame(width: 40, height: 40)
            .background {
                if !plain {
                    ReaderGlass(shape: Circle(), tint: 0.3)
                }
            }
            .contentShape(.hoverEffect, Circle())
            .hoverEffect(.highlight)
    }
}

/// Icon buttons sharing one translucent capsule.
struct PlayerIconGroup<Content: View>: View {
    @ViewBuilder let content: () -> Content

    var body: some View {
        HStack(spacing: 2) { content() }
            .padding(.horizontal, 4)
            .background { ReaderGlass(shape: Capsule(), tint: 0.3) }
    }
}

/// "12:04 / 24:00" following the fast clock.
struct PlayerTimeText: View {
    let clock: PlayerClock

    var body: some View {
        let elapsed = PlayerGestureMath.time(clock.positionMs)
        let total = clock.durationMs > 0 ? PlayerGestureMath.time(clock.durationMs) : "--:--"
        HStack(spacing: 4) {
            Text(elapsed).foregroundStyle(.white)
            Text("/ \(total)").foregroundStyle(.white.opacity(0.6))
        }
        .font(.caption.monospacedDigit().weight(.semibold))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(elapsed) of \(total)")
    }
}

/// "+10s": jumps ahead by the double-tap step.
struct PlayerStepChip: View {
    let model: PlayerModel

    var body: some View {
        let step = model.settings.doubleTapStep
        Button {
            Haptics.play(.press)
            model.seek(byMs: Int64(step) * 1000)
        } label: {
            Label("+\(step)s", systemImage: "goforward")
                .labelStyle(.titleAndIcon)
                .font(.caption.weight(.bold).monospacedDigit())
                .foregroundStyle(.white)
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background { ReaderGlass(shape: Capsule(), tint: 0.3) }
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Forward \(step) seconds")
    }
}

/// The sleep timer's countdown in the top bar.
struct PlayerSleepBadge: View {
    let timer: SleepTimer
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            TimelineView(.periodic(from: .now, by: 1)) { context in
                Label(timer.label(at: context.date), systemImage: "moon.zzz.fill")
                    .font(.caption.weight(.semibold).monospacedDigit())
                    .foregroundStyle(.white)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 7)
                    .background { ReaderGlass(shape: Capsule(), tint: 0.3) }
            }
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Sleep timer")
    }
}

/// Previous · play/pause disc · next, with the buffering spinner in the disc.
struct PlayerTransport: View {
    let model: PlayerModel
    let compact: Bool

    var body: some View {
        HStack(spacing: compact ? 40 : 72) {
            if model.session.showsEpisodes {
                side("backward.end.fill", "Previous episode", enabled: model.previousEpisode != nil) {
                    model.playPrevious()
                }
            }
            playButton
            if model.session.showsEpisodes {
                side("forward.end.fill", "Next episode", enabled: model.nextEpisode != nil) { model.playNext() }
            }
        }
    }

    private var waiting: Bool {
        model.showsSpinner
    }

    private var playButton: some View {
        let size: CGFloat = compact ? 56 : 76
        return Button {
            model.togglePlay()
            Haptics.play(.toggle)
        } label: {
            ZStack {
                if waiting {
                    ProgressView().controlSize(.large).tint(.white)
                } else {
                    Image(systemName: playImage)
                        .font(.system(size: size * 0.4, weight: .bold))
                        .foregroundStyle(.white)
                        .contentTransition(.symbolEffect(.replace))
                }
            }
            .frame(width: size, height: size)
            .background { ReaderGlass(shape: Circle(), tint: 0.2) }
            .shadow(color: .black.opacity(0.35), radius: 12, y: 4)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(model.isPlaying ? "Pause" : "Play")
        .accessibilityIdentifier("player.play")
    }

    private var playImage: String {
        if model.phase == .ended {
            return "arrow.counterclockwise"
        }
        return model.isPlaying ? "pause.fill" : "play.fill"
    }

    private func side(_ image: String, _ label: String, enabled: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: image)
                .font(.system(size: compact ? 20 : 26, weight: .semibold))
                .foregroundStyle(.white.opacity(enabled ? 1 : 0.3))
                .frame(width: 52, height: 52)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
        .accessibilityLabel(label)
    }
}

/// Elapsed or remaining time, following the fast clock.
struct PlayerTimeLabel: View {
    let clock: PlayerClock
    let remaining: Bool

    var body: some View {
        let text = remaining
            ? (clock.durationMs > 0 ? "−" + PlayerGestureMath.time(clock.durationMs - clock.positionMs) : "--:--")
            : PlayerGestureMath.time(clock.positionMs)
        Text(text)
            .font(.caption.monospacedDigit().weight(.medium))
            .foregroundStyle(.white)
            .frame(minWidth: 44, alignment: remaining ? .trailing : .leading)
            .accessibilityLabel(remaining ? "Remaining \(text)" : "Elapsed \(text)")
    }
}

enum PlayerFormat {
    /// "1×", "1.25×", "0.5×".
    static func rate(_ rate: Float) -> String {
        let value = (Double(rate) * 100).rounded() / 100
        return value.formatted(.number.precision(.fractionLength(0 ... 2))) + "×"
    }
}

/// Full screen on a phone: landscape through the orientation lock (`requestGeometryUpdate`, so it works with the
/// rotation lock on). The lock lets go once the device is physically turned the same way, so rotating by hand
/// keeps working afterwards.
@MainActor
enum PlayerOrientation {
    private static var release: Task<Void, Never>?

    static func enterFullScreen() {
        OrientationLock.apply(.landscape)
        releaseWhen { $0.isLandscape }
    }

    static func exitFullScreen() {
        OrientationLock.apply(.portrait)
        releaseWhen { $0 == .portrait }
    }

    private static func releaseWhen(_ matches: @escaping @MainActor (UIDeviceOrientation) -> Bool) {
        release?.cancel()
        UIDevice.current.beginGeneratingDeviceOrientationNotifications()
        release = Task {
            // Up to a minute: the lock stays if the phone is never turned (rotation lock on).
            for _ in 0 ..< 120 {
                try? await Task.sleep(for: .milliseconds(500))
                guard !Task.isCancelled else { return }
                if matches(UIDevice.current.orientation) {
                    OrientationLock.restore()
                    return
                }
            }
        }
    }

    static func cancel() {
        release?.cancel()
        release = nil
    }
}
