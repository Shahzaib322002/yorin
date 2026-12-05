import Foundation

/// What "Download from…" may offer: web streams (HTTP files and HLS) and debrid links (TorBox and Real-Debrid
/// placeholders, resolved to HTTPS when the download starts). Peer-to-peer torrents never download; MKV doesn't play
/// offline.
public enum DownloadSources {
    /// The debrid placeholder schemes (`TorBoxStreams.scheme`, `RealDebridStreams.scheme`); resolved before the
    /// download plans its files.
    public static func isDebridPlaceholder(_ url: String) -> Bool {
        TorBoxStreams.isPlaceholder(url) || RealDebridStreams.isPlaceholder(url)
    }

    /// A `magnet:` link or a torrent the player would stream peer to peer (`yorin-torrent://`).
    public static func isTorrent(_ url: String) -> Bool {
        let lower = url.lowercased()
        return lower.hasPrefix("magnet:") || lower.hasPrefix("yorin-torrent://")
    }

    public static func isDownloadable(_ stream: MediaStream) -> Bool {
        if isTorrent(stream.url) {
            return false
        }
        if isDebridPlaceholder(stream.url) {
            return stream.container != .mkv
        }
        return DownloadStreamChoice.isDownloadable(stream)
    }

    /// Why nothing can be downloaded, for the chooser and a failed download.
    public enum Unavailable: Equatable, Sendable {
        /// No add-on or source answered with a stream at all.
        case noStreams
        /// Only torrents (peer to peer), `count` of them.
        case onlyTorrents(Int)
        /// Streams exist but are all MKV or another format that can't be saved.
        case unsupported(Int)

        public var title: String {
            "No downloadable stream"
        }

        public var message: String {
            switch self {
            case .noStreams:
                "None of your sources or add-ons has a stream for this."
            case let .onlyTorrents(count):
                "Only torrent streams were found (\(count)). Torrents play peer to peer and can't be downloaded. "
                    + "Connect TorBox or Real-Debrid to download torrents they have cached, or add a web stream add-on."
            case let .unsupported(count):
                "The \(count == 1 ? "stream found is" : "\(count) streams found are") MKV or another format that "
                    + "can't be saved for offline playback."
            }
        }
    }

    /// nil when something can be downloaded; otherwise why not. `torrents` counts torrents an add-on returned apart
    /// from `streams` (Stremio keeps them separate).
    public static func unavailable(_ streams: [MediaStream], torrents: Int = 0) -> Unavailable? {
        if streams.contains(where: isDownloadable) {
            return nil
        }
        let torrentCount = torrents + streams.count(where: { isTorrent($0.url) })
        let others = streams.count - streams.count(where: { isTorrent($0.url) })
        if others > 0 {
            return .unsupported(others)
        }
        return torrentCount > 0 ? .onlyTorrents(torrentCount) : .noStreams
    }

    /// The downloadable streams with the remembered source's first (its label, or the add-on behind a TorBox or
    /// Real-Debrid label), otherwise in the given order.
    public static func preferring(_ remembered: String?, _ streams: [MediaStream]) -> [MediaStream] {
        let usable = streams.filter(isDownloadable)
        guard let remembered, !remembered.isEmpty else { return usable }
        let key = sourceKey(remembered)
        let first = usable.filter { $0.label.map(sourceKey) == key }
        return first + usable.filter { $0.label.map(sourceKey) != key }
    }

    /// The source a stream label names: the label itself, without "TorBox · " or "Real-Debrid · " so a debrid link
    /// and the add-on's own web stream count as one source.
    public static func sourceKey(_ label: String) -> String {
        var trimmed = label
        for prefix in [TorBoxStreams.label(addonName: ""), RealDebridStreams.label(addonName: "")] {
            if trimmed.hasPrefix(prefix) {
                trimmed = String(trimmed.dropFirst(prefix.count))
                break
            }
        }
        return trimmed.trimmingCharacters(in: .whitespaces).lowercased()
    }
}
