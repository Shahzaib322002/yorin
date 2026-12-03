import Foundation

/// Sends a request from inside the in-app browser (a hidden WKWebView with the browser's cookie
/// store), for sites whose Cloudflare clearance only works there. The user still passes the check
/// in the visible WebView; this only reuses that browser session. The app implements it with
/// WebKit; the runtime decides when to use it (`BrowserRoute`).
public protocol BrowserTransport: Sendable {
    /// Fetches `request.url` from a page at the first of `request.origins` that works, with the
    /// browser's cookies. Throws `BrowserTransportError`.
    func send(_ request: BrowserRequest) async throws -> BrowserResponse
}

public struct BrowserRequest: Sendable, Equatable {
    public var url: URL
    public var method: String
    /// Headers a page's `fetch` may set (see `BrowserRoute.browserHeaders`).
    public var headers: [String: String]
    public var body: Data?
    /// Pages to fetch from, in order of preference: the next one is tried when a fetch from one
    /// fails outright (a CORS refusal, say), never after a response.
    public var origins: [URL]
    /// Sent as the request's `Referer` when it is on the page's origin (a page cannot claim another).
    public var referrer: String?
    /// The browser's User-Agent for the site, which its clearance cookie is tied to.
    public var userAgent: String?
    public var timeout: Duration

    public init(
        url: URL,
        method: String = "GET",
        headers: [String: String] = [:],
        body: Data? = nil,
        origins: [URL],
        referrer: String? = nil,
        userAgent: String? = nil,
        timeout: Duration = .seconds(30)
    ) {
        self.url = url
        self.method = method
        self.headers = headers
        self.body = body
        self.origins = origins
        self.referrer = referrer
        self.userAgent = userAgent
        self.timeout = timeout
    }
}

public struct BrowserResponse: Sendable, Equatable {
    public var status: Int
    /// Final URL after redirects.
    public var url: URL
    /// Response headers the page can read (all of them on its own origin).
    public var headers: [String: String]
    public var body: Data

    public init(status: Int, url: URL, headers: [String: String], body: Data) {
        self.status = status
        self.url = url
        self.headers = headers
        self.body = body
    }

    public var httpResponse: HTTPURLResponse? {
        HTTPURLResponse(url: url, statusCode: status, httpVersion: "HTTP/1.1", headerFields: headers)
    }
}

public enum BrowserTransportError: Error, Equatable, Sendable, LocalizedError {
    /// The page itself is behind the check: the user has to pass it in the WebView again.
    case challenge(url: URL)
    /// The fetch did not produce a response (network error, CORS refusal, page did not load).
    case failed(String)
    case timedOut

    public var errorDescription: String? {
        switch self {
        case let .challenge(url): "\(url.host ?? "The site") is showing a Cloudflare check in the browser."
        case let .failed(reason): "Browser request failed: \(reason)"
        case .timedOut: "Browser request timed out."
        }
    }
}

/// Hosts whose requests go through the browser (`BrowserTransport`) because a direct request was
/// still challenged after the user passed the check in the WebView. Saved, so the next launch
/// does not first spend a challenged request finding out again.
///
/// `@unchecked` because `UserDefaults` is not marked `Sendable`; it is thread-safe, and the set is
/// behind a lock.
public final class BrowserRouting: @unchecked Sendable {
    public static let shared = BrowserRouting(defaults: .standard)

    private static let key = "browser_routed_hosts"
    private let defaults: UserDefaults?
    private let lock = NSLock()
    private var hosts: Set<String>

    /// - Parameter defaults: where the set is saved; nil keeps it in memory (tests).
    public init(defaults: UserDefaults? = nil) {
        self.defaults = defaults
        hosts = Set(defaults?.stringArray(forKey: Self.key) ?? [])
    }

    public func isRouted(_ host: String) -> Bool {
        lock.withLock { hosts.contains(host.lowercased()) }
    }

    public func route(_ host: String) {
        let host = host.lowercased()
        guard !host.isEmpty else { return }
        let snapshot: [String]? = lock.withLock {
            guard hosts.insert(host).inserted else { return nil }
            return hosts.sorted()
        }
        if let snapshot {
            defaults?.set(snapshot, forKey: Self.key)
        }
    }

