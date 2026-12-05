import AVFoundation
import Foundation
import Libmpv
import MediaCore
import UIKit

/// libmpv (MPVKit, LGPL build) behind `PlaybackEngine`: MKV, WebM and other containers AVPlayer can't open, and
/// ASS/SSA subtitles drawn by libass with their styling. Video goes to `MPVVideoView`'s Metal layer through
/// MoltenVK. Plain text subtitles are handed to the app's own overlay (`.legible`), so they look the same as with
/// AVPlayer; styled and picture subtitles are drawn by mpv.
@MainActor
final class MPVEngine: PlaybackEngine {
    var onEvent: ((PlaybackEngineEvent) -> Void)?
    let view = MPVVideoView()
    let mpv: MPVHandle
    private let wakeup = MPVWakeup()
    /// The fit mode last set, applied again when the view changes size.
    private var fit: VideoFit = .fit
    private var redraw: Task<Void, Never>?

    var player: AVPlayer? {
        nil
    }

    /// Per item.
    var tracks: [MPVTrack] = []
    /// External subtitle files added to the current item, by the track's URL.
    var externalTracks: [String: Int] = [:]
    /// The selected subtitle is drawn by mpv (styled, picture or external); otherwise its text goes to the overlay.
    var engineDrawsSubtitles = false
    var subtitleDelayMs: Int64 = 0
    var subtitleSkew: Double = 1
    private var awaitingStart = false
    private var entryID: Int64 = -1
    private var loaded = false
    private var restarted = false
    private var reportedReady = false
    private var reportedPlaying: Bool?
    private var reportedBuffering = false
    private var pendingStartMs: Int64 = 0
    private var desiredRate: Float = 1
    private nonisolated(unsafe) var timeTask: Task<Void, Never>?
    private var lastLog: String?
    private nonisolated(unsafe) var lifecycle: [NSObjectProtocol] = []

    /// nil when libmpv can't start (the hybrid engine then stays on AVPlayer).
    init?() {
        guard let raw = mpv_create() else { return nil }
        mpv = MPVHandle(raw: raw)
        configure()
        guard mpv_initialize(raw) >= 0 else {
            mpv_terminate_destroy(raw)
            return nil
        }
        for (name, format) in [
            ("pause", MPV_FORMAT_FLAG),
            ("paused-for-cache", MPV_FORMAT_FLAG),
            ("seeking", MPV_FORMAT_FLAG),
            ("track-list", MPV_FORMAT_NONE),
            ("sub-text", MPV_FORMAT_STRING),
        ] {
            mpv.observe(name, format)
        }
        mpv_request_log_messages(raw, "error")
        wakeup.engine = self
        mpv_set_wakeup_callback(raw, mpvWakeupCallback, Unmanaged.passUnretained(wakeup).toOpaque())
        observeLifecycle()
        view.onResize = { [weak self] _ in self?.viewResized() }
    }

    deinit {
        timeTask?.cancel()
        for observer in lifecycle {
            NotificationCenter.default.removeObserver(observer)
        }
        MPVDestroyer(raw: mpv.raw).destroy()
    }

    private func configure() {
        var layer = Int64(Int(bitPattern: Unmanaged.passUnretained(view.metalLayer).toOpaque()))
        mpv_set_option(mpv.raw, "wid", MPV_FORMAT_INT64, &layer)
        let options: [(String, String)] = [
            ("vo", "gpu-next"),
            ("gpu-api", "vulkan"),
            ("gpu-context", "moltenvk"),
            ("hwdec", "videotoolbox"),
            ("video-rotate", "no"),
            ("config", "no"),
            ("terminal", "no"),
            ("input-default-bindings", "no"),
            ("input-vo-keyboard", "no"),
            ("load-scripts", "no"),
            ("ytdl", "no"),
            ("idle", "yes"),
            ("keep-open", "no"),
            ("audio-display", "no"),
            ("sub-auto", "no"),
            ("subs-fallback", "yes"),
            ("embeddedfonts", "yes"),
            ("volume-max", "200"),
            ("network-timeout", "20"),
            ("cache", "yes"),
            ("demuxer-max-bytes", "96MiB"),
            ("demuxer-max-back-bytes", "32MiB"),
            ("hls-bitrate", "max"),
        ]
        for (name, value) in options {
            mpv.setOption(name, value)
        }
    }

    // MARK: PlaybackEngine

    var kind: PlaybackEngineKind {
        .mpv
    }

    var videoView: UIView? {
        view
    }

    var positionMs: Int64 {
        Self.ms(mpv.double("time-pos"))
    }

    var durationMs: Int64 {
        Self.ms(mpv.double("duration"))
    }

    var rate: Float {
        get { desiredRate }
        set {
            desiredRate = newValue
            mpv.set("speed", double: Double(newValue))
        }
    }

