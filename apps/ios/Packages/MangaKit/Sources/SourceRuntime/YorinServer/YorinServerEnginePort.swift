import Foundation

/// The CloudStream engine on this iPhone listens on a port per app (Yorin 46104, Yorin Friends 46105, Yorin Dev
/// 46106). Records saved before that change hold 46104, so they are moved to the running app's address.
public enum YorinServerEnginePort {
    public static let ports: ClosedRange<Int> = 46104 ... 46106

    /// `http://127.0.0.1:46104` or `http://localhost:46105`, with or without a path: an on-iPhone engine address,
    /// whichever app's it is. A LAN server on port 4610 is not.
    public static func isEngineLoopback(_ url: String) -> Bool {
        split(url) != nil
    }

    /// `url` moved to `current` (the running app's engine base), keeping any path, or nil when `url` isn't an
    /// engine address or already is `current`.
    public static func retarget(_ url: String, to current: String) -> String? {
        guard let rest = split(url) else { return nil }
        var base = current
        while base.hasSuffix("/") {
            base.removeLast()
        }
        let moved = base + rest
        return moved == url ? nil : moved
    }

    /// Managed add-on map after the server's id changed: keys `yorin-server://<old>/<name>` become `<new>`.
    public static func rekeyAddons(_ map: [String: String], from old: Int64, to new: Int64) -> [String: String] {
        let oldPrefix = "\(YorinServerRules.addonKeyScheme)\(old)/"
        let newPrefix = "\(YorinServerRules.addonKeyScheme)\(new)/"
        var out: [String: String] = [:]
        for (key, value) in map {
            out[key.hasPrefix(oldPrefix) ? newPrefix + key.dropFirst(oldPrefix.count) : key] = value
        }
        return out
    }

    /// The path after the authority when `url` is an engine address, else nil.
    private static func split(_ url: String) -> String? {
        guard let scheme = url.range(of: "://"), url[..<scheme.lowerBound].lowercased() == "http" else { return nil }
        let after = url[scheme.upperBound...]
        let end = after.firstIndex(where: { $0 == "/" || $0 == "?" || $0 == "#" }) ?? after.endIndex
        let authority = after[..<end].lowercased()
        let parts = authority.split(separator: ":", omittingEmptySubsequences: false)
        guard parts.count == 2, parts[0] == "127.0.0.1" || parts[0] == "localhost",
              let port = Int(parts[1]), ports.contains(port) else { return nil }
        return String(after[end...])
    }
}
