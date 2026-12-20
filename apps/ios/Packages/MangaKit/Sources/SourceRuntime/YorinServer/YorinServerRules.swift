// swiftlint:disable type_body_length function_body_length cyclomatic_complexity
import Foundation

/// The client side of Yorin Server, pure (`contracts/fixtures/yorin-server`, `docs/yorin-server.md`). The reference
/// port is Android's `YorinServerRules.kt`; every case in the fixture folder must pass here too.
public enum YorinServerRules {
    public static let defaultPort = 4610
    public static let supportedAPIVersion = 1
    public static let defaultName = "Yorin Server"
    public static let addonKeyScheme = "yorin-server://"

    public static let mihon = "mihon"
    public static let suwayomi = "suwayomi"
    public static let cloudstream = "cloudstream"

    /// Engines this client knows, in display order.
    public static let engineIDs = [mihon, suwayomi, cloudstream]

    /// The engine whose request checks the token, first usable in this order.
    private static let probeOrder = [cloudstream, suwayomi, mihon]
    private static let statuses: Set<String> = ["off", "downloading", "starting", "running", "failed"]

    // MARK: Pairing

    public enum PairingError: String, Sendable, Equatable {
        case empty, notServerLink, missingUrl, missingToken, badToken, badScheme, badUrl, badPort
    }

    private struct Failure: Error {
        let error: PairingError
    }

    public enum Pairing: Sendable, Equatable {
        /// `token` nil: the access key is typed next. `remoteId`: the server's own id from a QR link.
        case address(baseUrl: String, token: String?, remoteId: String?)
        case invalid(PairingError)

        public var serverID: Int64? {
            if case let .address(baseUrl, _, _) = self {
                YorinServerRules.serverID(baseUrl)
            } else {
                nil
            }
        }
    }

    public static func serverIDKey(_ baseUrl: String) -> String {
        "yorin/\(baseUrl)"
    }

    public static func serverID(_ baseUrl: String) -> Int64 {
        SuwayomiRules.md5ID(serverIDKey(baseUrl))
    }

    /// The trimmed access key, or nil when it isn't one.
    public static func token(_ input: String) -> String? {
        let trimmed = input.trimmingCharacters(in: .whitespacesAndNewlines)
        return isToken(trimmed) ? trimmed : nil
    }

    private static func isToken(_ s: String) -> Bool {
        let bytes = Array(s.utf8)
        return bytes.count == 43 && bytes.allSatisfy { isAlnum($0) || $0 == 0x2D || $0 == 0x5F }
    }

    private static func isAlnum(_ b: UInt8) -> Bool {
        (0x30 ... 0x39).contains(b) || (0x41 ... 0x5A).contains(b) || (0x61 ... 0x7A).contains(b)
    }

    /// What the user scanned (`yorin://server?url=…&token=…&id=…`), pasted or typed.
    public static func parsePairing(_ input: String) -> Pairing {
        do {
            return try parse(input.trimmingCharacters(in: .whitespacesAndNewlines))
        } catch let failure as Failure {
            return .invalid(failure.error)
        } catch {
            return .invalid(.badUrl)
        }
    }

    private static func parse(_ raw: String) throws -> Pairing {
        guard !raw.isEmpty else { throw Failure(error: .empty) }
        if raw.lowercased().hasPrefix("yorin://") {
            let rest = before(String(raw.dropFirst("yorin://".count)), ["#"])
            var path = before(rest, ["?"])
            while path.hasSuffix("/") {
                path.removeLast()
            }
            guard path.lowercased() == "server" else { throw Failure(error: .notServerLink) }
            let params = queryParams(after(rest, "?"))
            let url = params["url"]?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            guard !url.isEmpty else { throw Failure(error: .missingUrl) }
            let (base, _) = try address(url, allowPath: false)
            let token = params["token"]?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            guard !token.isEmpty else { throw Failure(error: .missingToken) }
            guard isToken(token) else { throw Failure(error: .badToken) }
            let id = params["id"]?.trimmingCharacters(in: .whitespacesAndNewlines)
            return .address(baseUrl: base, token: token, remoteId: id?.isEmpty == false ? id : nil)
        }
        let (base, segments) = try address(raw, allowPath: true)
        let first = segments.first
        let token: String?
        if first == nil || first == "yorin.json" {
            token = nil
        } else if let first, isToken(first) {
            token = first
        } else {
            throw Failure(error: .badToken)
        }
        return .address(baseUrl: base, token: token, remoteId: nil)
    }

