import Foundation

/// Whether a torrent's video fits on the device, before anything starts: the engine downloads the whole file while it
/// streams, so it refuses one that doesn't fit with a margin to spare (the desktop's `yorin_torrent::cache::fits`,
/// `FREE_SPACE_MARGIN`). The stream picker and the player's failover ask this first, so a torrent that can't fit is
/// marked in the list and never started; the engine's own check stays for sizes the add-on didn't give.
public enum TorrentSpace {
    /// Room left after the video (`FREE_SPACE_MARGIN`, 1 GiB).
    public static let margin: Int64 = 1024 * 1024 * 1024

    /// The video's size: the add-on's `videoSize`, else the size in its text ("💾 18.24 GB", Seeder).
    public static func size(of torrent: StremioTorrent) -> Int64? {
        if let size = torrent.videoSize, size > 0 {
            return size
        }
        return torrent.detail.flatMap(sizeInText)
    }

    /// "💾 18.24 GB" (Seeder and its forks) → bytes.
    public static func sizeInText(_ text: String) -> Int64? {
        guard let regex = try? NSRegularExpression(pattern: #"💾\s*([\d.,]+\s*[KMGT]i?B)"#, options: .caseInsensitive),
              let match = regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
              let range = Range(match.range(at: 1), in: text) else { return nil }
        return NuvioStreams.sizeBytes(String(text[range]))
    }

    /// Fits with the margin to spare. An unknown size or free space never blocks (the engine checks again).
    public static func fits(_ size: Int64?, free: Int64?) -> Bool {
        guard let size, size > 0, let free else { return true }
        return size.addingReportingOverflow(margin).partialValue <= free
    }

    /// The picker's line on a row that doesn't fit: "Too big · needs 18.2 GB, 8.1 GB free".
    public static func tooBigLine(size: Int64, free: Int64) -> String {
        "Too big · needs \(gb(size)), \(gb(free)) free"
    }

    /// Why it can't play, worded as the engine's own error (`yorin_torrent::cache::no_space_message`).
    public static func message(size: Int64, free: Int64?) -> String {
        let freeText = free.map { ", \(gb($0)) free" } ?? ""
        return "Not enough free space for this video (\(gb(size))\(freeText)). Free up space or pick a smaller file."
    }

    /// Decimal gigabytes with one digit, as the engine writes them.
    static func gb(_ bytes: Int64) -> String {
        String(format: "%.1f GB", locale: Locale(identifier: "en_US_POSIX"), Double(bytes) / 1e9)
    }
}
