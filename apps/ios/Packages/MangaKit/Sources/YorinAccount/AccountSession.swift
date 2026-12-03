import CryptoKit
import Foundation
import Security

/// Where the app's Yorin account lives: the `yorin` project's URL and publishable key (public by design, read
/// from the Info.plist keys `YorinAccountURL` and `YorinAccountKey`, set in `Config/Account.xcconfig`) and the
/// OAuth redirect.
public struct AccountConfig: Sendable, Equatable {
    public var baseURL: URL
    public var key: String
    public var redirect: URL

    public static let redirectScheme = "yorin"
    public static let defaultRedirect = URL(string: "yorin://auth-callback")!

    public init(baseURL: URL, key: String, redirect: URL = AccountConfig.defaultRedirect) {
        self.baseURL = baseURL
        self.key = key
        self.redirect = redirect
    }

    /// From the bundle's Info.plist; nil while the keys are empty.
    public static func fromBundle(_ bundle: Bundle = .main) -> AccountConfig? {
        guard var text = bundle.object(forInfoDictionaryKey: "YorinAccountURL") as? String,
              let key = bundle.object(forInfoDictionaryKey: "YorinAccountKey") as? String,
              !text.isEmpty, !key.isEmpty, !text.hasPrefix("$(")
        else { return nil }
        // `//` starts a comment in an xcconfig, so a bare host gets its scheme here.
        if !text.contains("://") {
            text = "https://" + text
        }
        guard let url = URL(string: text) else { return nil }
        return AccountConfig(baseURL: url, key: key)
    }
}

/// A signed-in session. Only ever stored in the Keychain (`KeychainTokenStore`).
public struct AccountSession: Codable, Sendable, Equatable {
    public var accessToken: String
    public var refreshToken: String
    public var expiresAt: Date
    public var userID: String
    public var email: String?
    /// The Google or Discord name and picture, the profile's defaults.
    public var providerName: String?
    public var providerAvatar: String?

    public init(
        accessToken: String,
        refreshToken: String,
        expiresAt: Date,
        userID: String,
        email: String? = nil,
        providerName: String? = nil,
        providerAvatar: String? = nil
    ) {
        self.accessToken = accessToken
        self.refreshToken = refreshToken
        self.expiresAt = expiresAt
        self.userID = userID
        self.email = email
        self.providerName = providerName
        self.providerAvatar = providerAvatar
    }
}

/// Keeps the session between launches.
public protocol TokenStore: Sendable {
    func load() -> AccountSession?
    func save(_ session: AccountSession?)
}

/// The session in the Keychain, readable after the first unlock (sync can run when the app wakes), never synced
/// to iCloud Keychain.
public struct KeychainTokenStore: TokenStore {
    public let service: String
    public let account: String

    public init(service: String = (Bundle.main.bundleIdentifier ?? "Yorin") + ".account", account: String = "session") {
        self.service = service
        self.account = account
    }

    private var query: [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
        ]
    }

    public func load() -> AccountSession? {
        var query = query
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: AnyObject?
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess, let data = result as? Data else {
            return nil
        }
        return try? JSONDecoder().decode(AccountSession.self, from: data)
    }

    public func save(_ session: AccountSession?) {
        SecItemDelete(query as CFDictionary)
        guard let session, let data = try? JSONEncoder().encode(session) else { return }
        var item = query
        item[kSecValueData as String] = data
        item[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        SecItemAdd(item as CFDictionary, nil)
    }
}

/// A session kept in memory only (tests, previews).
public final class MemoryTokenStore: TokenStore, @unchecked Sendable {
    private let lock = NSLock()
    private var session: AccountSession?

    public init(_ session: AccountSession? = nil) {
        self.session = session
    }

    public func load() -> AccountSession? {
        lock.withLock { session }
    }

    public func save(_ session: AccountSession?) {
        lock.withLock { self.session = session }
    }
}

/// OAuth PKCE (RFC 7636) with S256.
public struct PKCE: Sendable, Equatable {
    public let verifier: String
    public let challenge: String

    public init(verifier: String) {
        self.verifier = verifier
        challenge = Self.challenge(for: verifier)
    }

    /// A fresh verifier: 32 random bytes, base64url (43 characters).
    public static func random() -> PKCE {
        var bytes = [UInt8](repeating: 0, count: 32)
        _ = SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes)
        return PKCE(verifier: base64URL(Data(bytes)))
    }

    public static func challenge(for verifier: String) -> String {
        base64URL(Data(SHA256.hash(data: Data(verifier.utf8))))
    }

    static func base64URL(_ data: Data) -> String {
        data.base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }
}

/// OAuth providers set up on the project.
public enum AccountProvider: String, Sendable, CaseIterable, Identifiable {
    case google, discord

    public var id: Self {
        self
    }

    public var title: String {
        switch self {
        case .google: "Google"
        case .discord: "Discord"
        }
    }
}
