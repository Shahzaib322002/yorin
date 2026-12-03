import Foundation
import Security

/// Sends one HTTP request. The app uses URLSession; tests use a fake that answers from a script.
protocol FriendsTransport: Sendable {
    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse)
}

struct URLSessionFriendsTransport: FriendsTransport {
    var session: URLSession = .shared

    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw FriendsError.invalidResponse }
        return (data, http)
    }
}

enum FriendsError: LocalizedError, Equatable {
    case notConfigured
    case notRegistered
    /// The refresh token was refused: the player has to register again.
    case sessionExpired
    case invalidResponse
    /// `code` is the body's machine code when it has one (`daily_limit`, `league_private`, …).
    case http(status: Int, message: String, code: String? = nil)

    /// Not on the League's allow-list (backend/README.md, "Lockdown"); the same words as Android.
    static let leaguePrivate = "This League is private. Ask the League's owner to add you."

    /// The allow-list said no: 403 from PostgREST and the functions, 400 or 403 (RLS) from Storage.
    static func isLeaguePrivate(status: Int, message: String, code: String?) -> Bool {
        code == "league_private"
            || ((status == 400 || status == 403) && message.localizedCaseInsensitiveContains("row-level security"))
            || (status == 403 && message.localizedCaseInsensitiveContains("private"))
    }

    var errorDescription: String? {
        switch self {
        case .notConfigured: "The Arena is not configured in this build."
        case .notRegistered: "You haven't joined the Arena yet."
        case .sessionExpired: "Your Arena session expired. Reset the player to sign in again."
        case .invalidResponse: "The Arena server sent something unexpected."
        case let .http(status, message, _):
            if status >= 500 {
                "The Arena server is having trouble (\(status)). Try again later."
            } else {
                message.isEmpty ? "The Arena server said no (\(status))." : message
            }
        }
    }
}

/// Where the session lives between launches.
protocol FriendsSessionStorage: Sendable {
    func load() -> FriendsSession?
    func save(_ session: FriendsSession)
    func clear()
}

/// The session in the Keychain, this device only. Each bundle ID has its own
/// Keychain, so each is its own player.
struct KeychainSessionStorage: FriendsSessionStorage {
    var service = "friends-league"
    var account = "session"

    private var query: [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
        ]
    }

    func load() -> FriendsSession? {
        var query = query
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess,
              let data = result as? Data else { return nil }
        return try? JSONDecoder().decode(FriendsSession.self, from: data)
    }

    func save(_ session: FriendsSession) {
        guard let data = try? JSONEncoder().encode(session) else { return }
        let attributes: [String: Any] = [
            kSecValueData as String: data,
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly,
        ]
        if SecItemUpdate(query as CFDictionary, attributes as CFDictionary) == errSecItemNotFound {
            SecItemAdd(query.merging(attributes) { $1 } as CFDictionary, nil)
        }
    }

    func clear() {
        SecItemDelete(query as CFDictionary)
    }
}

/// A session kept in memory, for tests and the demo.
final class MemorySessionStorage: FriendsSessionStorage, @unchecked Sendable {
    private let lock = NSLock()
    private var stored: FriendsSession?

    init(_ session: FriendsSession? = nil) {
        stored = session
    }

    func load() -> FriendsSession? {
        lock.withLock { stored }
    }

    func save(_ session: FriendsSession) {
        lock.withLock { stored = session }
    }

    func clear() {
        lock.withLock { stored = nil }
    }
}
