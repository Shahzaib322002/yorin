import Foundation

/// Gets past a bot check (Cloudflare) by loading the page in a real browser until it hands out
/// a clearance cookie. The app implements this with a WKWebView; the runtime only knows when to
/// call it. Mirrors J2K's `CloudflareInterceptor`.
public protocol ChallengeSolver: Sendable {
    /// Loads `url` with `userAgent` until a new clearance cookie is set, copies the browser's
    /// cookies into `cookieStorage`, and returns whether it succeeded.
    func solve(url: URL, userAgent: String, cookieStorage: HTTPCookieStorage) async -> Bool
}

public enum CloudflareChallenge {
    /// J2K's check: 403 or 503 from a Cloudflare server. Cloudflare also marks challenge pages
    /// with `cf-mitigated: challenge`.
    public static func isChallenge(_ response: HTTPURLResponse) -> Bool {
        guard [403, 503].contains(response.statusCode) else { return false }
        if response.value(forHTTPHeaderField: "cf-mitigated")?.lowercased() == "challenge" {
            return true
        }
        let server = (response.value(forHTTPHeaderField: "Server") ?? "").lowercased()
        return server == "cloudflare" || server == "cloudflare-nginx"
    }

    public static let clearanceCookie = "cf_clearance"

    /// A challenge, and not a hard block: `isChallenge(_:)` by status and server, unless the body is Cloudflare's own
    /// refusal page (`isBlockPage`), which no check can pass.
    public static func isChallenge(_ response: HTTPURLResponse, body: Data) -> Bool {
        guard isChallenge(response) else { return false }
        var headers: [String: String] = [:]
        if let mitigated = response.value(forHTTPHeaderField: "cf-mitigated") {
            headers["cf-mitigated"] = mitigated
        }
        return !isBlockPage(headers: headers, body: body)
    }

    /// Words only a refusal page has: Cloudflare's "Sorry, you have been blocked" (error 1020 and its siblings), which
    /// is a 403 from a Cloudflare server like a check but has no script, no clearance and no way past.
    static let blockMarkers = [
        "sorry, you have been blocked", "you are unable to access", "cf-error-details", "error code: 1020",
        "access denied | ",
    ]

    /// Whether an answer is a hard block: no `cf-mitigated: challenge` header, no check script, and a block page's
    /// wording. A real check (`just a moment`, `challenge-platform`) is never a block.
    public static func isBlockPage(headers: [String: String], body: Data) -> Bool {
        if headers.contains(where: { $0.key.lowercased() == "cf-mitigated" && $0.value.lowercased() == "challenge" }) {
            return false
        }
        let head = (String(bytes: body.prefix(16384), encoding: .utf8) ?? "").lowercased()
        if ["just a moment", "cf-chl", "challenge-platform", "turnstile"].contains(where: head.contains) {
            return false
        }
        return blockMarkers.contains(where: head.contains)
    }
}

/// The in-app browser's User-Agent for each site where the user opened it, so a source's
/// requests send the same User-Agent as the browser that passed a check: Cloudflare ties
/// `cf_clearance` to it. Mirrors J2K, whose WebView and network client share one User-Agent.
///
/// Saved in `UserDefaults`, like the cookies it goes with, which outlive the app.
/// `@unchecked` because `UserDefaults` is not marked `Sendable`; it is thread-safe, and the
/// table is behind a lock.
public final class WebViewUserAgents: @unchecked Sendable {
    public static let shared = WebViewUserAgents(defaults: .standard)

    private static let key = "webview_user_agents"
    private let defaults: UserDefaults?
    private let lock = NSLock()
    private var byHost: [String: String]

    /// - Parameter defaults: where the table is saved; nil keeps it in memory (tests).
    public init(defaults: UserDefaults? = nil) {
        self.defaults = defaults
        byHost = defaults?.dictionary(forKey: Self.key) as? [String: String] ?? [:]
    }

    /// Records the browser's User-Agent for `host` and its subdomains.
    public func set(_ userAgent: String, forHost host: String) {
        let host = Self.normalized(host)
        guard !host.isEmpty, !userAgent.isEmpty else { return }
        let snapshot = lock.withLock {
            byHost[host] = userAgent
            return byHost
        }
        defaults?.set(snapshot, forKey: Self.key)
    }

