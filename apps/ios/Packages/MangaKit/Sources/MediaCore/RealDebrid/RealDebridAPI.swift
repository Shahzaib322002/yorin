import Foundation

/// Real-Debrid's v1 API as Yorin uses it (https://api.real-debrid.com/, the desktop's debrid clients): request URLs
/// and bodies, parsing of every answer, the error kinds, the plan names. Checked against
/// `contracts/fixtures/realdebrid`.
///
/// The API key travels in the `Authorization: Bearer` header on every call; no endpoint takes it in the URL.
/// Real-Debrid disabled its global instant-availability endpoint, so cache discovery is limited to the user's own
/// downloaded-torrents list.
public enum RealDebridAPI {
    public static let base = "https://api.real-debrid.com/rest/1.0"

    /// 40 hex or 32 base32 characters → lower-case hex; anything else → nil.
    public static func normalizeHash(_ raw: String) -> String? {
        TorrentMagnet.normalizeInfoHash(raw)
    }

    public static var userURL: String {
        "\(base)/user"
    }

    /// Real-Debrid disabled `instantAvailability` for API clients. The supported fallback is the user's own
    /// torrent list; it can only identify torrents already present in that account, not the global RD cache.
    public static func torrentsURL(offset: Int = 0, limit: Int = 5000) -> String {
        "\(base)/torrents?limit=\(max(1, min(limit, 5000)))&offset=\(max(0, offset))"
    }

    /// Account list entries. RD normally returns a top-level array; accept common wrappers, singleton objects,
    /// keyed maps, and an empty-list response.
    private static func torrentList(_ body: Data) throws -> [[String: Any]] {
        // Some successful empty account-list responses (for example HTTP 204) have no JSON body at all.
        // `send` rejects non-2xx statuses before this parser is called, so an empty body means no rows.
        if body.isEmpty { return [] }
        guard let value = try? JSONSerialization.jsonObject(with: body, options: [.fragmentsAllowed]) else {
            throw RealDebridError.api("The /torrents response was not valid JSON (\(body.count) bytes).")
        }
        func rows(from object: [String: Any]) -> [[String: Any]]? {
            for key in ["data", "torrents", "items", "results"] {
                if let list = object[key] as? [Any] {
                    let entries = list.compactMap { $0 as? [String: Any] }
                    return entries.count == list.count ? entries : nil
                }
                if let nested = object[key] as? [String: Any] {
                    if nested["hash"] != nil || nested["id"] != nil { return [nested] }
                    if let entries = rows(from: nested) { return entries }
                    let entries = Array(nested.values).compactMap { $0 as? [String: Any] }
                    if entries.count == nested.count { return entries }
                }
                if object[key] is NSNull { return [] }
            }
            if object["hash"] != nil || object["id"] != nil { return [object] }
            if object.isEmpty { return [] }
            let entries = Array(object.values).compactMap { $0 as? [String: Any] }
            return entries.count == object.count ? entries : nil
        }
        if value is NSNull { return [] }
        if let list = value as? [Any] {
            let entries = list.compactMap { $0 as? [String: Any] }
            guard entries.count == list.count else {
                throw RealDebridError.api("The /torrents response was an array with non-object entries.")
            }
            return entries
        }
        if let object = value as? [String: Any], let entries = rows(from: object) { return entries }
        if let object = value as? [String: Any] {
            let known = object.keys.filter {
                ["data", "torrents", "items", "results", "total", "count", "error", "detail"].contains($0)
            }.sorted().joined(separator: ", ")
            throw RealDebridError.api(
                "The /torrents response was a JSON object with \(object.count) fields"
                    + (known.isEmpty ? "." : " (recognized keys: \(known)).")
            )
        }
        throw RealDebridError.api("The /torrents response was JSON, but not a list or object.")
    }

    /// Hashes of torrents already downloaded in this account; ignore incomplete, queued, errored, or malformed rows.
    public static func downloadedTorrentHashes(_ body: Data) throws -> Set<String> {
        Set(try torrentList(body).compactMap { item in
            guard (item["status"] as? String)?.lowercased() == "downloaded" else { return nil }
            return (item["hash"] as? String).flatMap(normalizeHash)
        })
    }

    /// The number of entries in a list page, used to know whether another offset is needed.
    public static func torrentListCount(_ body: Data) throws -> Int {
        try torrentList(body).count
    }

    public static var addMagnetURL: String {
        "\(base)/torrents/addMagnet"
    }

    public static func selectFilesURL(_ id: String) -> String {
        "\(base)/torrents/selectFiles/\(id)"
    }

    public static func infoURL(_ id: String) -> String {
        "\(base)/torrents/info/\(id)"
    }

    public static var unrestrictURL: String {
        "\(base)/unrestrict/link"
    }

    public static func deleteURL(_ id: String) -> String {
        "\(base)/torrents/delete/\(id)"
    }

