import Foundation
import Security

/// Where secret setting values go. The app uses the Keychain; tests use memory.
public protocol MediaSecretStore: Sendable {
    func secret(for account: String) -> String?
    func setSecret(_ value: String?, for account: String)
}

/// Generic-password Keychain items, service `media.settings`, readable after first unlock and
/// never synced (a free Apple ID has no iCloud Keychain entitlement anyway).
public struct KeychainSecretStore: MediaSecretStore {
    private let service: String

    public init(service: String = "media.settings") {
        self.service = service
    }

    public func secret(for account: String) -> String? {
        var query = baseQuery(account)
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var item: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &item) == errSecSuccess, let data = item as? Data else {
            return nil
        }
        return String(data: data, encoding: .utf8)
    }

    public func setSecret(_ value: String?, for account: String) {
        let query = baseQuery(account)
        SecItemDelete(query as CFDictionary)
        guard let value else { return }
        var attributes = query
        attributes[kSecValueData as String] = Data(value.utf8)
        attributes[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        SecItemAdd(attributes as CFDictionary, nil)
    }

    private func baseQuery(_ account: String) -> [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
        ]
    }
}

/// Secrets in memory, for tests and previews.
public final class InMemorySecretStore: MediaSecretStore, @unchecked Sendable {
    private let lock = NSLock()
    private var values: [String: String] = [:]

    public init() {}

    public func secret(for account: String) -> String? {
        lock.withLock { values[account] }
    }

    public func setSecret(_ value: String?, for account: String) {
        lock.withLock { values[account] = value }
    }
}

/// Per-source setting values. Plain values are JSON in `UserDefaults` under
/// `media.settings.<sourceID>`; secrets (`type: "secret"` or `secret: true`) go to the secret
/// store under `<sourceID>.<key>` and never touch `UserDefaults`.
///
/// `@unchecked` because `UserDefaults` is not marked `Sendable`; it is thread-safe.
public final class MediaSettingsStore: @unchecked Sendable {
    private let defaults: UserDefaults
    private let secrets: any MediaSecretStore

    public init(defaults: UserDefaults = .standard, secrets: any MediaSecretStore = KeychainSecretStore()) {
        self.defaults = defaults
        self.secrets = secrets
    }

    /// The values to inject as `__settings[id]`: stored plain values plus secrets for the keys
    /// `definitions` marks secret.
    public func values(for sourceID: Int64, definitions: [MediaSettingDef]) -> [String: JSONValue] {
        var values = plainValues(for: sourceID)
        for definition in definitions where definition.isSecret {
            values[definition.key] = secrets.secret(for: account(sourceID, definition.key)).map(JSONValue.string)
        }
        return values
    }

    /// Stores (or with nil, clears) one value.
    public func set(_ value: JSONValue?, key: String, secret: Bool, for sourceID: Int64) {
        if secret {
            secrets.setSecret(value?.string, for: account(sourceID, key))
            var plain = plainValues(for: sourceID)
            if plain.removeValue(forKey: key) != nil {
                savePlain(plain, for: sourceID)
            }
            return
        }
        var plain = plainValues(for: sourceID)
        plain[key] = value
        savePlain(plain, for: sourceID)
    }

    /// Forgets every value of a source (on uninstall).
    public func removeAll(for sourceID: Int64, definitions: [MediaSettingDef]) {
        defaults.removeObject(forKey: defaultsKey(sourceID))
        for definition in definitions where definition.isSecret {
            secrets.setSecret(nil, for: account(sourceID, definition.key))
        }
    }

    /// A one-off flag in the same `UserDefaults` (the manager's "default repo added").
    func flag(_ key: String) -> Bool {
        defaults.bool(forKey: key)
    }

    func setFlag(_ key: String) {
        defaults.set(true, forKey: key)
    }

    private func plainValues(for sourceID: Int64) -> [String: JSONValue] {
        guard let text = defaults.string(forKey: defaultsKey(sourceID)),
              let object = try? JSONValue.parse(text).object
        else { return [:] }
        return object
    }

    private func savePlain(_ values: [String: JSONValue], for sourceID: Int64) {
        if values.isEmpty {
            defaults.removeObject(forKey: defaultsKey(sourceID))
        } else {
            defaults.set(JSONValue.object(values).jsonString, forKey: defaultsKey(sourceID))
        }
    }

    private func defaultsKey(_ sourceID: Int64) -> String {
        "media.settings.\(sourceID)"
    }

    private func account(_ sourceID: Int64, _ key: String) -> String {
        "\(sourceID).\(key)"
    }
}
