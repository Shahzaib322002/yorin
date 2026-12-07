import Foundation

/// TorBox's v1 API as Yorin uses it (`docs/TORBOX.md`, the desktop's `yorin_torbox::api`): request URLs and bodies,
/// parsing of every answer, the error kinds, the plan names. Checked against `contracts/fixtures/torbox`.
public enum TorBoxAPI {
    public static let base = "https://api.torbox.app/v1/api"
    /// A multipart boundary that never appears in a magnet link.
    public static let boundary = "----yorin-torbox-7f3a9c"

    /// 40 hex or 32 base32 characters → lower-case hex; anything else → nil.
    public static func normalizeHash(_ raw: String) -> String? {
        TorrentMagnet.normalizeInfoHash(raw)
    }

    public static var userURL: String {
        "\(base)/user/me"
    }

    public static var checkCachedURL: String {
        "\(base)/torrents/checkcached?format=list&list_files=false"
    }

    public static var myListURL: String {
        myListURL(bypassCache: false)
    }

    public static func myListURL(bypassCache: Bool) -> String {
        "\(base)/torrents/mylist" + (bypassCache ? "?bypass_cache=true" : "")
    }

    public static func torrentURL(_ id: Int64) -> String {
        "\(base)/torrents/mylist?id=\(id)&bypass_cache=true"
    }

    public static var createURL: String {
        "\(base)/torrents/createtorrent"
    }

    /// The one URL that carries the key (TorBox takes it nowhere else for this call). Never stored or logged.
    public static func requestDownloadURL(key: String, torrentID: Int64, fileID: Int64) -> String {
        "\(base)/torrents/requestdl?token=\(encode(key))&torrent_id=\(torrentID)&file_id=\(fileID)"
    }

    /// The hashes asked about: normalised, each once, in the order given; invalid ones are left out.
    public static func checkCachedHashes(_ hashes: [String]) -> [String] {
        var out: [String] = []
        for hash in hashes.compactMap(normalizeHash) where !out.contains(hash) {
            out.append(hash)
        }
        return out
    }

    /// `{"hashes": [...]}`.
    public static func checkCachedBody(_ hashes: [String]) -> Data {
        (try? JSONSerialization.data(withJSONObject: ["hashes": hashes])) ?? Data()
    }

    /// The createtorrent form. Include the source name and announced trackers when available so TorBox can identify
    /// a hash-only add-on result without relying solely on DHT. Cached playback still uses the minimal form.
    public static func createForm(
        hash: String,
        addOnlyIfCached: Bool = true,
        name: String? = nil,
        trackers: [String] = []
    ) -> [(name: String, value: String)] {
        var magnet = "magnet:?xt=urn:btih:\(hash)"
        if let name = name?.trimmingCharacters(in: .whitespacesAndNewlines), !name.isEmpty {
            magnet += "&dn=\(encodeQueryValue(String(name.prefix(240))))"
        }
        var seen: Set<String> = []
        for tracker in trackers {
            guard let url = URL(string: tracker),
                  let scheme = url.scheme?.lowercased(), ["udp", "http", "https", "wss"].contains(scheme),
                  seen.insert(tracker).inserted else { continue }
            magnet += "&tr=\(encodeQueryValue(tracker))"
        }
        var fields: [(name: String, value: String)] = [
            ("magnet", magnet),
            ("add_only_if_cached", addOnlyIfCached ? "true" : "false"),
        ]
        if let name = name?.trimmingCharacters(in: .whitespacesAndNewlines), !name.isEmpty {
            fields.append(("name", String(name.prefix(240))))
        }
        return fields
    }

    private static func encodeQueryValue(_ value: String) -> String {
        var allowed = CharacterSet.alphanumerics
        allowed.insert(charactersIn: "-._~")
        return value.addingPercentEncoding(withAllowedCharacters: allowed) ?? value
    }

    /// A `multipart/form-data` body for `createForm`'s fields (boundary `boundary`).
    public static func multipart(_ fields: [(name: String, value: String)]) -> Data {
        var out = ""
        for field in fields {
            out += "--\(boundary)\r\nContent-Disposition: form-data; name=\"\(field.name)\"\r\n\r\n\(field.value)\r\n"
        }
        out += "--\(boundary)--\r\n"
        return Data(out.utf8)
    }

