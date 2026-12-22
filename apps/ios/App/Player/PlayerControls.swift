import AVKit
import MediaCore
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

    /// One full-frame gradient: dark at the top and bottom, the light dim in between, with no seams (separate top and
    /// bottom gradients that faded to clear around a dimmed middle showed a dark strip across the video).
    private var scrim: some View {
        GeometryReader { proxy in
            LinearGradient(
                stops: PlayerScrim.stops(height: proxy.size.height, landscape: landscape).map {
                    Gradient.Stop(color: .black.opacity($0.opacity), location: $0.location)
                },
                startPoint: .top,
                endPoint: .bottom
            )
        }
    }

    // MARK: Top

    /// In full screen the chevron goes back to the portrait watch page; there (and on an iPad in landscape) it closes.
    private var backExitsFullScreen: Bool {
        PlayerFullScreenPolicy.backExitsFullScreen(
            fullScreen: landscape,
            phone: UIDevice.current.userInterfaceIdiom == .phone,
            fillsWindow: model.fillsWindow
        )
    }

    private func back() {
        if backExitsFullScreen {
            PlayerOrientation.exitFullScreen(model)
        } else {
            close()
        }
    }

    private var topBar: some View {
        HStack(spacing: 10) {
            PlayerIconButton(
                systemImage: landscape ? "chevron.backward" : "chevron.down",
                label: backExitsFullScreen ? "Exit full screen" : "Close",
                action: back
            )
            .accessibilityIdentifier("player.back")
            VStack(alignment: .leading, spacing: 1) {
                MarqueeText(
                    text: TitleAliases.shared.display(model.session.title, kind: TitleAliases.kind(model.session.kind)),
                    font: .subheadline.weight(.semibold)
                )
                if model.session.showsEpisodes {
                    Text(model.episode.subtitle)
                        .font(.caption)
                        .foregroundStyle(.white.opacity(0.7))
                        .lineLimit(1)
                }
                if !model.showsSpinner, let source = model.playingFrom {
                    PlayingFromLabel(source: source)
                }
            }
            .foregroundStyle(.white)
            Spacer(minLength: 4)
            if model.isTorrentActive, let url = model.activeStream?.url {
                TorrentPlayerChip(url: url, compact: !landscape)
            }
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
                    ) { PlayerOrientation.enterFullScreen(model) }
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
                ) { PlayerOrientation.exitFullScreen(model) }
                    .accessibilityIdentifier("player.exitFullscreen")
                Menu {
                    Button("Sleep timer", systemImage: "moon.zzz") { model.open(.sleepTimer) }
                    Button("Subtitle style", systemImage: "textformat") { model.open(.subtitleStyle) }
                    Button("Online subtitles", systemImage: "magnifyingglass") { model.open(.onlineSubtitles) }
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

    static let hitSize: CGFloat = 44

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
            // A plain face has no fill, so without this only the 17 pt glyph took taps. 44 pt is the minimum target.
            .frame(width: Self.hitSize, height: Self.hitSize)
            .contentShape(Rectangle())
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
        .overlay(alignment: .top) {
            if waiting, let source = model.playingFrom {
                PlayingFromLabel(source: source, capsule: true)
                    .fixedSize()
                    .offset(y: -30)
            }
        }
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

/// The controls' scrim as gradient stops: 0.7 black at the top fading to a light 0.18 dim over 70 points (150 in
/// landscape), the dim through the middle, then down to 0.8 black over the bottom 80 (190). Each band meets the next
/// at the same opacity, so no strip shows.
enum PlayerScrim {
    static let middle = 0.18

    static func stops(height: CGFloat, landscape: Bool) -> [(opacity: Double, location: CGFloat)] {
        guard height > 0 else { return [(middle, 0), (middle, 1)] }
        let top = min((landscape ? 150 : 70) / height, 0.45)
        let bottom = max(1 - (landscape ? 190 : 80) / height, top)
        return [(0.7, 0), (middle, top), (middle, bottom), (0.8, 1)]
    }
}

/// Full screen: landscape through the orientation lock (`requestGeometryUpdate`, which iOS honours with the rotation
/// lock on), portrait again on the way out. The lock lets go once the device is physically turned the same way, so
/// rotating by hand keeps working afterwards. An iPad window that can't turn (Split View, Stage Manager) fills itself
/// with the video instead (`PlayerModel.fillsWindow`).
@MainActor
enum PlayerOrientation {
    private static var release: Task<Void, Never>?

    static func enterFullScreen(_ model: PlayerModel) {
        turn(to: PlayerFullScreenPolicy.target(enteringFullScreen: true), model: model)
    }

    /// Opens in full screen when Settings > Watching > Start in full screen is on (`PlayerFullScreenPolicy.opening`).
    static func openIfWanted(_ model: PlayerModel) {
        switch PlayerFullScreenPolicy.opening(
            startInFullScreen: model.settings.startInFullScreen,
            phone: UIDevice.current.userInterfaceIdiom != .pad,
            windowIsLandscape: OrientationLock.windowIsLandscape
        ) {
        case .watchPage: break
        case .rotate: enterFullScreen(model)
        case .fillWindow: model.fillsWindow = true
        }
    }

    static func exitFullScreen(_ model: PlayerModel) {
        if model.fillsWindow {
            Motion.animate(.snappy) { model.fillsWindow = false }
            return
        }
        turn(to: PlayerFullScreenPolicy.target(enteringFullScreen: false), model: model)
    }

    private static func turn(to target: PlayerFullScreenPolicy.Orientation, model: PlayerModel) {
        OrientationLock.force(target == .landscape ? .landscape : .portrait) { refused in
            guard target == .landscape, PlayerFullScreenPolicy.fillsWindow(
                rotationRefused: refused,
                windowIsLandscape: OrientationLock.windowIsLandscape
            ) else { return }
            OrientationLock.restore()
            Motion.animate(.snappy) { model.fillsWindow = true }
        }
        releaseWhen(target)
    }

    private static func releaseWhen(_ target: PlayerFullScreenPolicy.Orientation) {
        release?.cancel()
        UIDevice.current.beginGeneratingDeviceOrientationNotifications()
        release = Task {
            // Up to a minute: the lock stays if the phone is never turned (with the rotation lock on the device keeps
            // reporting portrait, so full screen stays).
            for _ in 0 ..< 120 {
                try? await Task.sleep(for: .milliseconds(500))
                guard !Task.isCancelled else { return }
                if PlayerFullScreenPolicy.releases(target: target, device: device) {
                    OrientationLock.restore()
                    return
                }
            }
        }
    }

    private static var device: PlayerFullScreenPolicy.Device {
        switch UIDevice.current.orientation {
        case .portrait: .portrait
        case .portraitUpsideDown: .portraitUpsideDown
        case .landscapeLeft, .landscapeRight: .landscape
        default: .flat
        }
    }

    static func cancel() {
        release?.cancel()
        release = nil
    }
}
