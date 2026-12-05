import Foundation

/// The add-ons' torrents Real-Debrid has cached, as the player lists them: a placeholder stream
/// (`yorin-realdebrid://<torrent key>`) labelled `Real-Debrid · <add-on>` that the player's offer path resolves to
/// Real-Debrid's direct link when it plays. Not P2P: no torrent gate, ranked with web and debrid streams. Mirrors
/// `TorBoxStreams` exactly, so the two debrid services behave the same everywhere they appear.
public enum RealDebridStreams {
    public static let scheme = "yorin-realdebrid"
    /// The debrid code the rows show ("RD ⚡").
    public static let debridCode = "RD"

    public static func label(addonName: String) -> String {
        "Real-Debrid · \(addonName)"
    }

    public static func placeholderURL(_ torrent: StremioTorrent) -> String {
        "\(scheme)://\(torrent.key)"
    }

    public static func isPlaceholder(_ url: String?) -> Bool {
        url?.hasPrefix("\(scheme)://") ?? false
    }

    /// The placeholder the player lists; nothing is asked of Real-Debrid until it plays.
    public static func stream(_ torrent: StremioTorrent) -> MediaStream {
        MediaStream(
            url: placeholderURL(torrent),
            quality: torrent.quality,
            label: label(addonName: torrent.addonName),
            container: torrent.container
        )
    }

    /// The rows' subtitle: "RD ⚡ · Release · 1.4 GB · MKV".
    public static func detailLine(_ torrent: StremioTorrent) -> String {
        "\(debridCode) ⚡ · \(torrent.detailLine)"
    }
}
