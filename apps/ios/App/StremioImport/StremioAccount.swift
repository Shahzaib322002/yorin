import Foundation
import MediaCore
import Observation

/// The linked Stremio account: the session key (Keychain, this device only, never in backups or sync), the
/// account's email and when the last import happened (small settings), and the change time the last import reached.
@MainActor
@Observable
final class StremioAccount {
    static let shared = StremioAccount()

    enum Keys {
        static let authKey = "stremio.account.authKey"
        static let email = "stremio_import_email"
        static let lastMtime = "stremio_import_last_mtime"
        static let lastImportAt = "stremio_import_last_at"
    }

    private let defaults: UserDefaults
    private(set) var isConnected: Bool
    private(set) var email: String?
    private(set) var lastImportAt: Date?

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        isConnected = Keychain.get(Keys.authKey) != nil
        email = defaults.string(forKey: Keys.email)
        let stamp = defaults.double(forKey: Keys.lastImportAt)
        lastImportAt = stamp > 0 ? Date(timeIntervalSince1970: stamp) : nil
    }

    var authKey: String? {
        Keychain.get(Keys.authKey)
    }

    /// Milliseconds of the newest Stremio change the last import read; nil before the first import.
    var lastMtime: Int64? {
        defaults.object(forKey: Keys.lastMtime) as? Int64
    }

    func connect(authKey: String, email: String) {
        Keychain.set(authKey, for: Keys.authKey, thisDeviceOnly: true)
        defaults.set(email, forKey: Keys.email)
        isConnected = true
        self.email = email
    }

    func imported(mtime: Int64?, at date: Date = .now) {
        if let mtime {
            defaults.set(mtime, forKey: Keys.lastMtime)
        }
        defaults.set(date.timeIntervalSince1970, forKey: Keys.lastImportAt)
        lastImportAt = date
    }

    /// Forgets the session and what the last import reached, so another account starts from scratch.
    func forget() {
        Keychain.set(nil, for: Keys.authKey)
        for key in [Keys.email, Keys.lastMtime, Keys.lastImportAt] {
            defaults.removeObject(forKey: key)
        }
        isConnected = false
        email = nil
        lastImportAt = nil
    }

    #if DEBUG
        /// Shows the signed-in state without a key, for screenshots.
        func demoConnected(_ connected: Bool) {
            isConnected = connected
            email = connected ? "you@example.com" : nil
            lastImportAt = connected ? Calendar.current.date(bySettingHour: 14, minute: 20, second: 0, of: .now) : nil
        }
    #endif
}