    /// `magnet=magnet:?xt=urn:btih:<hash>`, form-encoded.
    public static func addMagnetBody(hash: String) -> Data {
        Data("magnet=\(encode("magnet:?xt=urn:btih:\(hash)"))".utf8)
    }

    /// `files=all`, or the one file id to download (`files=<id>`).
    public static func selectFilesBody(fileIDs: [Int64]) -> Data {
        let value = fileIDs.isEmpty ? "all" : fileIDs.map(String.init).joined(separator: ",")
        return Data("files=\(encode(value))".utf8)
    }

    /// `link=<the Real-Debrid host link>`, form-encoded.
    public static func unrestrictBody(link: String) -> Data {
        Data("link=\(encode(link))".utf8)
    }

    private static func encode(_ text: String) -> String {
        var allowed = CharacterSet.alphanumerics
        allowed.insert(charactersIn: "-_.~")
        return text.addingPercentEncoding(withAllowedCharacters: allowed) ?? text
    }

    /// The error an answer is, if any: a non-2xx status, or an `error`/`error_code` body. `error_code` 37
    /// (instant availability disabled for the account) is its own kind so the caller can treat it as "unknown".
    public static func error(status: Int, body: Data) -> RealDebridError? {
        let object = (try? JSONSerialization.jsonObject(with: body)) as? [String: Any]
        let message = object?["error"] as? String ?? ""
        let code = (object?["error_code"] as? NSNumber)?.intValue
        guard !(200 ..< 300).contains(status) || !message.isEmpty else { return nil }
        switch code {
        case 37: return .endpointDisabled
        case 35: return .api(message.isEmpty ? "Real-Debrid refused this file" : message)
        default:
            switch status {
            case 401, 403: return .unauthorized
            case 429: return .rateLimited
            case 200 ..< 300: return message.isEmpty ? nil : .api(message)
            default: return message.isEmpty ? .http(status: status) : .api(message)
            }
        }
    }

    /// "premium" / "free", and the premium seconds left.
    public static func account(_ body: Data) throws -> RealDebridAccount {
        guard let object = (try? JSONSerialization.jsonObject(with: body)) as? [String: Any] else {
            throw RealDebridError.badAnswer
        }
        let type = object["type"] as? String
        let premium = (object["premium"] as? NSNumber)?.intValue
        let expiration = (object["expiration"] as? String).flatMap { $0.isEmpty ? nil : $0 }
        return RealDebridAccount(type: type, premiumSecondsLeft: premium, expiration: expiration)
    }

    /// The cached hashes in an instant-availability answer: a hash is cached when its `rd` array has at least one
    /// variant with at least one file. Hashes are normalised; anything else in the answer is ignored.
    public static func cachedHashes(_ body: Data) throws -> Set<String> {
        guard let object = (try? JSONSerialization.jsonObject(with: body)) as? [String: Any] else {
            throw RealDebridError.badAnswer
        }
        var out: Set<String> = []
        for (hash, value) in object {
            guard let hash = normalizeHash(hash),
                  let variants = (value as? [String: Any])?["rd"] as? [Any],
                  variants.contains(where: { ($0 as? [String: Any])?.isEmpty == false }) else { continue }
            out.insert(hash)
        }
        return out
    }

    private static func stringID(_ value: Any?) -> String? {
        if let value = value as? String, !value.isEmpty { return value }
        if let value = value as? NSNumber { return value.stringValue }
        return nil
    }

    /// `addMagnet`: the new (or already-known) torrent's id. Accept string or numeric IDs and an optional data wrapper.
    public static func addedID(_ body: Data) throws -> String {
        guard let root = (try? JSONSerialization.jsonObject(with: body)) as? [String: Any] else {
            throw RealDebridError.badAnswer
        }
        let candidates: [[String: Any]]
        if let object = root["data"] as? [String: Any] {
            candidates = [object, root]
        } else if let list = root["data"] as? [[String: Any]] {
            candidates = list + [root]
        } else if let list = (try? JSONSerialization.jsonObject(with: body)) as? [[String: Any]] {
            candidates = list
        } else {
            candidates = [root]
        }
        for object in candidates {
            if let id = stringID(object["id"] ?? object["torrent_id"]) { return id }
        }
        throw RealDebridError.badAnswer
    }

    private static func torrentFile(_ value: Any) -> TorBoxFile? {
        guard let file = value as? [String: Any],
              let id = (file["id"] as? NSNumber)?.int64Value,
              let path = file["path"] as? String else { return nil }
        return TorBoxFile(id: id, name: path, size: (file["bytes"] as? NSNumber)?.int64Value ?? 0)
    }

