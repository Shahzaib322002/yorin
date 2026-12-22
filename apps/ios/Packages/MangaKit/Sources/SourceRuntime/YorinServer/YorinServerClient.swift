import Foundation

/// The one HTTP call Yorin Server's client makes; tests answer it with a fake.
public protocol YorinServerHTTP: Sendable {
    /// The answer, or `Answer.unreachable` when none came (refused, timeout, no route).
    func send(_ request: URLRequest) async -> YorinServerRules.Answer
}

public struct URLSessionYorinServerHTTP: YorinServerHTTP {
    private let session: URLSession
    /// For a server on this device (127.0.0.1: the CloudStream engine in the iPhone's own extension runtime), which
    /// converts and loads an extension in its interpreter: an install takes tens of seconds there.
    private let loopback: URLSession

    public init(timeout: TimeInterval = 8, loopbackTimeout: TimeInterval = 180) {
        func make(_ timeout: TimeInterval) -> URLSession {
            let configuration = URLSessionConfiguration.ephemeral
            configuration.timeoutIntervalForRequest = timeout
            configuration.timeoutIntervalForResource = timeout * 2
            configuration.waitsForConnectivity = false
            return URLSession(configuration: configuration)
        }
        session = make(timeout)
        loopback = make(loopbackTimeout)
    }

    /// Whether a host is this device (the engine in the iPhone's runtime answers on any of these).
    public static func isLoopback(host: String?) -> Bool {
        guard let host = host?.lowercased() else { return false }
        return ["127.0.0.1", "localhost", "::1", "[::1]"].contains(host)
    }

    public func send(_ request: URLRequest) async -> YorinServerRules.Answer {
        let session = Self.isLoopback(host: request.url?.host) ? loopback : session
        guard let (data, response) = try? await session.data(for: request),
              let http = response as? HTTPURLResponse else { return .unreachable }
        return YorinServerRules.Answer(status: http.statusCode, body: String(decoding: data, as: UTF8.self))
    }
}

/// A CloudStream extension the server runs, as `GET addons` lists it.
public struct YorinServerAddon: Sendable, Equatable {
    public let internalName: String
    public let name: String

    public init(internalName: String, name: String) {
        self.internalName = internalName
        self.name = name
    }
}

/// A CloudStream repository on the server, as `GET repos` lists it.
public struct YorinServerRepo: Sendable, Equatable, Codable {
    public let url: String
    public let name: String
    public let extensions: [YorinServerExtension]

    public var extensionCount: Int {
        extensions.count
    }

    public init(url: String, name: String, extensions: [YorinServerExtension]) {
        self.url = url
        self.name = name
        self.extensions = extensions
    }
}

/// A CloudStream extension a repository offers; `installedVersion` is nil until it is installed on the server.
public struct YorinServerExtension: Sendable, Equatable, Identifiable, Codable {
    public let internalName: String
    public let name: String
    public let version: String?
    public let installedVersion: String?
    public let error: String?
    /// What the repository's index says about the extension, when it does.
    public let iconURL: String?
    public let language: String?
    public let types: [String]

    public var id: String {
        internalName
    }

    public var isInstalled: Bool {
        installedVersion != nil
    }

    public init(
        internalName: String, name: String, version: String?, installedVersion: String?, error: String?,
        iconURL: String? = nil, language: String? = nil, types: [String] = []
    ) {
        self.iconURL = iconURL
        self.language = language
        self.types = types
        self.internalName = internalName
        self.name = name
        self.version = version
        self.installedVersion = installedVersion
        self.error = error
    }
}

public enum YorinServerError: Error, Equatable, LocalizedError {
    case failed(Int?)
    case message(String)

    public var errorDescription: String? {
        switch self {
        case let .failed(status): status.map { "The server answered \($0)." } ?? "The server didn't answer."
        case let .message(text): text
        }
    }
}

/// What one check of a server found.
public struct YorinServerCheck: Sendable, Equatable {
    public let state: YorinServerRules.State
    /// Read from `yorin.json`; nil when the server isn't reachable or isn't a Yorin server.
    public let info: YorinServerRules.Info?
    public let probeEngine: String?
    public let readyEngines: [String]
}

/// Checks a Yorin server and reads what it runs. No state: the app keeps the record and the token.
public struct YorinServerClient: Sendable {
    private let http: any YorinServerHTTP

    public init(http: any YorinServerHTTP = URLSessionYorinServerHTTP()) {
        self.http = http
    }

    /// `GET yorin.json`, then, with a token and a usable engine, the one request that checks the token.
    public func check(baseUrl: String, token: String?, savedRemoteId: String?) async -> YorinServerCheck {
        let urls = YorinServerRules.Urls(baseUrl: baseUrl, token: token ?? "")
        guard let infoRequest = request(urls.info) else {
            return YorinServerCheck(state: .notYorinServer, info: nil, probeEngine: nil, readyEngines: [])
        }
        let answer = await http.send(infoRequest)
        let info = answer.status == 200 ? YorinServerRules.parseInfo(answer.body) : nil
        var engine: String?
        var probe: YorinServerRules.Answer?
        let otherServer = savedRemoteId != nil && info?.remoteId != nil && savedRemoteId != info?.remoteId
        if let info, !info.needsUpdate, !otherServer, token != nil, let chosen = YorinServerRules.probeEngine(info) {
            engine = chosen
            probe = await http.send(probeRequest(chosen, urls))
        }
        let state = YorinServerRules.state(
            savedRemoteId: savedRemoteId, hasToken: token != nil, info: answer, probe: probe
        )
        return YorinServerCheck(
            state: state, info: info, probeEngine: engine,
            readyEngines: state == .connected ? info.map(YorinServerRules.readyEngines) ?? [] : []
        )
    }