    func load(_ item: PlaybackItem, startMs: Int64) {
        resetItem()
        pendingStartMs = startMs
        applyHeaders(item)
        // A torrent's first bytes wait for the magnet and peers (the stream server holds the request up to 90 s).
        mpv.set("network-timeout", item.waitsForPeers ? "100" : "20")
        mpv.set("start", startMs > 0 ? String(format: "%.3f", Double(startMs) / 1000) : "0")
        mpv.set("pause", flag: true)
        mpv.set("sid", "no")
        mpv.set("aid", "auto")
        mpv.set("sub-visibility", flag: false)
        mpv.set("speed", double: Double(desiredRate))
        awaitingStart = true
        let target = item.url.isFileURL ? item.url.path : item.url.absoluteString
        let status = mpv.command(["loadfile", target, "replace"])
        if status < 0 {
            awaitingStart = false
            onEvent?(.failed(MPVHandle.message(status)))
        }
    }

    func play() {
        mpv.set("pause", flag: false)
    }

    func pause() {
        mpv.set("pause", flag: true)
    }

    func seek(toMs: Int64) {
        guard loaded else {
            pendingStartMs = toMs
            mpv.set("start", String(format: "%.3f", Double(max(0, toMs)) / 1000))
            return
        }
        mpv.command(["seek", String(format: "%.3f", Double(max(0, toMs)) / 1000), "absolute"])
    }

    func stop() {
        let wasLoaded = loaded || awaitingStart
        resetItem()
        if wasLoaded {
            mpv.command(["stop"])
        }
    }

    func setQuality(_ quality: PlayerQuality) {
        // Applies from the next load; mpv picks one HLS variant per file.
        mpv.set("hls-bitrate", quality.isAuto ? "max" : String(quality.bandwidth))
    }

    var supportsVolumeBoost: Bool {
        true
    }

    func setVolumeBoost(_ gain: Float) {
        mpv.set("volume", double: Double(min(max(gain, 1), 2)) * 100)
    }

    func setVideoFit(_ fit: VideoFit) {
        self.fit = fit
        switch fit {
        case .fit:
            mpv.set("panscan", double: 0)
            mpv.set("video-aspect-override", "no")
        case .fill:
            mpv.set("panscan", double: 1)
            mpv.set("video-aspect-override", "no")
        case .stretch:
            mpv.set("panscan", double: 0)
            mpv.set("video-aspect-override", String(format: "%.4f", view.aspect))
        }
    }

