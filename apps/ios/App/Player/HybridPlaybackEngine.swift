import AVFoundation
import Foundation
import MediaCore
import UIKit

/// The player's engine: AVPlayer for what it plays well (HLS, MP4) and mpv for the rest (MKV, WebM, ASS/SSA
/// subtitles), per item, following Settings → Watching → Player engine. In Automatic, an item AVPlayer can't open
/// (for a reason other than the network) gets one more try on mpv before the model's failover moves on. The model
/// sees one engine; `.engineChanged` tells the player view which surface to show.
@MainActor
final class HybridPlaybackEngine: PlaybackEngine {
    var onEvent: ((PlaybackEngineEvent) -> Void)?
    let av: AVPlayerEngine
    private(set) var active: any PlaybackEngine
    var preference: @MainActor () -> PlayerEnginePreference = { PlayerEnginePreference.current }
    /// Remote items for mpv go through the loopback proxy: URLSession does the TLS checks and the headers.
    var proxy: (@Sendable (URL, [String: String]) async throws -> URL)? = { url, headers in
        try await LoopbackProxy.shared.url(for: url, headers: headers)
    }

    private var mpvEngine: MPVEngine?
    private var mpvUnavailable = false
    private var item: PlaybackItem?
    private var startMs: Int64 = 0
    private var readyReported = false
    private var generation = 0
    private var desiredRate: Float = 1
    private var boost: Float = 1
    /// Streams AVPlayer couldn't open this session: they go straight to mpv next time.
    private var needsMPV: Set<String> = []

    init(av: AVPlayerEngine = AVPlayerEngine()) {
        self.av = av
        active = av
        av.onEvent = { [weak self] event in self?.forward(event, from: .avPlayer) }
    }

    /// Created on first use; nil if libmpv can't start.
    var mpv: MPVEngine? {
        if mpvEngine == nil, !mpvUnavailable {
            mpvEngine = MPVEngine()
            mpvUnavailable = mpvEngine == nil
            mpvEngine?.onEvent = { [weak self] event in self?.forward(event, from: .mpv) }
        }
        return mpvEngine
    }

    // MARK: Routing

    func load(_ item: PlaybackItem, startMs: Int64) {
        self.item = item
        self.startMs = startMs
        readyReported = false
        let preference = preference()
        var kind = PlaybackEngineRouter.engine(for: item, preference: preference)
        if preference == .automatic, needsMPV.contains(Self.key(item)) {
            kind = .mpv
        }
        open(item, on: kind, startMs: startMs)
    }

    private func open(_ item: PlaybackItem, on kind: PlaybackEngineKind, startMs: Int64) {
        generation += 1
        guard kind == .mpv, let mpv else {
            activate(av)
            av.load(item, startMs: startMs)
            return
        }
        activate(mpv)
        // Loopback URLs (a torrent served by the engine) are already local: mpv opens them directly.
        let loopback = ["127.0.0.1", "localhost"].contains(item.url.host()?.lowercased() ?? "")
        let remote = !item.url.isFileURL && !loopback
            && ["http", "https"].contains(item.url.scheme?.lowercased() ?? "")
        guard remote, !item.proxied, let proxy else {
            mpv.load(item, startMs: startMs)
            return
        }
        let token = generation
        Task { [weak self] in
            let proxied = try? await proxy(item.url, item.headers)
            guard let self, token == generation else { return }
            var through = item
            if let proxied {
                through.url = proxied
                through.proxied = true
            }
            mpv.load(through, startMs: startMs)
        }
    }

    private func activate(_ engine: any PlaybackEngine) {
        guard engine !== active else { return }
        active.stop()
        active = engine
        engine.rate = desiredRate
        engine.setVolumeBoost(boost)
        onEvent?(.engineChanged(engine.kind))
    }

    private func forward(_ event: PlaybackEngineEvent, from kind: PlaybackEngineKind) {
        guard kind == active.kind else { return }
        switch event {
        case .ready:
            readyReported = true
        case .failed where kind == .avPlayer && !readyReported:
            if let item, PlaybackEngineRouter.fallsBackToMPV(
                preference: preference(),
                failedBeforeReady: true,
                networkError: av.lastFailureIsNetwork
            ), mpv != nil {
                needsMPV.insert(Self.key(item))
                open(item, on: .mpv, startMs: startMs)
                return
            }
        default:
            break
        }
        onEvent?(event)
    }

    private static func key(_ item: PlaybackItem) -> String {
        (item.originalURL ?? item.url).absoluteString
    }

    // MARK: PlaybackEngine, forwarded to the active engine

    var kind: PlaybackEngineKind {
        active.kind
    }

    var videoView: UIView? {
        active.videoView
    }

    /// Always AVPlayer's: the layer (and Picture in Picture) stays attached; it is empty while mpv plays.
    var player: AVPlayer? {
        av.player
    }

    var positionMs: Int64 {
        active.positionMs
    }

    var durationMs: Int64 {
        active.durationMs
    }

    var rate: Float {
        get { desiredRate }
        set {
            desiredRate = newValue
            active.rate = newValue
        }
    }

    func play() {
        active.play()
    }

    func pause() {
        active.pause()
    }

    func seek(toMs: Int64) {
        active.seek(toMs: toMs)
    }

    func stop() {
        generation += 1
        active.stop()
    }

    var audioOptions: [PlayerAudioOption] {
        active.audioOptions
    }

    var selectedAudioID: Int? {
        active.selectedAudioID
    }

    func selectAudio(_ id: Int) {
        active.selectAudio(id)
    }

    func setQuality(_ quality: PlayerQuality) {
        active.setQuality(quality)
    }

    var subtitleOptions: [PlayerAudioOption] {
        active.subtitleOptions
    }

    func selectSubtitleOption(_ id: Int?) {
        active.selectSubtitleOption(id)
    }

    var supportsVolumeBoost: Bool {
        active.supportsVolumeBoost
    }

    func setVolumeBoost(_ gain: Float) {
        boost = gain
        active.setVolumeBoost(gain)
    }

    func setVideoFit(_ fit: VideoFit) {
        active.setVideoFit(fit)
    }

    func rendersExternalSubtitle(_ ref: SubtitleRef) -> Bool {
        active.rendersExternalSubtitle(ref)
    }

    func showExternalSubtitle(file: URL, ref: SubtitleRef) {
        active.showExternalSubtitle(file: file, ref: ref)
    }

    func setSubtitleTiming(delayMs: Int64, skew: Double) {
        mpvEngine?.setSubtitleTiming(delayMs: delayMs, skew: skew)
    }
}
