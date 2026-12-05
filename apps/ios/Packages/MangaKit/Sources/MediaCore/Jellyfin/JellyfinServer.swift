import CryptoKit
import Foundation

/// Personal media servers (`docs/MEDIA_SERVERS.md`): Jellyfin, and Emby, which speaks nearly the same API. Every rule
/// here is checked against `contracts/fixtures/jellyfin/expected.json`, the answer key desktop and Android use too.
public enum JellyfinServerKind: String, Sendable, Codable, Hashable {
    case jellyfin
    case emby

    public var name: String {
        switch self {
        case .jellyfin: "Jellyfin"
        case .emby: "Emby"
        }
    }
}

/// What `GET /System/Info/Public` says about a server.
public struct JellyfinServerInfo: Sendable, Hashable {
    public var id: String
    public var name: String
    public var version: String?
    public var kind: JellyfinServerKind

    /// Nil when the answer isn't a Jellyfin or Emby server (no `Id`).
    public init?(json: [String: Any]) {
        guard let id = JellyfinJSON.text(json, "Id") else { return nil }
        self.id = id
        name = JellyfinJSON.text(json, "ServerName") ?? "Media server"
        version = JellyfinJSON.text(json, "Version")
        let product = JellyfinJSON.text(json, "ProductName") ?? ""
        kind = product.lowercased().contains("jellyfin") ? .jellyfin : .emby
    }
}

public enum JellyfinServer {
    /// `md5("jellyfin/<serverId>/<userId>")` as a Tachiyomi source id (first 8 bytes, big endian, sign bit cleared),
    /// the rule the Stremio source id follows. Emby servers use the same prefix.
    public static func sourceID(serverID: String, userID: String) -> Int64 {
        let digest = Insecure.MD5.hash(data: Data("jellyfin/\(serverID)/\(userID)".utf8))
        let high = digest.prefix(8).reduce(UInt64(0)) { ($0 << 8) | UInt64($1) }
        return Int64(bitPattern: high & UInt64(Int64.max))
    }

    /// A typed server address as the base URL every request starts from: trimmed; no scheme → `http://` on a home
    /// network (localhost, private IPv4, `.local`, `.lan`, port 8096), else `https://`; http(s) only; scheme and host
    /// lower-cased; query and fragment dropped; a pasted web-app URL cut at `/web`; no trailing slash.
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
        let authority: String
        var path: String
        if let slash = rest.firstIndex(of: "/") {
            authority = rest[..<slash].lowercased()
            path = String(rest[slash...])
        } else {
            authority = rest.lowercased()
            path = ""
        }
        guard !authority.isEmpty, !authority.contains(where: \.isWhitespace) else { return nil }
        if scheme.isEmpty {
            scheme = isHomeNetwork(authority) ? "http" : "https"
        }
        guard scheme == "http" || scheme == "https" else { return nil }
        if let web = path.range(of: "/web/") {
            path = String(path[..<web.lowerBound])
        } else if path.hasSuffix("/web") {
            path = String(path.dropLast(4))
        }
        while path.hasSuffix("/") {
            path.removeLast()
        }
        return "\(scheme)://\(authority)\(path)"
    }

    static func isHomeNetwork(_ authority: String) -> Bool {
        var host = authority
        var port: String?
        if let colon = authority.lastIndex(of: ":") {
            let candidate = authority[authority.index(after: colon)...]
            if candidate.allSatisfy(\.isNumber) {
                host = String(authority[..<colon])
                port = String(candidate)
            }
        }
        if port == "8096" || host == "localhost" || host.hasSuffix(".local") || host.hasSuffix(".lan") {
            return true
        }
        let parts = host.split(separator: ".", omittingEmptySubsequences: false)
        let numbers = parts.compactMap { UInt8($0) }
        guard parts.count == 4, numbers.count == 4 else { return false }
        switch (numbers[0], numbers[1]) {
        case (10, _), (127, _), (192, 168): return true
        case (172, 16 ... 31): return true
        default: return false
        }
    }
}

/// Who is asking. The device name is fixed per platform ("Yorin iOS"), so no device name leaves the phone.
public struct JellyfinClientInfo: Sendable, Hashable {
    public var client: String
    public var device: String
    public var deviceID: String
    public var version: String

    public init(client: String = "Yorin", device: String = "Yorin iOS", deviceID: String, version: String) {
        self.client = client
        self.device = device
        self.deviceID = deviceID
        self.version = version
    }

    private static func clean(_ value: String) -> String {
        String(value.filter { $0 != "\"" && $0 != "," })
    }

