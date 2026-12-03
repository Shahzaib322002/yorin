import Foundation
import MangaCore

/// What every source is built with: the shared network session, the cookie store, where settings
/// live, and whether rate limits apply. The app uses `.live`; tests swap in stubs.
///
/// `@unchecked` only because `UserDefaults` is not marked `Sendable`; Apple documents it as
/// thread-safe, and every other property is immutable and `Sendable`.
public struct SourceEnvironment: @unchecked Sendable {
    public let session: URLSession
    public let cookieStorage: HTTPCookieStorage
    public let defaults: UserDefaults
    /// User agent for sources that do not set their own.
    public let userAgent: String
    /// `false` only in tests, so fixtures do not wait out a site's rate limit.
    public let rateLimitsEnabled: Bool
    /// Gets past Cloudflare checks; nil in tests and previews.
    public let challengeSolver: (any ChallengeSolver)?
    /// Runs pages in a browser for extensions that need it; nil in tests and previews.
    public let webViewRunner: (any WebViewRunner)?
    /// The in-app browser's User-Agent per site; nil in tests and previews.
    public let browserUserAgents: WebViewUserAgents?
    /// Sends requests from inside the in-app browser for sites that only let it through; nil in
    /// tests and previews.
    public let browserTransport: (any BrowserTransport)?
    /// Hosts whose requests go through `browserTransport`.
    public let browserRouting: BrowserRouting?

    public init(
        session: URLSession = HTTPClient.sharedSession,
        cookieStorage: HTTPCookieStorage = .shared,
        defaults: UserDefaults = .standard,
        userAgent: String = HTTPClient.defaultUserAgent,
        rateLimitsEnabled: Bool = true,
        challengeSolver: (any ChallengeSolver)? = nil,
        webViewRunner: (any WebViewRunner)? = nil,
        browserUserAgents: WebViewUserAgents? = nil,
        browserTransport: (any BrowserTransport)? = nil,
        browserRouting: BrowserRouting? = nil
    ) {
        self.browserUserAgents = browserUserAgents
        self.browserTransport = browserTransport
        self.browserRouting = browserRouting
        self.challengeSolver = challengeSolver
        self.webViewRunner = webViewRunner
        self.session = session
        self.cookieStorage = cookieStorage
        self.defaults = defaults
        self.userAgent = userAgent
        self.rateLimitsEnabled = rateLimitsEnabled
    }

    public static let live = SourceEnvironment()

    /// A client for one source, like keiyoushi's `KeiSource.client` built by `configureClient()`.
    ///
    /// - Parameters:
    ///   - site: the source's base URL. Browser-style `Fetch` headers treat it as the page the
    ///     request comes from, unless the request says otherwise.
    ///   - userAgent: overrides the environment's user agent, as some sources do upstream.
    public func makeClient(
        site: URL?,
        userAgent: String? = nil,
        headers: [String: String] = [:],
        rateLimits: [RateLimitRule] = [],
        cookies: [CookieRule] = []
    ) -> HTTPClient {
        HTTPClient(
            session: session,
            cookieStorage: cookieStorage,
            userAgent: userAgent ?? self.userAgent,
            headers: headers,
            rateLimits: rateLimitsEnabled ? rateLimits : [],
            cookies: cookies,
            site: site,
            challengeSolver: challengeSolver,
            browserUserAgents: browserUserAgents,
            browserTransport: browserTransport,
            browserRouting: browserRouting
        )
    }

    public func preferences(for sourceID: Int64) -> SourcePreferences {
        SourcePreferences(sourceID: sourceID, defaults: defaults)
    }
}

/// One source's settings. Replaces the `SharedPreferences` upstream gets from
/// `getPreferencesLazy()`. Keys are stored as `source_<id>_<key>`, so sources never collide.
public struct SourcePreferences: @unchecked Sendable {
    // UserDefaults is thread-safe; it is only not marked Sendable on older SDKs.
    public let sourceID: Int64
    private let defaults: UserDefaults

    public init(sourceID: Int64, defaults: UserDefaults) {
        self.sourceID = sourceID
        self.defaults = defaults
    }

    public func storageKey(_ key: String) -> String {
        "source_\(sourceID)_\(key)"
    }

    public func bool(_ key: String, default defaultValue: Bool) -> Bool {
        defaults.object(forKey: storageKey(key)) as? Bool ?? defaultValue
    }

    public func string(_ key: String, default defaultValue: String) -> String {
        defaults.string(forKey: storageKey(key)) ?? defaultValue
    }

    public func stringSet(_ key: String, default defaultValue: Set<String>) -> Set<String> {
        (defaults.stringArray(forKey: storageKey(key))).map(Set.init) ?? defaultValue
    }

    public func set(_ value: Bool, for key: String) {
        defaults.set(value, forKey: storageKey(key))
    }

    public func set(_ value: String, for key: String) {
        defaults.set(value, forKey: storageKey(key))
    }

    public func set(_ value: Set<String>, for key: String) {
        defaults.set(value.sorted(), forKey: storageKey(key))
    }

    public func removeValue(for key: String) {
        defaults.removeObject(forKey: storageKey(key))
    }

    /// Current value of a setting as the form shows it, falling back to its default.
    public func value(of preference: SourcePreference) -> SourcePreferenceValue {
        switch preference {
        case let .toggle(key, _, _, defaultValue): .bool(bool(key, default: defaultValue))
        case let .list(key, _, _, defaultValue), let .text(key, _, _, defaultValue):
            .string(string(key, default: defaultValue))
        case let .multiSelect(key, _, _, _, defaultValue): .stringSet(stringSet(key, default: defaultValue))
        }
    }
}

public enum SourcePreferenceValue: Sendable, Hashable {
    case bool(Bool)
    case string(String)
    case stringSet(Set<String>)
}
