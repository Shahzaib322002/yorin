import AVFoundation
import MediaPlayer
import UIKit

/// The system around the player: the audio session, the idle timer, Now Playing and the remote commands (lock
/// screen, Control Center, headphones).
@MainActor
final class PlayerSystem {
    private weak var model: PlayerModel?
    private var commandTargets: [(MPRemoteCommand, Any)] = []
    private var notificationTokens: [NSObjectProtocol] = []
    /// Playing when a call or another app interrupted, so it resumes afterwards.
    private var resumeAfterInterruption = false

    init(model: PlayerModel) {
        self.model = model
    }

    func activate() {
        let session = AVAudioSession.sharedInstance()
        try? session.setCategory(.playback, mode: .moviePlayback, policy: .longFormVideo)
        try? session.setActive(true)
        registerCommands()
        observeSession()
    }

    /// Interruptions (calls, Siri, alarms) pause and resume when the system says so; unplugging headphones pauses,
    /// as the system players do.
    private func observeSession() {
        let center = NotificationCenter.default
        notificationTokens.append(center.addObserver(
            forName: AVAudioSession.interruptionNotification, object: nil, queue: .main
        ) { [weak self] note in
            let type = (note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt)
                .flatMap(AVAudioSession.InterruptionType.init(rawValue:))
            let options = (note.userInfo?[AVAudioSessionInterruptionOptionKey] as? UInt)
                .map(AVAudioSession.InterruptionOptions.init(rawValue:)) ?? []
            MainActor.assumeIsolated { self?.interrupted(type, shouldResume: options.contains(.shouldResume)) }
        })
        notificationTokens.append(center.addObserver(
            forName: AVAudioSession.routeChangeNotification, object: nil, queue: .main
        ) { [weak self] note in
            let reason = (note.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt)
                .flatMap(AVAudioSession.RouteChangeReason.init(rawValue:))
            MainActor.assumeIsolated {
                if reason == .oldDeviceUnavailable, self?.model?.isPlaying == true {
                    self?.model?.pause()
                }
            }
        })
    }

    private func interrupted(_ type: AVAudioSession.InterruptionType?, shouldResume: Bool) {
        guard let model else { return }
        switch type {
        case .began:
            resumeAfterInterruption = model.isPlaying
            model.persistProgress(force: true)
        case .ended:
            if shouldResume, resumeAfterInterruption {
                try? AVAudioSession.sharedInstance().setActive(true)
                model.play()
            }
            resumeAfterInterruption = false
        default:
            break
        }
    }

    func deactivate() {
        UIApplication.shared.isIdleTimerDisabled = false
        for (command, target) in commandTargets {
            command.removeTarget(target)
        }
        commandTargets = []
        for token in notificationTokens {
            NotificationCenter.default.removeObserver(token)
        }
        notificationTokens = []
        MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }

    /// The screen stays on only while playing.
    func playingChanged(_ playing: Bool) {
        UIApplication.shared.isIdleTimerDisabled = playing
        updateNowPlaying()
    }

    func updateNowPlaying() {
        guard let model else { return }
        var info: [String: Any] = [
            MPMediaItemPropertyTitle: model.episode.subtitle,
            MPMediaItemPropertyAlbumTitle: model.session.title,
            MPMediaItemPropertyArtist: model.session.title,
            MPMediaItemPropertyPlaybackDuration: Double(model.durationMs) / 1000,
            MPNowPlayingInfoPropertyElapsedPlaybackTime: Double(model.engine.positionMs) / 1000,
            MPNowPlayingInfoPropertyPlaybackRate: model.isPlaying ? Double(model.rate) : 0,
            MPNowPlayingInfoPropertyDefaultPlaybackRate: 1.0,
            MPNowPlayingInfoPropertyMediaType: MPNowPlayingInfoMediaType.video.rawValue,
        ]
        if model.durationMs <= 0 {
            info[MPNowPlayingInfoPropertyIsLiveStream] = true
        }
        MPNowPlayingInfoCenter.default().nowPlayingInfo = info
    }

    private func registerCommands() {
        let center = MPRemoteCommandCenter.shared()
        add(center.playCommand) { $0.play() }
        add(center.pauseCommand) { $0.pause() }
        add(center.togglePlayPauseCommand) { $0.togglePlay() }
        center.skipForwardCommand.preferredIntervals = [10]
        center.skipBackwardCommand.preferredIntervals = [10]
        add(center.skipForwardCommand) { $0.seek(byMs: 10000) }
        add(center.skipBackwardCommand) { $0.seek(byMs: -10000) }
        add(center.nextTrackCommand) { $0.playNext() }
        add(center.previousTrackCommand) { $0.playPrevious() }
        let target = center.changePlaybackPositionCommand.addTarget { [weak self] event in
            guard let event = event as? MPChangePlaybackPositionCommandEvent else { return .commandFailed }
            let ms = Int64(event.positionTime * 1000)
            MainActor.assumeIsolated { self?.model?.seek(toMs: ms) }
            return .success
        }
        commandTargets.append((center.changePlaybackPositionCommand, target))
    }

    private func add(_ command: MPRemoteCommand, _ action: @escaping @MainActor (PlayerModel) -> Void) {
        command.isEnabled = true
        let target = command.addTarget { [weak self] _ in
            MainActor.assumeIsolated {
                guard let model = self?.model else { return .noActionableNowPlayingItem }
                action(model)
                self?.updateNowPlaying()
                return .success
            }
        }
        commandTargets.append((command, target))
    }
}

/// System volume through a hidden `MPVolumeView` slider, the only supported way to set it. 0…1.
@MainActor
final class SystemVolume {
    let view: MPVolumeView = {
        let view = MPVolumeView(frame: CGRect(x: -2000, y: -2000, width: 1, height: 1))
        view.alpha = 0.01
        view.isUserInteractionEnabled = false
        return view
    }()

    private var slider: UISlider? {
        view.subviews.compactMap { $0 as? UISlider }.first
    }

    var value: Float {
        get { slider?.value ?? AVAudioSession.sharedInstance().outputVolume }
        set {
            slider?.setValue(min(max(newValue, 0), 1), animated: false)
            slider?.sendActions(for: .valueChanged)
        }
    }
}
