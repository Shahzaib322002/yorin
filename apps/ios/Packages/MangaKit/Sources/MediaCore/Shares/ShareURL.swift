import CryptoKit
import Foundation

/// Shared folders (`docs/MEDIA_SERVERS.md`, Part 2): WebDAV and SMB shares from a NAS or a PC. Every rule here is
/// checked against `contracts/fixtures/webdav/expected.json`, the answer key desktop and Android use too.
public enum ShareKind: String, Sendable, Codable, Hashable {
    case webdav
    case smb

    public var name: String {
        switch self {
        case .webdav: "WebDAV"
        case .smb: "SMB"
        }
    }
}

/// An SMB address split up: `smb://host[:port]/share[/path]`.
public struct SMBAddress: Sendable, Hashable {
    /// `smb://host[:port]/share[/path]` (no trailing slash).
    public var url: String
    /// `host` or `host:port`, lower-cased.
    public var host: String
    public var share: String
    /// The folder inside the share the user typed (`/` for its root).
    public var path: String

    public var hostName: String {
        ShareURL.hostOfAuthority(host)
    }

    public var port: Int? {
        host.split(separator: ":").last.flatMap { host.contains(":") ? Int($0) : nil }
    }
}

public enum ShareURL {
    /// `md5("<kind>/<url>/<user>")` as a Tachiyomi source id (first 8 bytes, big endian, sign bit cleared), the rule
    /// the Stremio and Jellyfin source ids follow.
    public static func sourceID(kind: ShareKind, url: String, user: String) -> Int64 {
        let digest = Insecure.MD5.hash(data: Data("\(kind.rawValue)/\(url)/\(user)".utf8))
        let high = digest.prefix(8).reduce(UInt64(0)) { ($0 << 8) | UInt64($1) }
        return Int64(bitPattern: high & UInt64(Int64.max))
    }