    /// The User-Agent recorded for `host`, or for the closest parent domain that has one.
    public func userAgent(forHost host: String) -> String? {
        var candidate = Self.normalized(host)
        return lock.withLock {
            while !candidate.isEmpty {
                if let userAgent = byHost[candidate] {
                    return userAgent
                }
                guard let dot = candidate.firstIndex(of: ".") else { return nil }
                candidate = String(candidate[candidate.index(after: dot)...])
            }
            return nil
        }
    }

    public func removeAll() {
        lock.withLock { byHost = [:] }
        defaults?.removeObject(forKey: Self.key)
    }

    private static func normalized(_ host: String) -> String {
        let lower = host.lowercased()
        return lower.hasPrefix("www.") ? String(lower.dropFirst(4)) : lower
    }
}

/// What the last challenged request to each host carried, so a check that is still failing
/// after the WebView says why: no clearance cookie was sent, or not the browser's User-Agent,
/// what the WebView had and whether it reached the app's cookie store, and how a request sent
/// from the browser itself went. Names only, never cookie values.
public final class ChallengeNotes: @unchecked Sendable {
    public static let shared = ChallengeNotes()

    /// What the in-app browser had for a site when it closed.
    public struct BrowserCookies: Sendable, Equatable {
        /// Names of the browser's cookies for the site.
        public var names: [String]
        /// Those the browser keeps in a storage partition (`Partitioned`, or WebKit's own).
        public var partitioned: [String]
        /// Those that did not show up in the app's cookie store for the site after copying.
        public var notCopied: [String]

        public init(names: [String], partitioned: [String] = [], notCopied: [String] = []) {
            self.names = names
            self.partitioned = partitioned
            self.notCopied = notCopied
        }
    }

    private let lock = NSLock()
    private var notes: [String: (hadClearance: Bool, browserUserAgent: Bool)] = [:]
    private var browserCookies: [String: BrowserCookies] = [:]
    /// How the last request sent from the browser went, when it did not work.
    private var browserFetches: [String: String] = [:]

    public init() {}

    public func recordBrowserCookies(_ names: [String], host: String) {
        recordBrowserCookies(BrowserCookies(names: names), host: host)
    }

    public func recordBrowserCookies(_ cookies: BrowserCookies, host: String) {
        lock.withLock { browserCookies[host.lowercased()] = cookies }
    }

    public func record(host: String, hadClearance: Bool, browserUserAgent: Bool) {
        lock.withLock { notes[host.lowercased()] = (hadClearance, browserUserAgent) }
    }

    /// `outcome` is why a request from the browser did not work; nil once one did.
    public func recordBrowserFetch(host: String, outcome: String?) {
        lock.withLock { browserFetches[host.lowercased()] = outcome }
    }

    /// Empty until the WebView was used for the site (no clearance, no browser User-Agent, no
    /// browser cookies and no browser request yet).
    public func note(for host: String) -> String {
        let host = host.lowercased()
        let (found, cookies, fetch) = lock.withLock { (notes[host], browserCookies[host], browserFetches[host]) }
        var parts: [String] = []
        if let found, found.hadClearance || found.browserUserAgent || cookies != nil {
            let cookie = found.hadClearance ? "clearance cookie sent" : "no clearance cookie"
            let agent = found.browserUserAgent ? "browser User-Agent" : "default User-Agent"
            parts.append("\(cookie), \(agent).")
        }
        if let cookies {
            if cookies.names.isEmpty {
                parts.append("WebView had no cookies.")
            } else {
                let names = cookies.names.map { cookies.partitioned.contains($0) ? "\($0) (partitioned)" : $0 }
                parts.append("WebView had: \(names.joined(separator: ", ")).")
            }
            if !cookies.notCopied.isEmpty {
                parts.append("Not copied to the app: \(cookies.notCopied.joined(separator: ", ")).")
            }
        }
        if let fetch {
            parts.append("Browser request: \(fetch).")
        }
        guard !parts.isEmpty else { return "" }
        return "\n(Still blocked after WebView: \(parts.joined(separator: " ")))"
    }
}
