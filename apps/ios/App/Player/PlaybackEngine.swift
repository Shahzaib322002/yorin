import AVFoundation
import Foundation
import MediaCore
import UIKit

/// What the engine is asked to open: the URL it should load (already pointed at the loopback proxy when the
/// stream needs headers) and the headers for a direct load.
struct PlaybackItem: Equatable, Sendable {
    var url: URL
    var headers: [String: String]
    var container: StreamContainer
    /// True when `url` points at the loopback proxy, which adds the headers itself.
    var proxied: Bool
    /// The stream lists ASS/SSA subtitles, which only mpv draws with their styling.
    var styledSubtitles = false
    /// The stream's own address before the proxy, for picking the engine by file type.
    var originalURL: URL?
    /// A torrent: the first bytes come only after the magnet resolves and peers are found.
    var waitsForPeers = false
}

/// An audio rendition of the current item.
struct PlayerAudioOption: Identifiable, Hashable, Sendable {
    var id: Int
    var name: String
    var language: String?
}

/// A quality the user can pick. `auto` lets the engine adapt.
struct PlayerQuality: Identifiable, Hashable, Sendable {
    var id: String
    var label: String
    var bandwidth: Int
    var height: Int?
    var width: Int?

    static let auto = PlayerQuality(id: "auto", label: "Auto", bandwidth: 0, height: nil, width: nil)

    var isAuto: Bool {
        id == Self.auto.id
    }

    /// One quality per height (the highest bandwidth wins), highest first, after Auto.
    static func options(from playlist: HLSMaster) -> [PlayerQuality] {
        var best: [String: HLSVariant] = [:]
        for variant in playlist.variants {
            let key = variant.qualityLabel
            if (best[key]?.bandwidth ?? -1) < variant.bandwidth {
                best[key] = variant
            }
        }
        let sorted = best.values.sorted { ($0.height ?? 0, $0.bandwidth) > ($1.height ?? 0, $1.bandwidth) }
        return [.auto] + sorted.map { variant in
            PlayerQuality(
                id: variant.qualityLabel,
                label: variant.qualityLabel,
                bandwidth: variant.bandwidth,
                height: variant.height,
                width: variant.width
            )
        }
    }
}

/// What the engine tells the model. Delivered on the main actor.
enum PlaybackEngineEvent: Equatable {
    /// The item can play; the duration is known (0 for live).
    case ready(durationMs: Int64)
    /// Playing or paused, as the engine sees it.
    case playing(Bool)
    case buffering(Bool)
    /// Periodic position (about 4 Hz) and how far it is buffered.
    case time(positionMs: Int64, bufferedMs: Int64)
    case ended
    case failed(String)
    /// Audio or subtitle renditions became known or changed.
    case tracksChanged
    /// Lines of the selected embedded subtitle rendition, on screen from `atMs` (empty clears them).
    case legible(lines: [String], atMs: Int64)
    /// The engine behind the video changed (AVPlayer or mpv): the surface swaps its view.
    case engineChanged(PlaybackEngineKind)
}

/// Which engine draws the video.
enum PlaybackEngineKind: String, Equatable, Sendable {
    case avPlayer
    case mpv
}

/// The player model's view of a playback engine. `AVPlayerEngine` is the live one; tests use a fake.
@MainActor
protocol PlaybackEngine: AnyObject {
    var onEvent: ((PlaybackEngineEvent) -> Void)? { get set }
    var positionMs: Int64 { get }
    var durationMs: Int64 { get }
    var rate: Float { get set }
    /// For the video surface and Picture in Picture; nil for engines without a layer.
    var player: AVPlayer? { get }

    /// Opens `item` and starts at `startMs` once it is ready.
    func load(_ item: PlaybackItem, startMs: Int64)
    func play()
    func pause()
    func seek(toMs: Int64)
    func stop()

    var audioOptions: [PlayerAudioOption] { get }
    var selectedAudioID: Int? { get }
    func selectAudio(_ id: Int)
    func setQuality(_ quality: PlayerQuality)

    /// Subtitle renditions inside the stream (HLS WebVTT), as `.legible` events once one is selected.
    var subtitleOptions: [PlayerAudioOption] { get }
    /// nil turns the embedded rendition off.
    func selectSubtitleOption(_ id: Int?)
    /// Whether the current item can play louder than 100% (file-based items; not HLS).
    var supportsVolumeBoost: Bool { get }
    /// 1 … 2.
    func setVolumeBoost(_ gain: Float)

    /// Which engine is drawing the video now.
    var kind: PlaybackEngineKind { get }
    /// The view an engine draws into itself (mpv); nil when the video is `player`'s layer.
    var videoView: UIView? { get }
    func setVideoFit(_ fit: VideoFit)
    func rendersExternalSubtitle(_ ref: SubtitleRef) -> Bool
    func showExternalSubtitle(file: URL, ref: SubtitleRef)
    func setSubtitleTiming(delayMs: Int64, skew: Double)
}

/// Engines without embedded subtitles, a volume boost or their own video view.
extension PlaybackEngine {
    var kind: PlaybackEngineKind {
        .avPlayer
    }

    var videoView: UIView? {
        nil
    }

    func setVideoFit(_: VideoFit) {}

    /// Whether the engine draws this external track itself (mpv with ASS/SSA: libass keeps the styling).
    func rendersExternalSubtitle(_: SubtitleRef) -> Bool {
        false
    }

    /// Hands a downloaded external subtitle file to the engine and shows it (see `rendersExternalSubtitle`).
    func showExternalSubtitle(file _: URL, ref _: SubtitleRef) {}

    /// Delay and speed for the subtitles the engine draws itself; the overlay applies them to its own cues.
    func setSubtitleTiming(delayMs _: Int64, skew _: Double) {}

    var subtitleOptions: [PlayerAudioOption] {
        []
    }

    func selectSubtitleOption(_: Int?) {}

    var supportsVolumeBoost: Bool {
        false
    }

    func setVolumeBoost(_: Float) {}
}
