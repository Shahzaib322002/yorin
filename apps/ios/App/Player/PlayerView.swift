import AVFoundation
import MediaCore
import SwiftUI

/// The player: a portrait watch page (16:9 video on top, title and episodes below) that becomes full screen video
/// in landscape; on an iPad in landscape an episodes panel sits beside the video. Present it full screen with a
/// `PlaybackSession`:
///
///     .fullScreenCover(item: $session) { PlayerView(session: $0) }
struct PlayerView: View {
    @State private var model: PlayerModel
    @State private var hud = PlayerGestureHUD()
    @State private var pip = PlayerPiP()
    @State private var system: PlayerSystem?
    @State private var keyVolume = SystemVolume()
    @State private var detachedForBackground = false
    @State private var brightnessOnOpen: CGFloat?
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.horizontalSizeClass) private var sizeClass

    init(session: PlaybackSession) {
        _model = State(initialValue: PlayerModel(session: session, engine: HybridPlaybackEngine()))
    }

    /// For tests and previews with another engine.
    init(model: PlayerModel) {
        _model = State(initialValue: model)
    }

    var body: some View {
        GeometryReader { geometry in
            // Full screen: a landscape window, or one that couldn't turn filled with the video.
            let landscape = PlayerFullScreenPolicy.isFullScreen(
                width: geometry.size.width,
                height: geometry.size.height,
                forced: model.fillsWindow
            )
            let sidebar = landscape && sizeClass == .regular && geometry.size.width >= 900
            VStack(spacing: 0) {
                HStack(spacing: 0) {
                    video(landscape: landscape, regular: sidebar)
                        .frame(height: landscape ? geometry.size.height : geometry.size.width * 9 / 16)
                    if sidebar, model.sidePanelVisible {
                        PlayerSidebar(model: model)
                            .frame(width: min(380, geometry.size.width * 0.32))
                            .transition(.move(edge: .trailing))
                    }
                }
                .zIndex(1)
                if !landscape {
                    PlayerWatchPage(model: model)
                }
            }
            .background {
                if landscape {
                    Color.black.ignoresSafeArea()
                } else {
                    PlayerAmbientBackdrop(url: model.session.artworkURL)
                }
            }
            .statusBarHidden(landscape)
            .persistentSystemOverlays(landscape ? .hidden : .automatic)
            .sheet(item: portraitSheet(landscape: landscape)) { sheet in
                PlayerSheetContent(sheet: sheet, model: model)
                    .presentationDetents([.medium, .large])
                    .presentationDragIndicator(.visible)
                    .presentationBackground(.ultraThinMaterial)
                    .environment(\.colorScheme, .dark)
            }
            .sheet(item: Binding(get: { model.torrentConsent }, set: { _ in })) { _ in
                TorrentExplanationSheet {
                    model.answerTorrentConsent(true)
                } cancel: {
                    model.answerTorrentConsent(false)
                }
                .presentationDetents([.medium, .large])
                .interactiveDismissDisabled()
            }
        }
        .background { PlayerKeyboardShortcuts(model: model, volume: keyVolume) }
        .background { VolumeHost(volume: keyVolume).frame(width: 1, height: 1).opacity(0.01) }
        .environment(\.colorScheme, .dark)
        .onAppear(perform: appear)
        .onDisappear(perform: disappear)
        .onChange(of: model.isPlaying) { _, playing in system?.playingChanged(playing) }
        .onChange(of: model.durationMs) { system?.updateNowPlaying() }
        .onChange(of: model.episode.id) { system?.updateNowPlaying() }
        .onChange(of: model.settings.autoPiP) { _, auto in pip.setAutomatic(auto) }
        .onChange(of: scenePhase) { _, phase in scenePhaseChanged(phase) }
        .onChange(of: model.closeRequested) { _, requested in
            if requested { close() }
        }
        .onGeometryChange(for: Bool.self) { $0.size.width > $0.size.height } action: { wide in
            // The window turned after all: real landscape takes over from filling a portrait window.
            if wide {
                model.fillsWindow = false
            }
        }
        .accessibilityIdentifier("player")
    }

    private func video(landscape: Bool, regular: Bool) -> some View {
        ZStack {
            Color.black
            // Pinch zoom scales the SwiftUI view, so the UIKit views keep an identity transform and follow every
            // size change (rotation, full screen) with their frames.
            PlayerVideoSurface(
                player: detachedForBackground ? nil : model.engine.player,
                fit: model.fit,
                pip: pip
            )
            .scaleEffect(model.zoom)
            .clipped()
            if model.engineKind == .mpv, let view = model.engine.videoView {
                EngineVideoSurface(view: view, fit: model.fit) { model.engine.setVideoFit($0) }
                    .scaleEffect(model.zoom)
                    .clipped()
            }
            SubtitleOverlay(model: model, landscape: landscape)
            PlayerGestureLayer(model: model, hud: hud)
            PlayerGestureHUDView(model: model, hud: hud)
            PlayerOverlays(model: model, landscape: landscape)
            if model.controlsVisible, !model.locked, !model.isDeadEnd {
                PlayerControls(model: model, pip: pip, landscape: landscape, regularWidth: regular, close: close)
                    .transition(.opacity)
            }
            if model.locked {
                PlayerLockOverlay(model: model, hud: hud)
            }
            if model.isDeadEnd {
                PlayerDeadEndCard(model: model, close: close)
            }
            if landscape, let sheet = model.activeSheet {
                PlayerSidePanel(sheet: sheet, model: model)
            }
        }
        .animation(.easeOut(duration: 0.2), value: model.controlsVisible)
        .animation(.easeOut(duration: 0.25), value: model.activeSheet)
        .ignoresSafeArea(edges: landscape ? .all : [])
    }

    private func portraitSheet(landscape: Bool) -> Binding<PlayerSheet?> {
        Binding(
            get: { landscape ? nil : model.activeSheet },
            set: { value in
                if value == nil, !landscape {
                    model.closeSheet()
                }
            }
        )
    }

    // MARK: Lifecycle

    private func appear() {
        let system = PlayerSystem(model: model)
        system.activate()
        self.system = system
        brightnessOnOpen = UIScreen.current?.brightness
        pip.setAutomatic(model.settings.autoPiP)
        PlayerOrientation.openIfWanted(model)
        pip.onRestore = { model.showControls() }
        pip.onStateChange = { active in
            model.persistProgress(force: true)
            if !active, scenePhase == .background {
                // PiP closed while in the background: keep the audio going without the layer.
                detachedForBackground = true
            }
        }
        Task {
            await model.start()
            #if DEBUG
                if let sheet = PlayerDebugLauncher.requestedSheet {
                    try? await Task.sleep(for: .seconds(1))
                    model.open(sheet)
                }
                // `-uitest-player-fullscreen <seconds>`: the full screen button's action after a delay, for
                // before/after screenshots.
                if let delay = PlayerDebugLauncher.fullScreenDelay {
                    try? await Task.sleep(for: .seconds(delay))
                    PlayerOrientation.enterFullScreen(model)
                    if let exit = PlayerDebugLauncher.exitFullScreenDelay {
                        try? await Task.sleep(for: .seconds(exit))
                        PlayerOrientation.exitFullScreen(model)
                        model.showControls()
                    }
                }
            #endif
        }
    }

    private func disappear() {
        model.close()
        system?.deactivate()
        PlayerOrientation.cancel()
        OrientationLock.restore()
        if let brightnessOnOpen {
            UIScreen.current?.brightness = brightnessOnOpen
        }
    }

    private func close() {
        model.close()
        dismiss()
    }

    /// Background: progress is written; with PiP the layer stays attached, without it the layer lets go of the
    /// player so audio keeps playing (AVPlayer pauses video-attached playback in the background).
    private func scenePhaseChanged(_ phase: ScenePhase) {
        switch phase {
        case .background:
            model.persistProgress(force: true)
            Task {
                try? await Task.sleep(for: .milliseconds(600))
                if !pip.isActive, scenePhase == .background {
                    detachedForBackground = true
                }
            }
        case .active:
            detachedForBackground = false
        default:
            break
        }
    }
}

