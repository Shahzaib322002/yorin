import Foundation
import MediaCore

/// Settings → Watching → Player engine.
enum PlayerEnginePreference: Int, CaseIterable, Identifiable, Sendable {
    /// AVPlayer for HLS and MP4; mpv for MKV, WebM, styled subtitles and whatever AVPlayer can't open.
    case automatic = 0
    case avPlayer = 1
    case mpv = 2

    var id: Int {
        rawValue
    }

    var title: String {
        switch self {
        case .automatic: "Automatic"
        case .avPlayer: "Always AVPlayer"
        case .mpv: "Always mpv"
        }
    }

    /// Whether MKV streams count as playable (the ranker, the stream pickers and downloads).
    var supportsMKV: Bool {
        self != .avPlayer
    }

    static let key = "player_engine"

    /// The stored choice, readable anywhere (the ranker, downloads, the pickers).
    static var current: PlayerEnginePreference {
        PlayerEnginePreference(rawValue: UserDefaults.standard.integer(forKey: key)) ?? .automatic
    }
}

/// Which engine opens an item, and whether a failed AVPlayer load is worth another try on mpv.
enum PlaybackEngineRouter {
    /// File types AVPlayer never opens.
    static let mpvExtensions: Set<String> = ["mkv", "webm", "avi", "flv", "wmv", "ogv"]
    static let styledSubtitleFormats: Set<String> = ["ass", "ssa"]

    static func engine(for item: PlaybackItem, preference: PlayerEnginePreference) -> PlaybackEngineKind {
        switch preference {
        case .avPlayer: return .avPlayer
        case .mpv: return .mpv
        case .automatic: break
        }
        // mpv waits for a torrent's first bytes (its network timeout follows `waitsForPeers`).
        if item.container == .mkv || needsMPV(url: item.originalURL ?? item.url) || item.styledSubtitles
            || item.waitsForPeers {
            return .mpv
        }
        return .avPlayer
    }

    /// Automatic only: AVPlayer failed before the item was ready, for a reason other than the network.
    static func fallsBackToMPV(
        preference: PlayerEnginePreference,
        failedBeforeReady: Bool,
        networkError: Bool
    ) -> Bool {
        preference == .automatic && failedBeforeReady && !networkError
    }

    static func needsMPV(url: URL) -> Bool {
        mpvExtensions.contains(url.pathExtension.lowercased())
    }

    /// ASS/SSA by the source's format or the file name.
    static func isStyled(_ ref: SubtitleRef) -> Bool {
        if let format = ref.format?.lowercased(), styledSubtitleFormats.contains(format) {
            return true
        }
        let path = URL(string: ref.url)?.pathExtension.lowercased() ?? ""
        return styledSubtitleFormats.contains(path)
    }

    static func hasStyledSubtitles(_ stream: MediaStream) -> Bool {
        stream.subtitles.contains(where: isStyled)
    }
}