    private static func before(_ s: String, _ marks: Set<Character>) -> String {
        s.firstIndex(where: { marks.contains($0) }).map { String(s[..<$0]) } ?? s
    }

    private static func after(_ s: String, _ mark: Character) -> String {
        s.firstIndex(of: mark).map { String(s[s.index(after: $0)...]) } ?? ""
    }

    /// `scheme://host[:port]` and the path's non-empty segments.
    private static func address(_ raw: String, allowPath: Bool) throws -> (String, [String]) {
        var scheme: String?
        var rest = raw
        if let range = raw.range(of: "://") {
            let name = raw[..<range.lowerBound].lowercased()
            scheme = name
            rest = String(raw[range.upperBound...])
            guard name == "http" || name == "https" else { throw Failure(error: .badScheme) }
        }
        rest = before(rest, ["?", "#"])
        let slash = rest.firstIndex(of: "/")
        let authorityFull = slash.map { String(rest[..<$0]) } ?? rest
        let authority = authorityFull.split(separator: "@", omittingEmptySubsequences: false).last.map(String.init) ?? ""
        let path = slash.map { String(rest[$0...]) } ?? ""
        if authority.isEmpty || authority.contains(where: \.isWhitespace) || path.contains(where: \.isWhitespace) {
            throw Failure(error: .badUrl)
        }
        let host: String
        var port: String?
        if authority.hasPrefix("[") {
            guard let end = authority.firstIndex(of: "]") else { throw Failure(error: .badUrl) }
            let literal = authority[authority.index(after: authority.startIndex) ..< end].lowercased()
            guard !literal.isEmpty, isIPv6(literal), literal.contains(":") else { throw Failure(error: .badUrl) }
            let tail = String(authority[authority.index(after: end)...])
            if tail.isEmpty {
                port = nil
            } else if tail.hasPrefix(":") {
                port = String(tail.dropFirst())
            } else {
                throw Failure(error: .badUrl)
            }
            host = "[\(literal)]"
        } else if authority.filter({ $0 == ":" }).count >= 2 {
            let literal = authority.lowercased()
            guard isIPv6(literal) else { throw Failure(error: .badUrl) }
            host = "[\(literal)]"
        } else {
            let name = before(authority, [":"]).lowercased()
            port = authority.contains(":") ? after(authority, ":") : nil
            guard !name.isEmpty, isHostName(name), !name.hasPrefix("."), !name.hasPrefix("-") else {
                throw Failure(error: .badUrl)
            }
            host = name
        }
        var portNumber: Int?
        if let port {
            guard port.utf8.count <= 5, !port.isEmpty, port.utf8.allSatisfy({ (0x30 ... 0x39).contains($0) }),
                  let n = Int(port), (1 ... 65535).contains(n) else { throw Failure(error: .badPort) }
            portNumber = n
        } else if scheme == nil {
            portNumber = defaultPort
        }
        let base = "\(scheme ?? "http")://\(host)" + (portNumber.map { ":\($0)" } ?? "")
        let segments = path.split(separator: "/").map(String.init)
        if !allowPath, !segments.isEmpty {
            throw Failure(error: .badUrl)
        }
        return (base, segments)
    }

    private static func isIPv6(_ s: String) -> Bool {
        !s.isEmpty && s.utf8
            .allSatisfy { (0x30 ... 0x39).contains($0) || (0x61 ... 0x66).contains($0) || $0 == 0x3A || $0 == 0x2E }
    }

    private static func isHostName(_ s: String) -> Bool {
        !s.isEmpty && s.utf8
            .allSatisfy { (0x30 ... 0x39).contains($0) || (0x61 ... 0x7A).contains($0) || $0 == 0x2E || $0 == 0x2D }
    }

    /// Query parameters, percent-decoded (`+` stays `+`); the first of a repeated name wins.
    static func queryParams(_ query: String) -> [String: String] {
        var out: [String: String] = [:]
        for part in query.split(separator: "&", omittingEmptySubsequences: true) {
            let text = String(part)
            let name = percentDecode(before(text, ["="]))
            if out[name] == nil {
                out[name] = percentDecode(after(text, "="))
            }
        }
        return out
    }

