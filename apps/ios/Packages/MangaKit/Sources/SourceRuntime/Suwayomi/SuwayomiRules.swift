import CryptoKit
import Foundation

/// Suwayomi servers (`docs/SUWAYOMI.md`): the address, id and auth rules every platform shares. Checked against
/// `contracts/fixtures/suwayomi/expected.json`, the answer key desktop and Android test too.
public enum SuwayomiRules {
    /// `md5(key)` as a Tachiyomi source id: the first 8 bytes big-endian, sign bit cleared (the Stremio rule).
    public static func md5ID(_ key: String) -> Int64 {
        let digest = Insecure.MD5.hash(data: Data(key.utf8))
        let high = digest.prefix(8).reduce(UInt64(0)) { ($0 << 8) | UInt64($1) }
        return Int64(bitPattern: high & UInt64(Int64.max))
    }

    /// The server record's id: `md5("suwayomi/<url>/<user>")`.
    public static func serverID(url: String, user: String) -> Int64 {
        md5ID("suwayomi/\(url)/\(user)")
    }

    /// The Yorin source id of one of the server's sources: `md5("suwayomi/<serverId>/<remote source id>")`.
    public static func sourceID(serverID: Int64, remoteSourceID: String) -> Int64 {
        md5ID("suwayomi/\(serverID)/\(remoteSourceID)")
    }

    /// A typed server address as the base URL every request starts from: trimmed; no scheme → `http://` on a home
    /// network or a Tailscale address (localhost, private and 100.64/10 IPv4, `.local`, `.lan`) or on Suwayomi's
    /// default port 4567, else `https://`; http(s) only; scheme and host lower-cased; a `user:password@` part, the
    /// query and the fragment dropped; a pasted API or web-UI path (`/api/…`) cut off; no trailing slash. A base path
    /// (`/suwayomi`) is kept.
    public static func normalizeURL(_ input: String) -> String? {
        let raw = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !raw.isEmpty else { return nil }
        var scheme = ""
        var rest = Substring(raw)
        if let range = raw.range(of: "://") {
            scheme = raw[..<range.lowerBound].lowercased()
            rest = raw[range.upperBound...]
        }
        if let cut = rest.firstIndex(where: { $0 == "?" || $0 == "#" }) {
            rest = rest[..<cut]
        }
        var authority: String
        var path = ""
        if let slash = rest.firstIndex(of: "/") {
            authority = String(rest[..<slash])
            path = String(rest[slash...])
        } else {
            authority = String(rest)
        }
        authority = (authority.split(separator: "@", omittingEmptySubsequences: false).last.map(String.init) ?? "")
            .lowercased()
        guard !authority.isEmpty, !authority.contains(where: \.isWhitespace) else { return nil }
        switch scheme {
        case "": scheme = isPlainHTTP(authority) ? "http" : "https"
        case "http", "https": break
        default: return nil
        }
        if let api = path.range(of: "/api/") ?? (path.hasSuffix("/api") ? path.range(of: "/api") : nil) {
            path = String(path[..<api.lowerBound])
        }
        while path.hasSuffix("/") {
            path.removeLast()
        }
        return "\(scheme)://\(authority)\(path)"
    }

    /// `Authorization: Basic base64(user:password)` (UTF-8) for `AUTH_MODE=basic_auth`; nil without a user name.
    public static func authHeader(user: String, password: String) -> String? {
        guard !user.isEmpty else { return nil }
        return "Basic " + Data("\(user):\(password)".utf8).base64EncodedString()
    }

    /// The headers every request carries (GraphQL, covers and pages).
    public static func headers(user: String, password: String) -> [String: String] {
        authHeader(user: user, password: password).map { ["Authorization": $0] } ?? [:]
    }

    /// A server path (`/api/v1/manga/1/thumbnail?…`) as an absolute URL on `base`; absolute URLs stay as they are.
    public static func absolute(_ path: String?, base: String) -> String? {
        guard let path, !path.isEmpty else { return nil }
        if path.hasPrefix("http://") || path.hasPrefix("https://") {
            return path
        }
        return base + (path.hasPrefix("/") ? path : "/" + path)
    }

    static func isPlainHTTP(_ authority: String) -> Bool {
        var host = authority
        var port: String?
        if let colon = authority.lastIndex(of: ":"), !authority.hasPrefix("[") {
            host = String(authority[..<colon])
            port = String(authority[authority.index(after: colon)...])
        }
        if port == "4567" || host == "localhost" || host.hasSuffix(".local") || host.hasSuffix(".lan") {
            return true
        }
        let parts = host.split(separator: ".", omittingEmptySubsequences: false)
        let numbers = parts.compactMap { UInt8($0) }
        guard parts.count == 4, numbers.count == 4 else { return false }
        return numbers[0] == 10 || numbers[0] == 127 || (numbers[0] == 192 && numbers[1] == 168)
            || (numbers[0] == 172 && (16 ... 31).contains(numbers[1]))
            || (numbers[0] == 100 && (64 ... 127).contains(numbers[1]))
    }
}