/// The iPad's panel beside the video: up next and the episode list.
struct PlayerSidebar: View {
    let model: PlayerModel

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text("Episodes").font(.headline)
                Spacer()
                Button {
                    withAnimation(.snappy) { model.sidePanelVisible = false }
                } label: {
                    Image(systemName: "sidebar.right").font(.body.weight(.semibold))
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Hide episodes")
            }
            .padding(.horizontal, 16)
            .padding(.top, 18)
            .padding(.bottom, 6)
            ScrollView {
                PlayerEpisodesPanel(model: model, closesSheet: false)
                    .padding(.horizontal, 12)
                    .padding(.bottom, 20)
            }
        }
        .foregroundStyle(.white)
        .background { ReaderGlass(shape: Rectangle(), tint: 0.7).ignoresSafeArea() }
    }
}

/// Hardware keyboard: space play/pause, ←/→ seek by the double-tap step, ↑/↓ volume, F full screen (hides the iPad
/// panel and the controls), N next episode, S skip, C subtitles.
struct PlayerKeyboardShortcuts: View {
    let model: PlayerModel
    let volume: SystemVolume

    var body: some View {
        let step = Int64(model.settings.doubleTapStep) * 1000
        Group {
            key(.space) { model.togglePlay() }
            key(.leftArrow) { model.seek(byMs: -step) }
            key(.rightArrow) { model.seek(byMs: step) }
            key(.upArrow) { model.nudgeVolume(by: 0.1, system: volume) }
            key(.downArrow) { model.nudgeVolume(by: -0.1, system: volume) }
            key("f") {
                model.sidePanelVisible.toggle()
                model.toggleControls()
            }
            key("n") { model.keyNext() }
            key("s") { model.keySkip() }
            key("c") { model.toggleSubtitles() }
        }
        .frame(width: 0, height: 0)
        .opacity(0)
        .accessibilityHidden(true)
    }

    private func key(_ key: KeyEquivalent, action: @escaping () -> Void) -> some View {
        Button("", action: action).keyboardShortcut(key, modifiers: [])
    }
}

/// Hosts a `SystemVolume`'s hidden slider so the keyboard can set the volume.
private struct VolumeHost: UIViewRepresentable {
    let volume: SystemVolume

    func makeUIView(context _: Context) -> UIView {
        let host = UIView()
        host.addSubview(volume.view)
        return host
    }

    func updateUIView(_: UIView, context _: Context) {}
}

@MainActor
extension UIScreen {
    /// The screen of the foreground scene.
    static var current: UIScreen? {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        return (scenes.first { $0.activationState == .foregroundActive } ?? scenes.first)?.screen
    }
}
