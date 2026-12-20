import Foundation

/// A JSON value from Stremio, handed across actors as read.
public struct StremioRawJSON: @unchecked Sendable {
    public let value: Any

    public init(_ value: Any) {
        self.value = value
    }
}

public enum StremioAccountError: Error, Sendable, Equatable, LocalizedError {
    /// The session was ended on Stremio's side (or the key is wrong): sign in again.
    case sessionEnded
    /// The link code ran out (10 minutes) or was refused.
    case codeExpired
    case offline
    case unreachable
    /// Stremio answered with an error.
    case api(String)

    public var errorDescription: String? {
        switch self {
        case .sessionEnded: "Your Stremio session ended. Sign in again."
        case .codeExpired: "The code expired."
        case .offline: "You're offline. Check your connection and try again."
        case .unreachable: "Stremio couldn't be reached. Try again in a moment."
        case let .api(message): message
        }
    }
}

/// One library item as read, with the name and time it had even when it is skipped.
public struct StremioFetchedItem: Sendable {
    public var item: StremioImportRules.Item
    public var name: String?
    public var mtime: Int64?
}

/// A code to show: the user enters it on stremio.com.
public struct StremioLinkCode: Sendable, Equatable {
    public var code: String
    public var link: String

    public init(code: String, link: String) {
        self.code = code
        self.link = link
    }
}

/// What the import needs from Stremio's account API; the real one is `StremioAccountClient`, tests and debug builds
/// use stubs. Read-only: the only writes are the link code and `logout`.
public protocol StremioAccountAPI: Sendable {
    func createLink() async throws -> StremioLinkCode
    /// The session key once the code is confirmed; nil while the user has not confirmed yet.
    func readLink(code: String) async throws -> String?
    func email(authKey: String) async throws -> String
    /// Every library item the first time (`since` nil), else only items changed after `since`.
    func libraryItems(authKey: String, since: Int64?) async throws -> [StremioFetchedItem]
    func addonCollection(authKey: String) async throws -> StremioRawJSON
    func logout(authKey: String) async
}

/// Stremio's API (`docs/stremio-import.md`, "Logic"): link code on `link.stremio.com`, the rest on `api.strem.io`.
public struct StremioAccountClient: StremioAccountAPI {
    public static let linkBase = "https://link.stremio.com/api/v2"
    public static let apiBase = "https://api.strem.io/api"
    /// `datastoreGet` takes this many ids at a time.
    static let chunk = 200

    private let http: any MediaHTTP

    public init(http: any MediaHTTP) {
        self.http = http
    }

    // MARK: Link

    public func createLink() async throws -> StremioLinkCode {
        let root = try await get("\(Self.linkBase)/create?type=Create")
        guard let result = root["result"] as? [String: Any], let code = result["code"] as? String, !code.isEmpty else {
            throw StremioAccountError.api("Stremio didn't give a code.")
        }
        let link = result["link"] as? String ?? "https://link.stremio.com/"
        return StremioLinkCode(code: code, link: link)
    }

    public func readLink(code: String) async throws -> String? {
        let escaped = code.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? code
        let root = try await get("\(Self.linkBase)/read?type=Read&code=\(escaped)")
        if let error = root["error"] as? [String: Any] {
            // 101: not confirmed yet. Anything else ends the attempt.
            if (error["code"] as? NSNumber)?.intValue == 101 {
                return nil
            }
            throw StremioAccountError.codeExpired
        }
        let result = root["result"] as? [String: Any]
        guard let key = (result?["authKey"] ?? result?["auth_key"]) as? String, !key.isEmpty else { return nil }
        return key
    }

    // MARK: Account

    public func email(authKey: String) async throws -> String {
        let result = try await call("getUser", ["type": "GetUser", "authKey": authKey])
        return ((result as? [String: Any])?["email"] as? String) ?? ""
    }