    private static func encode(_ text: String) -> String {
        var allowed = CharacterSet.alphanumerics
        allowed.insert(charactersIn: "-_.~")
        return text.addingPercentEncoding(withAllowedCharacters: allowed) ?? text
    }

    /// The error an answer is, if any: a non-2xx status or `success: false`, by TorBox's `error` code first.
    public static func error(status: Int, body: Data) -> TorBoxError? {
        let object = (try? JSONSerialization.jsonObject(with: body)) as? [String: Any]
        let failed = (object?["success"] as? Bool) == false
        if (200 ..< 300).contains(status), !failed {
            return nil
        }
        let code = object?["error"] as? String ?? ""
        switch code {
        case "BAD_TOKEN", "NO_AUTH", "AUTH_ERROR": return .unauthorized
        case "PLAN_RESTRICTED_FEATURE": return .plan
        case "DOWNLOAD_NOT_CACHED": return .notCached
        case "RATE_LIMIT_EXCEEDED": return .rateLimited
        default:
            switch status {
            case 401, 403: return .unauthorized
            case 429: return .rateLimited
            case 200 ..< 300: return .api(object?["detail"] as? String ?? code)
            default: return .http(status: status)
            }
        }
    }

    private static func data(_ body: Data) throws -> Any? {
        guard let object = (try? JSONSerialization.jsonObject(with: body)) as? [String: Any] else {
            throw TorBoxError.badAnswer
        }
        return object["data"]
    }

    /// `0` Free, `1` Essential, `2` Pro, `3` Standard.
    public static func planName(_ plan: Int) -> String? {
        switch plan {
        case 0: "Free"
        case 1: "Essential"
        case 2: "Pro"
        case 3: "Standard"
        default: nil
        }
    }

    public static func account(_ body: Data) throws -> TorBoxAccount {
        guard let data = try data(body) as? [String: Any] else { throw TorBoxError.badAnswer }
        let plan = (data["plan"] as? NSNumber)?.intValue
        let expires = (data["premium_expires_at"] as? String).flatMap { $0.isEmpty ? nil : $0 }
        return TorBoxAccount(plan: plan, planName: plan.flatMap(planName), premiumExpiresAt: expires)
    }

    /// The cached hashes in a `checkcached` answer (`format=list` or `object`), normalised.
    public static func cachedHashes(_ body: Data) throws -> Set<String> {
        let data = try data(body)
        func hash(_ entry: Any, key: String?) -> String? {
            ((entry as? [String: Any])?["hash"] as? String ?? key).flatMap(normalizeHash)
        }
        if let list = data as? [Any] {
            return Set(list.compactMap { hash($0, key: nil) })
        }
        if let map = data as? [String: Any] {
            return Set(map.compactMap { hash($0.value, key: $0.key) })
        }
        return []
    }

    private static func torrent(_ value: Any) -> TorBoxTorrent? {
        guard let object = value as? [String: Any],
              let id = (object["id"] as? NSNumber)?.int64Value,
              let hash = (object["hash"] as? String).flatMap(normalizeHash) else { return nil }
        let files = (object["files"] as? [[String: Any]] ?? []).compactMap { file -> TorBoxFile? in
            guard let id = (file["id"] as? NSNumber)?.int64Value,
                  let name = file["name"] as? String ?? file["short_name"] as? String else { return nil }
            return TorBoxFile(id: id, name: name, size: (file["size"] as? NSNumber)?.int64Value ?? 0)
        }
        return TorBoxTorrent(id: id, hash: hash, files: files)
    }

    /// `mylist`: the torrents in the account (one object with `?id=`, else a list).
    public static func torrents(_ body: Data) throws -> [TorBoxTorrent] {
        let data = try data(body)
        if let list = data as? [Any] {
            return list.compactMap(torrent)
        }
        if let object = data as? [String: Any] {
            return torrent(object).map { [$0] } ?? []
        }
        return []
    }

    /// The account's torrent with this hash (any case, hex or base32).
    public static func find(_ list: [TorBoxTorrent], hash: String) -> TorBoxTorrent? {
        guard let hash = normalizeHash(hash) else { return nil }
        return list.first { $0.hash == hash }
    }

