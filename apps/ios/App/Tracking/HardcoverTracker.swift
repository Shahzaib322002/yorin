import Foundation
import NovelCore
import Observation
import SwiftUI

/// The Hardcover login (books): the personal API token in the Keychain, never in a backup and never logged, with the
/// user's id and name next to it. There is no OAuth for apps like this one yet, so the user pastes a token from
/// hardcover.app/account/api (Settings › Tracking › Books).
final class HardcoverSessionStore: HardcoverSession, @unchecked Sendable {
    private static let tokenKey = "tracker.hardcover.token"
    private static let userKey = "hardcover_user_id"
    private static let nameKey = "hardcover_user_name"
    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    var token: String? {
        Keychain.get(Self.tokenKey).flatMap { $0.isEmpty ? nil : $0 }
    }

    var userID: Int64? {
        (defaults.object(forKey: Self.userKey) as? NSNumber)?.int64Value.nilIfNotPositive
    }

    var username: String {
        defaults.string(forKey: Self.nameKey) ?? ""
    }

    func save(token: String, userID: Int64, username: String) {
        Keychain.set(token, for: Self.tokenKey)
        defaults.set(userID, forKey: Self.userKey)
        defaults.set(username, forKey: Self.nameKey)
    }

    func clear() {
        Keychain.set(nil, for: Self.tokenKey)
        defaults.removeObject(forKey: Self.userKey)
        defaults.removeObject(forKey: Self.nameKey)
    }
}

private extension Int64 {
    var nilIfNotPositive: Int64? {
        self > 0 ? self : nil
    }
}

/// Hardcover as the app holds it: the login and the api on it.
@MainActor
@Observable
final class HardcoverTracker {
    private(set) var isLoggedIn: Bool
    private(set) var username: String

    @ObservationIgnored private let store = HardcoverSessionStore()
    @ObservationIgnored private(set) lazy var api = HardcoverAPI(session: store, transport: Self.live)

    init() {
        isLoggedIn = store.token != nil
        username = store.username
    }

    /// Checks a pasted token with `me` and keeps it with the user's id and name.
    func logIn(token: String) async throws {
        try await api.login(token)
        isLoggedIn = store.token != nil
        username = store.username
    }

    func logOut() {
        store.clear()
        isLoggedIn = false
        username = ""
    }

    /// One GraphQL request with the token: a generic User-Agent, no cookies, nothing logged.
    static let live: HardcoverTransport = { token, query, variables in
        guard let url = URL(string: Hardcover.api) else { throw HardcoverError.api("Bad address.") }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue(Hardcover.userAgent, forHTTPHeaderField: "User-Agent")
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        let quoted = try JSONSerialization.data(withJSONObject: query, options: [.fragmentsAllowed])
        request.httpBody = Data("{\"query\":".utf8) + quoted + Data(",\"variables\":".utf8)
            + Data(variables.utf8) + Data("}".utf8)
        let (data, response) = try await HardcoverTracker.session.data(for: request)
        return try Hardcover.judge(status: (response as? HTTPURLResponse)?.statusCode ?? 0, body: data)
    }

    private static let session: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 30
        config.httpCookieStorage = nil
        config.httpShouldSetCookies = false
        return URLSession(configuration: config)
    }()
}