    /// A typed WebDAV address as the base URL every request starts from: trimmed; `dav(s)://` and `webdav(s)://`
    /// read as http(s); no scheme → `http://` on a home network (localhost, private IPv4, `.local`, `.lan`), else
    /// `https://`; http(s) only; scheme and host lower-cased; a `user:password@` part, the query and the fragment
    /// dropped; each path segment percent-encoded once; no trailing slash.
    public static func normalizeWebDAV(_ input: String) -> String? {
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
        case "": scheme = isHomeNetwork(authority) ? "http" : "https"
        case "http", "dav", "webdav": scheme = "http"
        case "https", "davs", "webdavs": scheme = "https"
        default: return nil
        }
        let encoded = path.split(separator: "/").map { "/" + encodeSegment(decodePercent(String($0))) }.joined()
        return "\(scheme)://\(authority)\(encoded)"
    }

    /// A typed SMB address: `smb://host/share/path`, `host/share`, or `\\host\share\path`; host lower-cased, a
    /// `user@` part dropped, no trailing slash. Nil without a share name or with another scheme.
    public static func normalizeSMB(_ input: String) -> SMBAddress? {
        var raw = input.trimmingCharacters(in: .whitespacesAndNewlines)
        if raw.hasPrefix("\\\\") {
            raw = String(raw.dropFirst(2)).replacingOccurrences(of: "\\", with: "/")
        } else if let range = raw.range(of: "://") {
            guard raw[..<range.lowerBound].lowercased() == "smb" else { return nil }
            raw = String(raw[range.upperBound...])
        }
        let parts = raw.split(separator: "/").map(String.init)
        guard parts.count >= 2 else { return nil }
        let host = (parts[0].split(separator: "@", omittingEmptySubsequences: false).last.map(String.init) ?? "")
            .lowercased()
        guard !host.isEmpty, !host.contains(where: \.isWhitespace) else { return nil }
        let share = parts[1]
        let rest = parts.dropFirst(2)
        let path = rest.isEmpty ? "/" : "/" + rest.joined(separator: "/")
        let url = "smb://\(host)/\(share)" + (rest.isEmpty ? "" : path)
        return SMBAddress(url: url, host: host, share: share, path: path)
    }

    static func isHomeNetwork(_ authority: String) -> Bool {
        let host = hostOfAuthority(authority)
        if host == "localhost" || host.hasSuffix(".local") || host.hasSuffix(".lan") {
            return true
        }
        let parts = host.split(separator: ".", omittingEmptySubsequences: false)
        let numbers = parts.compactMap { UInt8($0) }
        guard parts.count == 4, numbers.count == 4 else { return false }
        return numbers[0] == 10 || (numbers[0] == 192 && numbers[1] == 168) || numbers[0] == 127
            || (numbers[0] == 172 && (16 ... 31).contains(numbers[1]))
    }

    static func hostOfAuthority(_ authority: String) -> String {
        let authority = authority.split(separator: "@", omittingEmptySubsequences: false).last.map(String.init)
            ?? authority
        if let colon = authority.lastIndex(of: ":") {
            let port = authority[authority.index(after: colon)...]
            if port.allSatisfy(\.isASCIIDigit) {
                return String(authority[..<colon])
            }
        }
        return authority
    }

    /// The name a new share gets: its host, without a port.
    public static func shareName(_ url: String) -> String {
        let rest = url.range(of: "://").map { String(url[$0.upperBound...]) } ?? url
        let authority = rest.split(separator: "/", omittingEmptySubsequences: false).first.map(String.init) ?? ""
        return hostOfAuthority(authority)
    }

    /// `Basic base64(user:password)` (UTF-8), or nil for a share without an account.
    public static func basicAuth(user: String, password: String) -> String? {
        guard !user.isEmpty || !password.isEmpty else { return nil }
        return "Basic " + Data("\(user):\(password)".utf8).base64EncodedString()
    }

    /// The URL of a path inside a WebDAV share: each segment percent-encoded (everything but `A-Z a-z 0-9 - . _ ~`,
    /// as UTF-8); a folder ends with `/`.
    public static func fileURL(base: String, path: String, folder: Bool) -> String {
        let joined = path.split(separator: "/").map { encodeSegment(String($0)) }
        var url = base + "/" + joined.joined(separator: "/")
        if folder, !joined.isEmpty {
            url += "/"
        }
        return url
    }

    public static func encodeSegment(_ s: String) -> String {
        var out = ""
        for byte in Array(s.utf8) {
            let c = Character(UnicodeScalar(byte))
            if byte < 0x80, c.isASCIILetterOrDigit || c == "-" || c == "." || c == "_" || c == "~" {
                out.append(c)
            } else {
                out += String(format: "%%%02X", byte)
            }
        }
        return out
    }

    /// Decodes `%XX` escapes as UTF-8 (a `+` stays a `+`; a stray `%` stays as typed).
    public static func decodePercent(_ s: String) -> String {
        let bytes = Array(s.utf8)
        var out: [UInt8] = []
        out.reserveCapacity(bytes.count)
        var i = 0
        while i < bytes.count {
            if bytes[i] == UInt8(ascii: "%"), i + 2 < bytes.count,
               let high = hexValue(bytes[i + 1]), let low = hexValue(bytes[i + 2]) {
                out.append(high * 16 + low)
                i += 3
                continue
            }
            out.append(bytes[i])
            i += 1
        }
        return String(decoding: out, as: UTF8.self)
    }

    private static func hexValue(_ b: UInt8) -> UInt8? {
        switch b {
        case UInt8(ascii: "0") ... UInt8(ascii: "9"): b - UInt8(ascii: "0")
        case UInt8(ascii: "a") ... UInt8(ascii: "f"): b - UInt8(ascii: "a") + 10
        case UInt8(ascii: "A") ... UInt8(ascii: "F"): b - UInt8(ascii: "A") + 10
        default: nil
        }
    }
}

extension Character {
    var isASCIIDigit: Bool {
        ("0" ... "9").contains(self)
    }

    var isASCIILetterOrDigit: Bool {
        isASCIIDigit || ("a" ... "z").contains(self) || ("A" ... "Z").contains(self)
    }
}
