import AVFoundation
import Foundation

/// AVPlayer behind `PlaybackEngine`: HLS and MP4, headers through the asset options (and the loopback proxy, which
/// the model picks), a 4 Hz time observer, buffering and failure reporting.
@MainActor
final class AVPlayerEngine: PlaybackEngine {
    var onEvent: ((PlaybackEngineEvent) -> Void)?
    let avPlayer = AVPlayer()
    var player: AVPlayer? {
        avPlayer
    }

    private(set) var audioOptions: [PlayerAudioOption] = []
    var audioGroup: AVMediaSelectionGroup?
    var subtitleOptions: [PlayerAudioOption] = []
    var legibleGroup: AVMediaSelectionGroup?
    /// Receives the selected embedded subtitle rendition's lines; native rendering is suppressed.
    lazy var legibleBridge = LegibleOutputBridge { [weak self] lines, time in
        self?.onEvent?(.legible(lines: lines, atMs: time))
    }

    let boostTap = AudioBoostTap()
    var supportsVolumeBoost = false
    private var timeObserver: Any?
    private var observations: [NSKeyValueObservation] = []
    private var endObserver: NSObjectProtocol?
    private var failObserver: NSObjectProtocol?
    private var pendingStartMs: Int64 = 0
    private var reportedReady = false
    private var desiredRate: Float = 1
    /// Why the last item failed, for the hybrid engine's "try mpv instead" check.
    private(set) var lastError: Error?

    /// The asset option AVFoundation reads request headers from. Not public API, but long-standing; the loopback
    /// proxy covers hosts where it is not enough.
    nonisolated static let headerFieldsKey = "AVURLAssetHTTPHeaderFieldsKey"