    public func libraryItems(authKey: String, since: Int64?) async throws -> [StremioFetchedItem] {
        var raw: [Any] = []
        if let since {
            let meta = try await call(
                "datastoreMeta", ["type": "DatastoreMeta", "authKey": authKey, "collection": "libraryItem"]
            )
            let changed = (meta as? [Any] ?? []).compactMap { pair -> String? in
                guard let pair = pair as? [Any], pair.count >= 2, let id = pair[0] as? String else { return nil }
                let time = (pair[1] as? NSNumber)?.int64Value ?? Lenient.time(pair[1])
                return time.map { $0 > since } ?? true ? id : nil
            }
            for start in stride(from: 0, to: changed.count, by: Self.chunk) {
                let ids = Array(changed[start ..< min(start + Self.chunk, changed.count)])
                let part = try await call("datastoreGet", [
                    "type": "DatastoreGet", "authKey": authKey, "collection": "libraryItem", "ids": ids, "all": false,
                ])
                raw += part as? [Any] ?? []
            }
        } else {
            let all = try await call("datastoreGet", [
                "type": "DatastoreGet", "authKey": authKey, "collection": "libraryItem", "ids": [String](), "all": true,
            ])
            raw = all as? [Any] ?? []
        }
        return raw.map { element in
            let object = element as? [String: Any]
            return StremioFetchedItem(
                item: StremioImportRules.classify(element),
                name: (object?["name"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? (object?["_id"] as? String),
                mtime: Lenient.time(object?["_mtime"])
            )
        }
    }

    public func addonCollection(authKey: String) async throws -> StremioRawJSON {
        let result = try await call("addonCollectionGet", [
            "type": "AddonCollectionGet", "authKey": authKey, "update": true,
        ])
        return StremioRawJSON(result ?? [:])
    }

    public func logout(authKey: String) async {
        _ = try? await call("logout", ["type": "Logout", "authKey": authKey])
    }

    // MARK: Transport

    private func get(_ url: String) async throws -> [String: Any] {
        let response: MediaHTTPResponse
        do {
            response = try await http.get(url, headers: [:])
        } catch {
            throw Self.map(error)
        }
        return try Self.object(response)
    }

    /// One `api.strem.io` call; the answer's `result`.
    private func call(_ method: String, _ body: [String: Any]) async throws -> Any? {
        let response: MediaHTTPResponse
        do {
            response = try await http.send(
                .post, "\(Self.apiBase)/\(method)",
                headers: ["Content-Type": "application/json"],
                body: JSONSerialization.data(withJSONObject: body)
            )
        } catch {
            throw Self.map(error)
        }
        let root = try Self.object(response)
        if let error = root["error"] {
            let text = ((error as? [
                String: Any
            ])?["message"] as? String) ?? (error as? String) ?? "Stremio refused the request."
            let code = ((error as? [String: Any])?["code"] as? NSNumber)?.intValue
            if code == 1 || text.lowercased().contains("session") {
                throw StremioAccountError.sessionEnded
            }
            throw StremioAccountError.api(text)
        }
        return root["result"]
    }

    private static func object(_ response: MediaHTTPResponse) throws -> [String: Any] {
        if response.status == 401 || response.status == 403 {
            throw StremioAccountError.sessionEnded
        }
        guard let root = (try? JSONSerialization.jsonObject(with: response.body)) as? [String: Any] else {
            throw StremioAccountError.unreachable
        }
        return root
    }

    private static func map(_ error: any Error) -> StremioAccountError {
        if error is CancellationError {
            return .unreachable
        }
        let code = (error as? URLError)?.code
        return code == .notConnectedToInternet || code == .networkConnectionLost ? .offline : .unreachable
    }
}

/// The link flow's polling: asks every `interval` until a key comes, the attempt ends or `timeout` passes.
public enum StremioLinking {
    public static let interval: Duration = .seconds(2)
    public static let timeout: Duration = .seconds(600)

    /// The session key; throws `codeExpired` when `timeout` passes first. Transient failures keep polling.
    public static func waitForKey(
        _ api: any StremioAccountAPI,
        code: String,
        interval: Duration = interval,
        timeout: Duration = timeout,
        sleep: @Sendable (Duration) async throws -> Void = { try await Task.sleep(for: $0) }
    ) async throws -> String {
        var waited: Duration = .zero
        while waited < timeout {
            do {
                if let key = try await api.readLink(code: code) {
                    return key
                }
            } catch StremioAccountError.codeExpired {
                throw StremioAccountError.codeExpired
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                // A dropped connection or a hiccup on Stremio's side: the next poll tries again.
            }
            try await sleep(interval)
            waited += interval
        }
        throw StremioAccountError.codeExpired
    }
}