    var described: String {
        let c = Self.clean
        return "MediaBrowser Client=\"\(c(client))\", Device=\"\(c(device))\", DeviceId=\"\(c(deviceID))\", "
            + "Version=\"\(c(version))\""
    }

    /// The auth headers for requests and for the player: Jellyfin's `Authorization: MediaBrowser …, Token="…"`, or
    /// Emby's `X-Emby-Authorization` plus `X-Emby-Token`.
    public func headers(kind: JellyfinServerKind, token: String?) -> [String: String] {
        switch (kind, token) {
        case let (.jellyfin, token?): ["Authorization": "\(described), Token=\"\(Self.clean(token))\""]
        case (.jellyfin, nil): ["Authorization": described]
        case let (.emby, token?): ["X-Emby-Authorization": described, "X-Emby-Token": token]
        case (.emby, nil): ["X-Emby-Authorization": described]
        }
    }
}

/// Request paths, relative to the server's base URL.
public enum JellyfinPaths {
    public static let systemInfo = "/System/Info/Public"
    public static let authenticate = "/Users/AuthenticateByName"
    public static let logout = "/Sessions/Logout"
    public static let playing = "/Sessions/Playing"
    public static let progress = "/Sessions/Playing/Progress"
    public static let stopped = "/Sessions/Playing/Stopped"
    public static let pageSize = 60
    private static let types = "IncludeItemTypes=Movie,Series,Video"

    /// Percent-encodes a query value (unreserved characters stay; a space is `%20`).
    public static func encode(_ value: String) -> String {
        var out = ""
        for byte in value.utf8 {
            let c = Character(UnicodeScalar(byte))
            if byte < 128, c.isLetter || c.isNumber || "-_.~".contains(c) {
                out.append(c)
            } else {
                out += String(format: "%%%02X", byte)
            }
        }
        return out
    }

    public static func views(user: String) -> String {
        "/Users/\(user)/Views"
    }

    public static func library(user: String, parent: String, start: Int) -> String {
        "/Users/\(user)/Items?ParentId=\(parent)&\(types)&Recursive=true&SortBy=SortName&SortOrder=Ascending"
            + "&Fields=ProductionYear&StartIndex=\(start)&Limit=\(pageSize)"
    }

    public static func latest(user: String, parent: String) -> String {
        "/Users/\(user)/Items?ParentId=\(parent)&\(types)&Recursive=true&SortBy=DateCreated&SortOrder=Descending"
            + "&Fields=ProductionYear&StartIndex=0&Limit=20"
    }

    public static func resume(user: String) -> String {
        "/Users/\(user)/Items/Resume?MediaTypes=Video&Fields=ProductionYear&Limit=20"
    }

    public static func nextUp(user: String) -> String {
        "/Shows/NextUp?UserId=\(user)&Fields=ProductionYear&Limit=20"
    }

    public static func search(user: String, query: String) -> String {
        let term = encode(query.trimmingCharacters(in: .whitespacesAndNewlines))
        return "/Users/\(user)/Items?SearchTerm=\(term)&\(types)&Recursive=true&Fields=ProductionYear&Limit=40"
    }

    public static func item(user: String, id: String) -> String {
        "/Users/\(user)/Items/\(id)"
    }

    public static func episodes(user: String, series: String) -> String {
        "/Shows/\(series)/Episodes?UserId=\(user)&Fields=Overview,PremiereDate"
    }

    public static func playbackInfo(user: String, id: String) -> String {
        "/Items/\(id)/PlaybackInfo?UserId=\(user)"
    }

    public static func played(user: String, id: String) -> String {
        "/Users/\(user)/PlayedItems/\(id)"
    }

    public static func poster(base: String, id: String, tag: String) -> String {
        "\(base)/Items/\(id)/Images/Primary?tag=\(encode(tag))&maxHeight=600&quality=90"
    }

    public static func backdrop(base: String, id: String, tag: String) -> String {
        "\(base)/Items/\(id)/Images/Backdrop/0?tag=\(encode(tag))&maxWidth=1280&quality=85"
    }

    public static func still(base: String, id: String, tag: String) -> String {
        "\(base)/Items/\(id)/Images/Primary?tag=\(encode(tag))&maxWidth=640&quality=85"
    }

    /// The original file, as is (direct play).
    public static func stream(base: String, item: String, mediaSource: String, container: String) -> String {
        "\(base)/Videos/\(item)/stream.\(container)?static=true&mediaSourceId=\(mediaSource)"
    }

    /// An external text subtitle track, converted to WebVTT by the server.
    public static func subtitle(base: String, item: String, mediaSource: String, index: Int) -> String {
        "\(base)/Videos/\(item)/\(mediaSource)/Subtitles/\(index)/Stream.vtt"
    }
}