    /// A new size (rotation, full screen, back to portrait). mpv's MoltenVK context has no resize event: it reads the
    /// layer's drawable size only when the video output reconfigures, so until then it keeps drawing at the old size
    /// (a small picture in the corner of full screen, an offset one back in portrait). A tiny aspect change and back
    /// makes it reconfigure at the new size; then a paused video is drawn again (a panscan nudge and back).
    private func viewResized() {
        redraw?.cancel()
        let fit = fit
        if let aspect = mpv.double("video-params/aspect"), aspect > 0 {
            mpv.set("video-aspect-override", String(format: "%.6f", MPVResize.nudgedAspect(aspect)))
        }
        let panscan: Double = fit == .fill ? 1 : 0
        redraw = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(MPVResize.settleMs))
            guard let self, !Task.isCancelled else { return }
            // The real aspect (or Stretch's new one) again: a second reconfiguration, at the settled size.
            setVideoFit(fit)
            for nudge in [panscan == 1 ? 0.999 : 0.001, panscan] {
                guard !Task.isCancelled else { return }
                mpv.set("panscan", double: nudge)
                try? await Task.sleep(for: .milliseconds(60))
            }
        }
    }

    // MARK: Item state

    private func resetItem() {
        timeTask?.cancel()
        timeTask = nil
        awaitingStart = false
        loaded = false
        restarted = false
        reportedReady = false
        reportedPlaying = nil
        reportedBuffering = false
        tracks = []
        externalTracks = [:]
        engineDrawsSubtitles = false
        lastLog = nil
    }

    /// Headers for a direct load; a proxied URL gets them from the loopback proxy instead.
    private func applyHeaders(_ item: PlaybackItem) {
        mpv.set("http-header-fields", "")
        mpv.set("user-agent", "")
        mpv.set("referrer", "")
        guard !item.proxied, !item.url.isFileURL else { return }
        for (name, value) in item.headers {
            switch name.lowercased() {
            case "user-agent": mpv.set("user-agent", value)
            case "referer": mpv.set("referrer", value)
            default: mpv.command(["change-list", "http-header-fields", "append", "\(name): \(value)"])
            }
        }
    }

    // MARK: Events

    /// Everything libmpv queued since the last wakeup.
    func drainEvents() {
        while let event = mpv_wait_event(mpv.raw, 0)?.pointee, event.event_id != MPV_EVENT_NONE {
            handle(event)
        }
    }

    private func handle(_ event: mpv_event) {
        switch event.event_id {
        case MPV_EVENT_START_FILE:
            entryID = Self.payload(event, mpv_event_start_file.self)?.playlist_entry_id ?? entryID
            awaitingStart = false
        case MPV_EVENT_FILE_LOADED:
            fileLoaded()
        case MPV_EVENT_PLAYBACK_RESTART:
            restarted = true
            reportBuffering()
            reportPlaying()
        case MPV_EVENT_END_FILE:
            if let data = Self.payload(event, mpv_event_end_file.self) {
                endFile(data)
            }
        case MPV_EVENT_PROPERTY_CHANGE:
            if let data = Self.payload(event, mpv_event_property.self) {
                propertyChanged(String(cString: data.name))
            }
        case MPV_EVENT_LOG_MESSAGE:
            if let data = Self.payload(event, mpv_event_log_message.self) {
                lastLog = String(cString: data.text).trimmingCharacters(in: .whitespacesAndNewlines)
            }
        default:
            break
        }
    }

    private static func payload<T>(_ event: mpv_event, _: T.Type) -> T? {
        event.data?.assumingMemoryBound(to: T.self).pointee
    }

    private func fileLoaded() {
        loaded = true
        readTracks()
        if !reportedReady {
            reportedReady = true
            onEvent?(.ready(durationMs: durationMs))
        }
        onEvent?(.tracksChanged)
        startClock()
    }

    private func endFile(_ data: mpv_event_end_file) {
        // A replaced or stopped file ends after the next one was asked for: only the current entry counts.
        guard !awaitingStart, data.playlist_entry_id == entryID else { return }
        let wasLoaded = loaded
        loaded = false
        timeTask?.cancel()
        switch data.reason {
        case MPV_END_FILE_REASON_EOF:
            onEvent?(.ended)
        case MPV_END_FILE_REASON_ERROR:
            let reason = lastLog ?? MPVHandle.message(data.error)
            onEvent?(.failed(wasLoaded ? reason : "mpv could not open the stream: \(reason)"))
        default:
            break
        }
    }

    private func propertyChanged(_ name: String) {
        switch name {
        case "pause":
            reportPlaying()
            reportBuffering()
        case "paused-for-cache", "seeking":
            reportBuffering()
        case "track-list":
            guard loaded else { return }
            readTracks()
            onEvent?(.tracksChanged)
        case "sub-text":
            guard loaded, !engineDrawsSubtitles, mpv.string("sid") != "no" else { return }
            let text = mpv.string("sub-text") ?? ""
            let lines = text.isEmpty ? [] : text.components(separatedBy: "\n")
            onEvent?(.legible(lines: lines, atMs: positionMs))
        default:
            break
        }
    }

    private func reportPlaying() {
        guard restarted else { return }
        let playing = mpv.flag("pause") == false
        guard playing != reportedPlaying else { return }
        reportedPlaying = playing
        onEvent?(.playing(playing))
    }

    private func reportBuffering() {
        let buffering = PlayButtonLogic.mpvBuffering(
            loaded: loaded,
            paused: mpv.flag("pause") != false,
            pausedForCache: mpv.flag("paused-for-cache") == true,
            seeking: mpv.flag("seeking") == true,
            restarted: restarted
        )
        guard buffering != reportedBuffering else { return }
        reportedBuffering = buffering
        onEvent?(.buffering(buffering))
    }

    /// Position and buffer at 4 Hz, like AVPlayer's time observer.
    private func startClock() {
        timeTask?.cancel()
        timeTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(250))
                guard let self, !Task.isCancelled else { return }
                reportTime()
            }
        }
    }

    private func reportTime() {
        guard loaded else { return }
        let position = positionMs
        let cached = Self.ms(mpv.double("demuxer-cache-time"))
        onEvent?(.time(positionMs: position, bufferedMs: max(position, cached)))
    }

    static func ms(_ seconds: Double?) -> Int64 {
        guard let seconds, seconds.isFinite, seconds >= 0 else { return 0 }
        return Int64(seconds * 1000)
    }

    // MARK: Background

    /// No drawing in the background (Metal work there is refused and leaves a black frame); audio keeps going.
    private func observeLifecycle() {
        let center = NotificationCenter.default
        lifecycle.append(center.addObserver(
            forName: UIApplication.didEnterBackgroundNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { _ = self?.mpv.set("vid", "no") }
        })
        lifecycle.append(center.addObserver(
            forName: UIApplication.willEnterForegroundNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { _ = self?.mpv.set("vid", "auto") }
        })
    }
}

/// libmpv's wakeup callback (any thread): schedules a drain on the main actor.
private func mpvWakeupCallback(_ context: UnsafeMutableRawPointer?) {
    guard let context else { return }
    Unmanaged<MPVWakeup>.fromOpaque(context).takeUnretainedValue().wake()
}