    private static func percentDecode(_ s: String) -> String {
        guard s.contains("%") else { return s }
        let input = Array(s.utf8)
        var bytes: [UInt8] = []
        var i = 0
        while i < input.count {
            if input[i] == 0x25, i + 2 < input.count, let hi = hex(input[i + 1]), let lo = hex(input[i + 2]) {
                bytes.append(UInt8(hi * 16 + lo))
                i += 3
            } else {
                bytes.append(input[i])
                i += 1
            }
        }
        return String(decoding: bytes, as: UTF8.self)
    }

    private static func hex(_ b: UInt8) -> Int? {
        switch b {
        case 0x30 ... 0x39: Int(b - 0x30)
        case 0x41 ... 0x46: Int(b - 0x41 + 10)
        case 0x61 ... 0x66: Int(b - 0x61 + 10)
        default: nil
        }
    }

    // MARK: yorin.json

    /// One engine of `yorin.json`, as the clients show it.
    public struct Engine: Sendable, Equatable {
        public let id: String
        public let status: String
        public let extensions: Int64?
        public let version: String?
        public let downloadBytes: Int64?
        public let error: String?

        public var usable: Bool {
            status == "running"
        }

        public var label: String {
            id == YorinServerRules.cloudstream ? "CloudStream" : "Mihon"
        }

        public var messageKey: String {
            if !usable {
                return "yorinServer.engine.\(status)"
            }
            switch id {
            case YorinServerRules.cloudstream: return "yorinServer.engine.extensions"
            case YorinServerRules.suwayomi: return "yorinServer.engine.suwayomiVersion"
            default: return "yorinServer.engine.running"
            }
        }
    }

    public struct Info: Sendable, Equatable {
        public let remoteId: String?
        public let name: String
        public let version: String?
        public let apiVersion: Int
        /// Empty when `needsUpdate`.
        public let engines: [Engine]

        public var needsUpdate: Bool {
            apiVersion > YorinServerRules.supportedAPIVersion
        }

        public var engineLabels: [String] {
            var seen: [String] = []
            for label in engines.map(\.label) where !seen.contains(label) {
                seen.append(label)
            }
            return seen
        }
    }

    /// The body of `GET /yorin.json` answered with 200; nil when it isn't a Yorin server.
    public static func parseInfo(_ body: String) -> Info? {
        guard let root = parseJSON(body) as? [String: Any],
              let apiVersion = count(root["apiVersion"]), apiVersion >= 1,
              apiVersion <= Int64(Int.max) else { return nil }
        let remoteId = string(root["serverId"])?.trimmingCharacters(in: .whitespacesAndNewlines).nonEmpty
        let name = string(root["name"])?.trimmingCharacters(in: .whitespacesAndNewlines).nonEmpty ?? defaultName
        let version = string(root["version"])
        if apiVersion > Int64(supportedAPIVersion) {
            return Info(remoteId: remoteId, name: name, version: version, apiVersion: Int(apiVersion), engines: [])
        }
        var byID: [String: Engine] = [:]
        for case let e as [String: Any] in root["engines"] as? [Any] ?? [] {
            guard let id = string(e["id"]), engineIDs.contains(id), byID[id] == nil else { continue }
            byID[id] = Engine(
                id: id,
                status: string(e["status"]).flatMap { statuses.contains($0) ? $0 : nil } ?? "unknown",
                extensions: id == cloudstream ? count(e["extensions"]) : nil,
                version: id == suwayomi ? string(e["version"]) : nil,
                downloadBytes: id == suwayomi ? count(e["downloadBytes"]) : nil,
                error: string(e["error"])
            )
        }
        return Info(
            remoteId: remoteId, name: name, version: version, apiVersion: Int(apiVersion),
            engines: engineIDs.compactMap { byID[$0] }
        )
    }

    private static func parseJSON(_ text: String) -> Any? {
        try? JSONSerialization.jsonObject(with: Data(text.utf8), options: [.fragmentsAllowed])
    }

    private static func string(_ value: Any?) -> String? {
        guard let s = value as? String else { return nil }
        return s
    }

    /// A JSON whole number >= 0 (not a string, boolean or fraction).
    private static func count(_ value: Any?) -> Int64? {
        guard let n = value as? NSNumber, CFGetTypeID(n) != CFBooleanGetTypeID(), !CFNumberIsFloatType(n) else {
            return nil
        }
        let v = n.int64Value
        return v >= 0 ? v : nil
    }

    // MARK: URLs

