import Foundation

/// The Basic auth header for covers on Suwayomi servers: the cover loader only knows a URL, so it asks here which
/// server (if any) the URL belongs to. Holds headers in memory only; the app fills it from the Keychain.
public final class SuwayomiImageAuth: @unchecked Sendable {
    public static let shared = SuwayomiImageAuth()

    private let lock = NSLock()
    /// Server base URL (`https://host/path`) → `Authorization` value.
    private var headers: [String: String] = [:]

    public init() {}

    public func set(_ headers: [String: String]) {
        lock.withLock { self.headers = headers }
    }

    /// The header for a URL on one of the servers: the URL must start with the base up to a path boundary.
    public func header(for url: String) -> String? {
        lock.withLock {
            headers.first { base, _ in Self.isUnder(url, base: base) }?.value
        }
    }

    static func isUnder(_ url: String, base: String) -> Bool {
        guard url.hasPrefix(base) else { return false }
        let rest = url.dropFirst(base.count)
        return rest.isEmpty || rest.hasPrefix("/") || rest.hasPrefix("?")
    }
}