    init() {
        avPlayer.automaticallyWaitsToMinimizeStalling = true
        avPlayer.allowsExternalPlayback = true
        // Subtitles are ours: no rendition is picked behind our back (forced subtitles, the system language).
        avPlayer.appliesMediaSelectionCriteriaAutomatically = false
        let interval = CMTime(value: 1, timescale: 4)
        timeObserver = avPlayer.addPeriodicTimeObserver(forInterval: interval, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.reportTime() }
        }
        observations.append(avPlayer.observe(\.timeControlStatus, options: [.new]) { [weak self] _, _ in
            Task { @MainActor in self?.timeControlChanged() }
        })
    }

    var positionMs: Int64 {
        Self.ms(avPlayer.currentTime())
    }

    var durationMs: Int64 {
        guard let item = avPlayer.currentItem else { return 0 }
        return Self.ms(item.duration)
    }

    var rate: Float {
        get { desiredRate }
        set {
            desiredRate = newValue
            avPlayer.defaultRate = newValue
            if avPlayer.timeControlStatus != .paused {
                avPlayer.rate = newValue
            }
        }
    }

    func load(_ item: PlaybackItem, startMs: Int64) {
        clearItem()
        pendingStartMs = startMs
        reportedReady = false
        lastError = nil
        var options: [String: Any] = [:]
        if !item.proxied, !item.headers.isEmpty {
            options[Self.headerFieldsKey] = item.headers
            if let agent = item.headers.first(where: { $0.key.lowercased() == "user-agent" })?.value {
                options[AVURLAssetHTTPUserAgentKey] = agent
            }
        }
        let asset = AVURLAsset(url: item.url, options: options)
        let playerItem = AVPlayerItem(asset: asset)
        playerItem.preferredForwardBufferDuration = 30
        playerItem.add(legibleBridge.makeOutput())
        observe(playerItem)
        avPlayer.replaceCurrentItem(with: playerItem)
        Task { await loadSelectionGroups(asset) }
        if item.container != .hls {
            Task { await attachBoost(asset, item: playerItem) }
        }
    }

    func play() {
        avPlayer.playImmediately(atRate: desiredRate)
    }

    func pause() {
        avPlayer.pause()
    }

    func seek(toMs: Int64) {
        let time = CMTime(value: max(0, toMs), timescale: 1000)
        avPlayer.seek(to: time, toleranceBefore: .zero, toleranceAfter: CMTime(value: 500, timescale: 1000))
    }

    func stop() {
        avPlayer.pause()
        clearItem()
    }

    // MARK: - Observation

    private func observe(_ item: AVPlayerItem) {
        observations.append(item.observe(\.status, options: [.new]) { [weak self] item, _ in
            Task { @MainActor in self?.statusChanged(item) }
        })
        // Buffering comes from timeControlStatus alone: an empty buffer while paused (a seek, the background) is not
        // a wait, and nothing would clear it until playback resumed, leaving the spinner over a paused video.
        endObserver = NotificationCenter.default.addObserver(
            forName: AVPlayerItem.didPlayToEndTimeNotification, object: item, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.onEvent?(.ended) }
        }
        failObserver = NotificationCenter.default.addObserver(
            forName: AVPlayerItem.failedToPlayToEndTimeNotification, object: item, queue: .main
        ) { [weak self] note in
            let error = note.userInfo?[AVPlayerItemFailedToPlayToEndTimeErrorKey] as? Error
            let message = error?.localizedDescription ?? "Playback failed"
            MainActor.assumeIsolated {
                self?.lastError = error
                self?.onEvent?(.failed(message))
            }
        }
    }

    private func statusChanged(_ item: AVPlayerItem) {
        guard item === avPlayer.currentItem else { return }
        switch item.status {
        case .readyToPlay:
            guard !reportedReady else { return }
            reportedReady = true
            if pendingStartMs > 0 {
                seek(toMs: pendingStartMs)
            }
            onEvent?(.ready(durationMs: Self.ms(item.duration)))
        case .failed:
            lastError = item.error
            onEvent?(.failed(item.error?.localizedDescription ?? "The stream could not be opened"))
        default:
            break
        }
    }

    private func timeControlChanged() {
        switch avPlayer.timeControlStatus {
        case .playing:
            onEvent?(.buffering(false))
            onEvent?(.playing(true))
        case .paused:
            onEvent?(.buffering(false))
            onEvent?(.playing(false))
        case .waitingToPlayAtSpecifiedRate:
            // Only reached with a rate set (playback asked for). Waiting with nothing to wait for (no network) is
            // reported as buffering too.
            onEvent?(.buffering(avPlayer.rate > 0 || avPlayer.reasonForWaitingToPlay != nil))
        @unknown default:
            break
        }
    }

    private func reportTime() {
        guard let item = avPlayer.currentItem, reportedReady else { return }
        let position = positionMs
        let buffered = item.loadedTimeRanges.map(\.timeRangeValue)
            .first { CMTimeRangeContainsTime($0, time: avPlayer.currentTime()) }
            .map { Self.ms(CMTimeRangeGetEnd($0)) } ?? position
        onEvent?(.time(positionMs: position, bufferedMs: buffered))
    }

    private func clearItem() {
        observations.removeSubrange(1...)
        for observer in [endObserver, failObserver].compactMap(\.self) {
            NotificationCenter.default.removeObserver(observer)
        }
        endObserver = nil
        failObserver = nil
        audioGroup = nil
        audioOptions = []
        legibleGroup = nil
        subtitleOptions = []
        supportsVolumeBoost = false
        avPlayer.replaceCurrentItem(with: nil)
    }

    nonisolated static func ms(_ time: CMTime) -> Int64 {
        guard time.isValid, time.isNumeric, !time.isIndefinite else { return 0 }
        let seconds = CMTimeGetSeconds(time)
        return seconds.isFinite ? Int64(seconds * 1000) : 0
    }

    // MARK: - Tracks

    private func loadSelectionGroups(_ asset: AVURLAsset) async {
        let audible = try? await asset.loadMediaSelectionGroup(for: .audible)
        let legible = try? await asset.loadMediaSelectionGroup(for: .legible)
        guard let item = avPlayer.currentItem, asset === (item.asset as? AVURLAsset) else { return }
        if let audible {
            audioGroup = audible
            audioOptions = Self.options(audible.options)
        }
        if let legible {
            // Closed captions (CEA-608) come through the same output, but only WebVTT renditions are offered.
            let options = legible.options.filter { !$0.hasMediaCharacteristic(.containsOnlyForcedSubtitles) }
            legibleGroup = legible
            subtitleOptions = Self.options(options).map { option in
                var option = option
                option.id = legible.options.firstIndex(of: options[option.id]) ?? option.id
                return option
            }
            item.select(nil, in: legible)
        }
        onEvent?(.tracksChanged)
    }

    private static func options(_ options: [AVMediaSelectionOption]) -> [PlayerAudioOption] {
        options.enumerated().map { index, option in
            PlayerAudioOption(
                id: index,
                name: option.displayName,
                language: option.extendedLanguageTag ?? option.locale?.identifier
            )
        }
    }

    func selectSubtitleOption(_ id: Int?) {
        guard let group = legibleGroup, let item = avPlayer.currentItem else { return }
        if let id, group.options.indices.contains(id) {
            item.select(group.options[id], in: group)
        } else {
            item.select(nil, in: group)
        }
    }

    // MARK: - Volume boost

    /// The gain tap on file-based items; HLS ignores audio mixes, so it is never attached there.
    private func attachBoost(_ asset: AVURLAsset, item: AVPlayerItem) async {
        guard let tracks = try? await asset.loadTracks(withMediaType: .audio), !tracks.isEmpty,
              item === avPlayer.currentItem, let mix = boostTap.audioMix(for: tracks) else { return }
        item.audioMix = mix
        supportsVolumeBoost = true
    }

    func setVolumeBoost(_ gain: Float) {
        boostTap.gain = gain
    }

    var selectedAudioID: Int? {
        guard let group = audioGroup, let item = avPlayer.currentItem,
              let option = item.currentMediaSelection.selectedMediaOption(in: group)
        else { return nil }
        return group.options.firstIndex(of: option)
    }

    func selectAudio(_ id: Int) {
        guard let group = audioGroup, group.options.indices.contains(id) else { return }
        avPlayer.currentItem?.select(group.options[id], in: group)
        onEvent?(.tracksChanged)
    }

    /// Caps the variant AVPlayer may pick. Auto removes the cap.
    func setQuality(_ quality: PlayerQuality) {
        guard let item = avPlayer.currentItem else { return }
        if quality.isAuto {
            item.preferredPeakBitRate = 0
            item.preferredMaximumResolution = .zero
        } else {
            // A little headroom so the chosen variant itself passes the cap.
            item.preferredPeakBitRate = Double(quality.bandwidth) * 1.1
            if let width = quality.width, let height = quality.height {
                item.preferredMaximumResolution = CGSize(width: width, height: height)
            }
        }
    }
}

extension AVPlayerEngine {
    /// The last failure came from the network (or the HTTP status), not from the media: mpv wouldn't do better.
    var lastFailureIsNetwork: Bool {
        var error = lastError.map { $0 as NSError }
        while let current = error {
            if current.domain == NSURLErrorDomain {
                return true
            }
            // CoreMedia's HTTP status errors (403, 404, 410 …).
            if current.domain == "CoreMediaErrorDomain", [-12938, -12660, -12661, -12937].contains(current.code) {
                return true
            }
            error = current.userInfo[NSUnderlyingErrorKey] as? NSError
        }
        return false
    }
}