    /// The URLs and ids of a server at `baseUrl` reached with `token`.
    public struct Urls: Sendable, Equatable {
        public let baseUrl: String
        let token: String

        public init(baseUrl: String, token: String) {
            var base = baseUrl
            while base.hasSuffix("/") {
                base.removeLast()
            }
            self.baseUrl = base
            self.token = token
        }

        private var tokenBase: String {
            "\(baseUrl)/\(token)"
        }

        public var serverID: Int64 {
            YorinServerRules.serverID(baseUrl)
        }

        public var serverIDKey: String {
            YorinServerRules.serverIDKey(baseUrl)
        }

        public var info: String {
            "\(baseUrl)/yorin.json"
        }

        public var bridgeStatus: String {
            "\(tokenBase)/status"
        }

        public var bridgeRepos: String {
            "\(tokenBase)/repos"
        }

        public var bridgeAddons: String {
            "\(tokenBase)/addons"
        }

        public var suwayomiBase: String {
            "\(tokenBase)/suwayomi"
        }

        public var suwayomiGraphql: String {
            "\(suwayomiBase)/api/graphql"
        }

        public var mihonCall: String {
            "\(tokenBase)/mihon/call"
        }

        /// The Suwayomi record's server id key, from the token-free base so a token reset keeps its source ids.
        public var suwayomiServerIDKey: String {
            "suwayomi/\(baseUrl)/suwayomi/"
        }

        public var suwayomiServerID: Int64 {
            SuwayomiRules.md5ID(suwayomiServerIDKey)
        }

        public func manifestUrl(_ internalName: String) -> String {
            "\(tokenBase)/x/\(pathSegment(internalName))/manifest.json"
        }

        /// `DELETE` target of an installed CloudStream extension.
        public func extensionUrl(_ internalName: String) -> String {
            "\(tokenBase)/extensions/\(YorinServerRules.pathSegment(internalName))"
        }

        public func addonKey(_ internalName: String) -> String {
            YorinServerRules.addonKey(serverID: serverID, internalName)
        }
    }

    public static func addonKey(serverID: Int64, _ internalName: String) -> String {
        "\(addonKeyScheme)\(serverID)/\(internalName)"
    }

    static func pathSegment(_ s: String) -> String {
        var out = ""
        for b in s.utf8 {
            if isAlnum(b) || b == 0x2D || b == 0x2E || b == 0x5F || b == 0x7E {
                out.unicodeScalars.append(Unicode.Scalar(b))
            } else {
                out += String(format: "%%%02X", b)
            }
        }
        return out
    }

    // MARK: Connection state

    public enum State: String, Sendable, Equatable, CaseIterable {
        case connected, unreachable, notYorinServer, updateYorin, differentServer, needsToken, wrongToken
        case engineOff, starting, serverError

        public var messageKey: String {
            "yorinServer.state.\(rawValue)"
        }

        /// The server's sources and add-ons stay and show as Paused.
        public var paused: Bool {
            self != .connected
        }
    }

    /// An HTTP answer; nil `status` when none came (refused, timeout, no route).
    public struct Answer: Sendable, Equatable {
        public let status: Int?
        public let body: String

        public init(status: Int?, body: String = "") {
            self.status = status
            self.body = body
        }

        public static let unreachable = Answer(status: nil)
    }

    /// The engine whose request checks the token, or nil when none is usable.
    public static func probeEngine(_ info: Info) -> String? {
        let usable = info.engines.filter(\.usable).map(\.id)
        return probeOrder.first { usable.contains($0) }
    }

    /// The engines usable once connected.
    public static func readyEngines(_ info: Info) -> [String] {
        info.engines.filter(\.usable).map(\.id)
    }

    /// Where the check of `GET /yorin.json` (`info`) and, when one was sent, the token probe (`probe`) ends.
    /// `savedRemoteId` is the server's id from pairing or the last check.
    public static func state(savedRemoteId: String?, hasToken: Bool, info: Answer, probe: Answer?) -> State {
        guard let infoStatus = info.status else { return .unreachable }
        guard infoStatus == 200, let read = parseInfo(info.body) else { return .notYorinServer }
        if read.needsUpdate {
            return .updateYorin
        }
        if let savedRemoteId, let remote = read.remoteId, savedRemoteId != remote {
            return .differentServer
        }
        if !hasToken {
            return .needsToken
        }
        if probeEngine(read) == nil {
            return read.engines.contains { $0.status == "downloading" || $0.status == "starting" }
                ? .starting : .engineOff
        }
        guard let status = probe?.status else { return .unreachable }
        switch status {
        case 200 ... 299: return .connected
        case 404: return .wrongToken
        case 503: return .engineOff
        default: return .serverError
        }
    }