    /// `torrents/info`: the torrent, its files (paths start with "/") and its host links. During magnet conversion,
    /// some response shapes may omit an ID/hash; callers can supply the values from the preceding request.
    public static func torrentInfo(
        _ body: Data,
        fallbackID: String? = nil,
        fallbackHash: String? = nil
    ) throws -> RealDebridTorrent {
        guard let root = (try? JSONSerialization.jsonObject(with: body)) as? [String: Any] else {
            throw RealDebridError.badAnswer
        }
        let object = root["data"] as? [String: Any] ?? root
        guard let id = stringID(object["id"]) ?? fallbackID,
              let hash = ((object["hash"] as? String).flatMap(normalizeHash) ?? fallbackHash.flatMap(normalizeHash)) else {
            throw RealDebridError.badAnswer
        }
        let files = (object["files"] as? [Any] ?? []).compactMap(torrentFile)
        let links = (object["links"] as? [String] ?? []).filter { !$0.isEmpty }
        let status = object["status"] as? String ?? ""
        return RealDebridTorrent(id: id, hash: hash, files: files, status: status, links: links)
    }

    /// `unrestrict/link`: the direct download URL.
    public static func downloadURL(_ body: Data) throws -> String {
        guard let object = (try? JSONSerialization.jsonObject(with: body)) as? [String: Any],
              let url = object["download"] as? String,
              url.hasPrefix("https://") || url.hasPrefix("http://") else {
            throw RealDebridError.badAnswer
        }
        return url
    }
}

/// Why a Real-Debrid call failed. `kind` is the name `expected.json › errors` uses.
public enum RealDebridError: Error, Sendable, Hashable, CustomStringConvertible, LocalizedError {
    case unauthorized
    case rateLimited
    case notCached
    case noVideo
    /// Instant availability is disabled for this account (error 37 / 403 on that endpoint): the cache state is
    /// unknown, so the torrent stays P2P rather than failing the list.
    case endpointDisabled
    case http(status: Int)
    /// Another `error` message from Real-Debrid, e.g. error 35 (a refused file).
    case api(String)
    /// Couldn't reach Real-Debrid (the transport error is not kept: it could carry the URL).
    case network
    case badAnswer
    case invalidHash

    public var kind: String {
        switch self {
        case .unauthorized: "unauthorized"
        case .rateLimited: "rateLimited"
        case .notCached: "notCached"
        case .noVideo: "noVideo"
        case .endpointDisabled: "endpointDisabled"
        case .http: "http"
        case .api: "api"
        case .network: "network"
        case .badAnswer: "badAnswer"
        case .invalidHash: "invalidHash"
        }
    }

    public var description: String {
        switch self {
        case .unauthorized: "Real-Debrid didn't accept your API key"
        case .rateLimited: "Real-Debrid is busy, try again in a minute"
        case .notCached: "No longer cached on Real-Debrid"
        case .noVideo: "Real-Debrid has no video file for this stream"
        case .endpointDisabled: "Real-Debrid doesn't answer cache checks for this account"
        case let .http(status): "Real-Debrid answered HTTP \(status)"
        case let .api(detail): "Real-Debrid: \(detail)"
        case .network: "Couldn't reach Real-Debrid"
        case .badAnswer: "Real-Debrid answered something Yorin doesn't understand"
        case .invalidHash: "This torrent stream has no valid info hash"
        }
    }

    public var errorDescription: String? {
        description
    }
}

/// What Settings shows: premium or free, and until when.
public struct RealDebridAccount: Sendable, Hashable, Codable {
    public var type: String?
    public var premiumSecondsLeft: Int?
    /// jsonDate.
    public var expiration: String?

    public init(type: String?, premiumSecondsLeft: Int?, expiration: String?) {
        self.type = type
        self.premiumSecondsLeft = premiumSecondsLeft
        self.expiration = expiration
    }

    /// "Premium" / "Free" / nil (unknown).
    public var planName: String? {
        switch type?.lowercased() {
        case "premium": "Premium"
        case "free": "Free"
        default: nil
        }
    }
}

/// A torrent in the account.
public struct RealDebridTorrent: Sendable, Hashable {
    /// Real-Debrid ids are strings.
    public var id: String
    /// Lower-case hex.
    public var hash: String
    /// Files, as `TorBoxFile`s so the shared `TorBoxFilePicker` picks the video (same rules as TorBox).
    public var files: [TorBoxFile]
    /// `waiting_files_selection`, `downloading`, `downloaded`, `error`, `dead`, …
    public var status: String
    /// The host links of the selected files, in file order.
    public var links: [String]

    public init(id: String, hash: String, files: [TorBoxFile], status: String, links: [String]) {
        self.id = id
        self.hash = hash
        self.files = files
        self.status = status
        self.links = links
    }

    public var isDownloaded: Bool {
        status == "downloaded"
    }

    /// A dead end: the torrent will never finish (`error`, `dead`, `magnet_error`, `virus`).
    public var isDead: Bool {
        ["error", "dead", "magnet_error", "virus"].contains(status)
    }
}