    /// `createtorrent`: the new (or existing cached) torrent's id. TorBox has returned `data` as either an object
    /// or an array, and has used both `torrent_id` and `id` for the identifier. Prefer the matching hash when given.
    public static func createdID(_ body: Data, hash rawHash: String? = nil) throws -> Int64 {
        guard let root = (try? JSONSerialization.jsonObject(with: body)) as? [String: Any] else {
            throw TorBoxError.badAnswer
        }
        let data = root["data"]
        let candidates: [Any]
        if let list = data as? [Any] {
            candidates = list
        } else if let object = data as? [String: Any] {
            candidates = [object]
        } else if let object = root["torrent"] as? [String: Any] {
            candidates = [object]
        } else {
            candidates = [root]
        }
        let expectedHash = rawHash.flatMap(normalizeHash)
        let objects = candidates.compactMap { $0 as? [String: Any] }
        let matching = expectedHash.flatMap { expected in
            objects.first { (($0["hash"] as? String).flatMap(normalizeHash)) == expected }
        }
        let chosen = matching ?? objects.first
        if let id = ((chosen?["torrent_id"] ?? chosen?["id"]) as? NSNumber)?.int64Value {
            return id
        }
        if let id = ((chosen?["torrent_id"] ?? chosen?["id"]) as? String).flatMap(Int64.init) {
            return id
        }
        let detail = root["detail"] as? String ?? ""
        throw detail.isEmpty ? TorBoxError.badAnswer : TorBoxError.api(detail)
    }

    /// `requestdl`: the CDN link.
    public static func downloadURL(_ body: Data) throws -> String {
        guard let url = try data(body) as? String, url.hasPrefix("https://") || url.hasPrefix("http://") else {
            throw TorBoxError.badAnswer
        }
        return url
    }
}

/// Why a TorBox call failed. `kind` is the name `expected.json › errors` uses.
public enum TorBoxError: Error, Sendable, Hashable, CustomStringConvertible, LocalizedError {
    case unauthorized
    case plan
    case notCached
    case rateLimited
    case noVideo
    case http(status: Int)
    /// `success: false` with another code; TorBox's own text.
    case api(String)
    /// Couldn't reach TorBox (the transport error is not kept: it could carry the URL).
    case network
    case badAnswer
    case invalidHash

    public var kind: String {
        switch self {
        case .unauthorized: "unauthorized"
        case .plan: "plan"
        case .notCached: "notCached"
        case .rateLimited: "rateLimited"
        case .noVideo: "noVideo"
        case .http: "http"
        case .api: "api"
        case .network: "network"
        case .badAnswer: "badAnswer"
        case .invalidHash: "invalidHash"
        }
    }

    public var description: String {
        switch self {
        case .unauthorized: "TorBox didn't accept your API key"
        case .plan: "Your TorBox plan doesn't include the API"
        case .notCached: "No longer cached on TorBox"
        case .rateLimited: "TorBox is busy, try again in a minute"
        case .noVideo: "TorBox has no video file for this stream"
        case let .http(status): "TorBox answered HTTP \(status)"
        case let .api(detail): "TorBox: \(detail)"
        case .network: "Couldn't reach TorBox"
        case .badAnswer: "TorBox answered something Yorin doesn't understand"
        case .invalidHash: "This torrent stream has no valid info hash"
        }
    }

    public var errorDescription: String? {
        description
    }
}

/// What Settings shows: the plan and until when (the e-mail address in the same answer is never kept).
public struct TorBoxAccount: Sendable, Hashable, Codable {
    public var plan: Int?
    public var planName: String?
    /// ISO 8601.
    public var premiumExpiresAt: String?

    public init(plan: Int?, planName: String?, premiumExpiresAt: String?) {
        self.plan = plan
        self.planName = planName
        self.premiumExpiresAt = premiumExpiresAt
    }
}

/// A file of a torrent in the account.
public struct TorBoxFile: Sendable, Hashable {
    public var id: Int64
    /// The path inside the torrent (`Torrent Name/Season/File.mkv`).
    public var name: String
    public var size: Int64

    public init(id: Int64, name: String, size: Int64) {
        self.id = id
        self.name = name
        self.size = size
    }

    /// The file name without its folders.
    public var shortName: String {
        name.split(whereSeparator: { $0 == "/" || $0 == "\\" }).last.map(String.init) ?? name
    }
}

/// A torrent in the account.
public struct TorBoxTorrent: Sendable, Hashable {
    public var id: Int64
    /// Lower-case hex.
    public var hash: String
    public var files: [TorBoxFile]