    // MARK: Repository links

    public enum RepoKind: String, Sendable, Equatable {
        case mihon, cloudstream, needsBody, needsPluginList, none
    }

    public struct RepoLink: Sendable, Equatable {
        public let kind: RepoKind
        public let repoUrl: String?
    }

    private static let mihonLinks = ["tachiyomi://add-repo", "mihon://extension-store"]

    /// What a pasted link is for the server, from its text alone.
    public static func classifyLink(_ link: String) -> RepoLink {
        let raw = link.trimmingCharacters(in: .whitespacesAndNewlines)
        let lower = raw.lowercased()
        let csPrefix = "cloudstreamrepo://"
        if lower.hasPrefix(csPrefix) {
            let rest = String(raw.dropFirst(csPrefix.count))
            let lowerRest = rest.lowercased()
            let url = lowerRest.hasPrefix("http://") || lowerRest.hasPrefix("https://") ? rest : "https://\(rest)"
            return RepoLink(kind: .cloudstream, repoUrl: url)
        }
        for prefix in mihonLinks where lower.hasPrefix(prefix) {
            let next = lower.dropFirst(prefix.count).first
            if next == nil || next == "/" || next == "?" {
                let url = queryParams(after(raw, "?"))["url"]?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                return url.isEmpty ? RepoLink(kind: .none, repoUrl: nil) : RepoLink(kind: .mihon, repoUrl: url)
            }
        }
        if isHTTPLink(raw) {
            return RepoLink(kind: .needsBody, repoUrl: raw)
        }
        return RepoLink(kind: .none, repoUrl: nil)
    }

    private static func isHTTPLink(_ raw: String) -> Bool {
        let lower = raw.lowercased()
        let scheme = lower.hasPrefix("https://") ? "https://" : lower.hasPrefix("http://") ? "http://" : nil
        guard let scheme else { return false }
        let tail = raw.dropFirst(scheme.count)
        return !tail.isEmpty && !tail.contains(where: \.isWhitespace)
    }

    /// What `url` answered (`body`); for a `repo.json` with plugin lists, `pluginList` is its first list once read.
    /// `needsPluginList` comes with the list's URL.
    public static func classifyBody(url: String, body: String, pluginList: String?) -> (kind: RepoKind, url: String?) {
        guard let root = parseJSON(body) else { return (.none, nil) }
        if let array = root as? [Any] {
            let objects = array.compactMap { $0 as? [String: Any] }
            if objects.contains(where: { $0["pkg"] != nil && $0["apk"] != nil }) {
                return (.mihon, nil)
            }
            if objects.contains(where: isCloudStreamEntry) {
                return (.cloudstream, nil)
            }
            return (.none, nil)
        }
        guard let object = root as? [String: Any] else { return (.none, nil) }
        let legacy = string((object["meta"] as? [String: Any])?["signingKeyFingerprint"]) != nil
        let store = string(object["signingKey"]) != nil
            && (object["extensionList"] != nil || object["extensionListUrl"] != nil)
        if legacy || store {
            return (.mihon, nil)
        }
        guard let lists = object["pluginLists"] as? [Any] else { return (.none, nil) }
        let first = lists.lazy.compactMap { string($0)?.trimmingCharacters(in: .whitespacesAndNewlines).nonEmpty }.first
        guard let first else { return (.none, nil) }
        guard let pluginList else {
            let resolved = URL(string: url).flatMap { URL(string: first, relativeTo: $0)?.absoluteString } ?? first
            return (.needsPluginList, resolved)
        }
        guard let list = parseJSON(pluginList) as? [Any] else { return (.none, nil) }
        let isCS = list.contains { ($0 as? [String: Any]).map(isCloudStreamEntry) ?? false }
        return (isCS ? .cloudstream : .none, nil)
    }

    private static func isCloudStreamEntry(_ o: [String: Any]) -> Bool {
        if o["internalName"] != nil {
            return true
        }
        guard let url = string(o["url"]) else { return false }
        return before(url, ["?", "#"]).lowercased().hasSuffix(".cs3")
    }
}

private extension String {
    var nonEmpty: String? {
        isEmpty ? nil : self
    }
}
