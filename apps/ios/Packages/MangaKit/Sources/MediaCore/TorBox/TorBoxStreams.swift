import Foundation

/// The add-ons' torrents TorBox has cached, as the player lists them (`docs/TORBOX.md`, "Playing a TorBox stream"):
/// a placeholder stream (`yorin-torbox://<torrent key>`) labelled `TorBox · <add-on>` that the player's offer path
/// resolves to TorBox's HTTPS link when it plays. Not P2P: no torrent gate, ranked with web and debrid streams.
public enum TorBoxStreams {
    public static let scheme = "yorin-torbox"
    /// The debrid code the rows show ("TB ⚡").
    public static let debridCode = "TB"

    public static func label(addonName: String) -> String {
        "TorBox · \(addonName)"
    }

    public static func placeholderURL(_ torrent: StremioTorrent) -> String {
        "\(scheme)://\(torrent.key)"
    }

    public static func isPlaceholder(_ url: String?) -> Bool {
        url?.hasPrefix("\(scheme)://") ?? false
    }

    /// The placeholder the player lists; nothing is asked of TorBox until it plays.
    public static func stream(_ torrent: StremioTorrent) -> MediaStream {
        MediaStream(
            url: placeholderURL(torrent),
            quality: torrent.quality,
            label: label(addonName: torrent.addonName),
            container: torrent.container
        )
    }

    /// The rows' subtitle: "TB ⚡ · Release · 1.4 GB · MKV".
    public static func detailLine(_ torrent: StremioTorrent) -> String {
        "\(debridCode) ⚡ · \(torrent.detailLine)"
    }
}