    public func unroute(_ host: String) {
        let snapshot = lock.withLock {
            hosts.remove(host.lowercased())
            return hosts.sorted()
        }
        defaults?.set(snapshot, forKey: Self.key)
    }

    public func removeAll() {
        lock.withLock { hosts = [] }
        defaults?.removeObject(forKey: Self.key)
    }
}

/// When a request goes through the browser, and how. Pure, so the decisions are testable.
public enum BrowserRoute {
    /// Straight to the browser: the host was routed before.
    public static func startsInBrowser(host: String, routing: BrowserRouting?, hasTransport: Bool) -> Bool {
        hasTransport && (routing?.isRouted(host) ?? false)
    }

    /// After a direct request was challenged: only once the user has opened the site in the
    /// WebView (its User-Agent was recorded), since before that the browser has no clearance
    /// either and the user has to be sent to the WebView anyway.
    public static func retriesInBrowser(host: String, userAgents: WebViewUserAgents?, hasTransport: Bool) -> Bool {
        hasTransport && userAgents?.userAgent(forHost: host) != nil
    }

    /// Pages to fetch `url` from. A host on the source's own site (an API subdomain) is asked
    /// from the site's main origin first, which its CORS normally allows and which sends the
    /// `Origin` the API expects; then from the host's own origin, which needs no CORS at all.
    /// Another site's host (a CDN, a different API domain) is asked from its own origin only:
    /// cookies would not go to it from a different site.
    public static func origins(for url: URL, site: URL?) -> [URL] {
        guard let own = origin(of: url) else { return [] }
        guard let site, let main = origin(of: site), main != own,
              let host = url.host?.lowercased(), let siteHost = site.host?.lowercased(),
              sameSite(host, siteHost) else { return [own] }
        return [main, own]
    }

    /// Whether two hosts are on the same site: one is the other or a subdomain of it, or both are
    /// subdomains of the site's domain without `www.`.
    static func sameSite(_ first: String, _ second: String) -> Bool {
        func bare(_ host: String) -> String {
            host.hasPrefix("www.") ? String(host.dropFirst(4)) : host
        }
        let (first, second) = (bare(first), bare(second))
        return first == second || first.hasSuffix(".\(second)") || second.hasSuffix(".\(first)")
    }

    /// `scheme://host[:port]/`.
    public static func origin(of url: URL) -> URL? {
        guard let scheme = url.scheme, let host = url.host else { return nil }
        let port = url.port.map { ":\($0)" } ?? ""
        return URL(string: "\(scheme)://\(host)\(port)/")
    }

    /// Headers a page's `fetch` cannot set (the browser sets them itself, or drops the request).
    /// `Referer` goes in `BrowserRequest.referrer` instead.
    static let forbiddenHeaders: Set<String> = [
        "accept-charset", "accept-encoding", "access-control-request-headers",
        "access-control-request-method", "connection", "content-length", "cookie", "cookie2",
        "date", "dnt", "expect", "host", "keep-alive", "origin", "referer", "set-cookie", "te",
        "trailer", "transfer-encoding", "upgrade", "user-agent", "via",
    ]

    /// `headers` without the ones `fetch` refuses (`forbiddenHeaders`, `Sec-*`, `Proxy-*`).
    public static func browserHeaders(_ headers: [String: String]) -> [String: String] {
        headers.filter { name, _ in
            let name = name.lowercased()
            return !forbiddenHeaders.contains(name) && !name.hasPrefix("sec-") && !name.hasPrefix("proxy-")
        }
    }

    /// The browser request for an already prepared `URLRequest` (default headers added).
    public static func request(
        for prepared: URLRequest,
        site: URL?,
        userAgents: WebViewUserAgents?
    ) -> BrowserRequest? {
        guard let url = prepared.url else { return nil }
        let timeout = prepared.timeoutInterval > 0 && prepared.timeoutInterval < 300
            ? Duration.seconds(prepared.timeoutInterval) : .seconds(30)
        return BrowserRequest(
            url: url,
            method: prepared.httpMethod ?? "GET",
            headers: browserHeaders(prepared.allHTTPHeaderFields ?? [:]),
            body: prepared.httpBody,
            origins: origins(for: url, site: site),
            referrer: prepared.value(forHTTPHeaderField: "Referer"),
            userAgent: url.host.flatMap { userAgents?.userAgent(forHost: $0) },
            timeout: timeout
        )
    }
}
