import CryptoKit
import Foundation

/// Source ids, local book urls and sync keys for Novels. The rules and cases are
/// `contracts/fixtures/novels/ids.json`; Android and desktop implement the same.
public enum NovelIDs {
    /// The first 8 bytes of `md5(key)` read big-endian, sign bit cleared (the Stremio rule).
    public static func sourceID(forKey key: String) -> Int64 {
        let digest = Insecure.MD5.hash(data: Data(key.utf8))
        let high = digest.prefix(8).reduce(UInt64(0)) { ($0 << 8) | UInt64($1) }
        return Int64(bitPattern: high & UInt64(Int64.max))
    }

    /// An LNReader plugin: `md5("lnreader|<pluginId>")`.
    public static func lnreaderSourceID(pluginID: String) -> Int64 {
        sourceID(forKey: "lnreader|\(pluginID)")
    }

    /// Books imported from a file: `md5("novel/local")`.
    public static let localSourceID = sourceID(forKey: "novel/local")

    /// Project Gutenberg: `md5("novel/gutenberg")`.
    public static let gutenbergSourceID = sourceID(forKey: "novel/gutenberg")
    /// A novel imported from an AniList/MAL list before it is matched to a source: `md5("novel/tracker")`.
    public static let trackerSourceID = sourceID(forKey: "novel/tracker")

    /// An OPDS server: `md5("opds/<serverURL>/<user>")`. `serverURL` as saved (trimmed, no trailing slash), `user`
    /// empty when anonymous.
    public static func opdsSourceID(serverURL: String, user: String = "") -> Int64 {
        sourceID(forKey: "opds/\(serverURL)/\(user)")
    }

    /// `sha256:<lowercase hex of the whole file>`: the url of a local book, equal on every device.
    public static func localBookURL(fileData: Data) -> String {
        "sha256:" + hex(SHA256.hash(data: fileData))
    }

    /// The account-sync key of a novel: `novel:<sourceId>:<url>`.
    public static func itemKey(sourceID: Int64, url: String) -> String {
        "novel:\(sourceID):\(url)"
    }

    /// Splits an item key on its first two colons only (the url may hold more).
    public static func parseItemKey(_ key: String) -> (sourceID: Int64, url: String)? {
        let parts = key.split(separator: ":", maxSplits: 2, omittingEmptySubsequences: false)
        guard parts.count == 3, parts[0] == "novel", let id = Int64(parts[1]) else { return nil }
        return (id, String(parts[2]))
    }

    /// The account-sync key of a chapter: `ch:<chapter url>`.
    public static func unitKey(chapterURL: String) -> String {
        "ch:\(chapterURL)"
    }

    static func hex(_ bytes: some Sequence<UInt8>) -> String {
        bytes.map { String(format: "%02x", $0) }.joined()
    }
}