    private func probeRequest(_ engine: String, _ urls: YorinServerRules.Urls) -> URLRequest {
        switch engine {
        case YorinServerRules.cloudstream:
            request(urls.bridgeStatus)!
        case YorinServerRules.suwayomi:
            request(urls.suwayomiGraphql, post: #"{"query":"{ aboutServer { version } }"}"#)!
        default:
            request(urls.mihonCall, post: #"{"method":"installed","args":{}}"#)!
        }
    }

    private func request(_ url: String, post body: String? = nil) -> URLRequest? {
        guard let target = URL(string: url) else { return nil }
        var request = URLRequest(url: target)
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        if let body {
            request.httpMethod = "POST"
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = Data(body.utf8)
        }
        return request
    }

    private func json(_ url: String, post body: String? = nil, delete: Bool = false) async throws -> Any {
        guard var req = request(url, post: body) else { throw YorinServerError.failed(nil) }
        if delete {
            req.httpMethod = "DELETE"
        }
        let answer = await http.send(req)
        guard let status = answer.status else { throw YorinServerError.failed(nil) }
        let parsed = try? JSONSerialization.jsonObject(with: Data(answer.body.utf8), options: [.fragmentsAllowed])
        guard (200 ... 299).contains(status) else {
            if let message = (parsed as? [String: Any])?["error"] as? String {
                throw YorinServerError.message(message)
            }
            throw YorinServerError.failed(status)
        }
        guard let parsed else { throw YorinServerError.failed(status) }
        return parsed
    }

    /// The CloudStream extensions that loaded (`GET addons`).
    public func addons(_ urls: YorinServerRules.Urls) async throws -> [YorinServerAddon] {
        guard let list = try await json(urls.bridgeAddons) as? [Any] else { throw YorinServerError.failed(200) }
        return list.compactMap { item in
            guard let o = item as? [String: Any], let name = o["internalName"] as? String, !name.isEmpty else {
                return nil
            }
            return YorinServerAddon(internalName: name, name: (o["name"] as? String) ?? name)
        }
    }

    /// The CloudStream repositories (`GET repos`).
    public func repos(_ urls: YorinServerRules.Urls) async throws -> [YorinServerRepo] {
        guard let list = try await json(urls.bridgeRepos) as? [Any] else { throw YorinServerError.failed(200) }
        return list.compactMap(Self.repo)
    }

    /// Adds a CloudStream repository (`POST repos`); the server refuses anything else with a message.
    public func addRepo(_ urls: YorinServerRules.Urls, url: String) async throws -> YorinServerRepo {
        let body = String(
            decoding: (try? JSONSerialization.data(withJSONObject: ["url": url], options: [.withoutEscapingSlashes])) ??
                Data(), as: UTF8.self
        )
        guard let repo = try await Self.repo(json(urls.bridgeRepos, post: body)) else {
            throw YorinServerError.failed(200)
        }
        return repo
    }

    /// Installs or updates one extension (`POST extensions/install`, `extensions/update`).
    public func install(
        _ urls: YorinServerRules.Urls, repoUrl: String, internalName: String, update: Bool
    ) async throws {
        let body = String(
            decoding: (try? JSONSerialization.data(
                withJSONObject: ["repoUrl": repoUrl, "internalName": internalName],
                options: [.withoutEscapingSlashes]
            )) ?? Data(),
            as: UTF8.self
        )
        let path = update ? "extensions/update" : "extensions/install"
        _ = try await json("\(urls.baseUrl)/\(urls.token)/\(path)", post: body)
    }

    /// Removes a CloudStream repository and the extensions installed from it (`DELETE repos?url=`).
    public func removeRepo(_ urls: YorinServerRules.Urls, url: String) async throws {
        var allowed = CharacterSet.urlQueryAllowed
        allowed.remove(charactersIn: "&=+?#/:")
        let encoded = url.addingPercentEncoding(withAllowedCharacters: allowed) ?? url
        _ = try await json("\(urls.bridgeRepos)?url=\(encoded)", delete: true)
    }

    /// Removes an installed extension (`DELETE extensions/<internalName>`).
    public func uninstall(_ urls: YorinServerRules.Urls, internalName: String) async throws {
        _ = try await json(urls.extensionUrl(internalName), delete: true)
    }

    /// A version as text: the engine sends CloudStream's numbers (`12`), older servers a string.
    static func versionText(_ value: Any?) -> String? {
        switch value {
        case let text as String: text
        case let number as NSNumber: number.stringValue
        default: nil
        }
    }

    private static func repo(_ item: Any) -> YorinServerRepo? {
        guard let o = item as? [String: Any], let url = o["url"] as? String else { return nil }
        let extensions = (o["extensions"] as? [Any] ?? []).compactMap { entry -> YorinServerExtension? in
            guard let e = entry as? [String: Any], let id = e["internalName"] as? String else { return nil }
            return YorinServerExtension(
                internalName: id, name: (e["name"] as? String) ?? id, version: versionText(e["version"]),
                installedVersion: versionText(e["installedVersion"]), error: e["error"] as? String,
                iconURL: (e["iconUrl"] as? String) ?? (e["icon"] as? String),
                language: e["language"] as? String,
                types: (e["tvTypes"] as? [String]) ?? (e["types"] as? [String]) ?? []
            )
        }
        return YorinServerRepo(url: url, name: (o["name"] as? String) ?? url, extensions: extensions)
    }
}