    public init(id: Int64, hash: String, files: [TorBoxFile]) {
        self.id = id
        self.hash = hash
        self.files = files
    }
}

/// Which file of a cached torrent plays (`docs/TORBOX.md`, step 4; the video and episode rules are the desktop's
/// `yorin_torrent::select`): the add-on's file name, else its `fileIdx` (TorBox numbers files in the torrent's order),
/// else the episode in a season pack, else the largest video.
public enum TorBoxFilePicker {
    /// Extensions the players open.
    public static let videoExtensions: Set<String> = [
        "mkv", "mp4", "m4v", "webm", "avi", "mov", "ts", "m2ts", "wmv", "flv", "mpg", "mpeg",
    ]

    public static func isVideo(_ path: String) -> Bool {
        let lower = path.lowercased()
        guard let dot = lower.lastIndex(of: ".") else { return false }
        let ext = String(lower[lower.index(after: dot)...])
        let stem = String(lower[..<dot])
        let name = stem.split(whereSeparator: { $0 == "/" || $0 == "\\" }).last.map(String.init) ?? stem
        return videoExtensions.contains(ext) && !name.contains("sample") && !name.hasPrefix("_____padding")
    }

    /// `S01E05`, `s1e5`, `S01.E05`, `1x05` in a file name → (1, 5).
    public static func episode(of path: String) -> (season: Int, number: Int)? {
        let name = (path.split(whereSeparator: { $0 == "/" || $0 == "\\" }).last.map(String.init) ?? path).lowercased()
        let b = Array(name.utf8)
        func isDigit(_ c: UInt8) -> Bool {
            c >= 48 && c <= 57
        }
        func isAlnum(_ c: UInt8) -> Bool {
            isDigit(c) || (c >= 97 && c <= 122) || (c >= 65 && c <= 90)
        }
        func digits(_ from: Int) -> (Int?, Int) {
            var end = from
            while end < b.count, isDigit(b[end]) {
                end += 1
            }
            if end == from || end - from > 4 {
                return (nil, end)
            }
            return (String(bytes: b[from ..< end], encoding: .utf8).flatMap { Int($0) }, end)
        }
        for i in 0 ..< b.count {
            guard i == 0 || !isAlnum(b[i - 1]) else { continue }
            // sNNeNN / sNN.eNN / sNN eNN
            if b[i] == UInt8(ascii: "s") {
                let (season, end) = digits(i + 1)
                if let season {
                    var j = end
                    if j < b.count, [UInt8(ascii: "."), UInt8(ascii: " "), UInt8(ascii: "_"), UInt8(ascii: "-")]
                        .contains(b[j]) {
                        j += 1
                    }
                    if j < b.count, b[j] == UInt8(ascii: "e"), let episode = digits(j + 1).0 {
                        return (season, episode)
                    }
                }
            }
            // NNxNN
            if isDigit(b[i]) {
                let (season, end) = digits(i)
                if let season, end - i <= 2, end < b.count, b[end] == UInt8(ascii: "x") {
                    let (episode, after) = digits(end + 1)
                    if let episode, after - (end + 1) <= 3, after == b.count || !isAlnum(b[after]) {
                        return (season, episode)
                    }
                }
            }
        }
        return nil
    }

    /// The TorBox file id to play, or nil when the torrent has no video.
    public static func pick(
        _ files: [TorBoxFile],
        fileIdx: Int?,
        filename: String?,
        episode: (season: Int, number: Int)?
    ) -> Int64? {
        let videos = files.filter { isVideo($0.name) }
        if let raw = filename?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty {
            let name = (raw.split(whereSeparator: { $0 == "/" || $0 == "\\" }).last.map(String.init) ?? raw)
                .lowercased()
            if let file = videos.first(where: { $0.shortName.lowercased() == name }) {
                return file.id
            }
        }
        if let fileIdx, fileIdx >= 0, let file = videos.first(where: { $0.id == Int64(fileIdx) }) {
            return file.id
        }
        func largest(_ list: [TorBoxFile]) -> Int64? {
            list.reduce(nil as TorBoxFile?) { best, file in
                guard let best, best.size >= file.size else { return file }
                return best
            }?.id
        }
        if let episode {
            let matching = videos.filter { self.episode(of: $0.name).map { $0 == episode } ?? false }
            if let id = largest(matching) {
                return id
            }
        }
        return largest(videos)
    }
}
