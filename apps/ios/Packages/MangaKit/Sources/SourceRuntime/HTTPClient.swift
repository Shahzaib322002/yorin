import Foundation
import SwiftSoup

/// HTTP for sources. Replaces OkHttp plus keiyoushi's `get`/`post`, `rateLimit` and
/// `addCookie` helpers.
///
/// - **Cookies** live in one `HTTPCookieStorage` (by default `.shared`), so the WebView
///   challenge solver added in Phase 7 can copy clearance cookies into it. The client attaches
///   and stores cookies itself, including `Set-Cookie` on redirects, instead of leaving it to
///   URLSession, so the behaviour is explicit and testable.
/// - **Rate limits** are per client, like upstream's per-source `OkHttpClient`.
/// - **Headers**: `defaultHeaders` (with the User-Agent) apply to every request; headers set
///   on a request override them.
///
/// A source normally owns one client, built with its own rules and headers on top of the
/// shared session and cookie storage.
public final class HTTPClient: Sendable {
    /// Safari on iPhone. The WebView solver must send the same string, because clearance
    /// cookies are tied to the user agent.
    public static let defaultUserAgent =
        "Mozilla/5.0 (iPhone; CPU iPhone OS 18_6 like Mac OS X) AppleWebKit/605.1.15 "
            + "(KHTML, like Gecko) Version/26.0 Mobile/15E148 Safari/604.1"

    /// Session shared by all sources. Cookies are handled by `HTTPClient`, not by the session.
    public static let sharedSession: URLSession = {
        let configuration = URLSessionConfiguration.default
        configuration.httpShouldSetCookies = false
        configuration.httpCookieAcceptPolicy = .never
        configuration.timeoutIntervalForRequest = 30
        return URLSession(configuration: configuration)
    }()

    public let session: URLSession
    public let cookieStorage: HTTPCookieStorage
    public let defaultHeaders: [String: String]
    /// The source's base URL: the page browser-style requests are made from, unless they say otherwise.
    public let site: URL?
    public let acceptLanguage: String
    private let challengeSolver: (any ChallengeSolver)?
    /// The in-app browser's User-Agent per site, which replaces the default one for that site.
    let browserUserAgents: WebViewUserAgents?
    /// Sends requests from inside the in-app browser for sites where only it gets past the check.
    let browserTransport: (any BrowserTransport)?
    /// Which hosts go through `browserTransport`.
    let browserRouting: BrowserRouting?
    private let cookieRules: [CookieRule]
    private let rateLimiter: RateLimiter
    /// Set for clients that fetch addresses a third party chose (novel plugins): refused on the URL and on every
    /// redirect hop. Manga sources and user-added servers leave it nil.
    private let networkGuard: NetworkGuard?

    public init(
        session: URLSession = HTTPClient.sharedSession,
        cookieStorage: HTTPCookieStorage = .shared,
        userAgent: String = HTTPClient.defaultUserAgent,
        headers: [String: String] = [:],
        rateLimits: [RateLimitRule] = [],
        cookies: [CookieRule] = [],
        site: URL? = nil,
        acceptLanguage: String = Fetch.acceptLanguage(),
        challengeSolver: (any ChallengeSolver)? = nil,
        browserUserAgents: WebViewUserAgents? = nil,
        browserTransport: (any BrowserTransport)? = nil,
        browserRouting: BrowserRouting? = nil,
        networkGuard: NetworkGuard? = nil
    ) {
        self.networkGuard = networkGuard
        self.browserTransport = browserTransport
        self.browserRouting = browserTransport == nil ? browserRouting : browserRouting ?? BrowserRouting()
        self.challengeSolver = challengeSolver
        self.browserUserAgents = browserUserAgents
        self.session = session
        self.site = site
        self.acceptLanguage = acceptLanguage
        self.cookieStorage = cookieStorage
        defaultHeaders = headers.merging(["User-Agent": userAgent]) { custom, _ in custom }
        cookieRules = cookies
        rateLimiter = RateLimiter(rules: rateLimits)
        for rule in cookies {
            store(rule.cookies().map { ($0.key, $0.value) }, domain: rule.domain)
        }
    }

    // MARK: Requests

    /// Sends `request` and returns the whole response.
    ///
    /// - Parameters:
    ///   - fetch: adds the headers a browser would send for this kind of request.
    ///   - cookies: cookies that override stored ones for this request and are stored for the
    ///     request's host, like upstream's `addCookie`. Used by extensions, whose cookie rules
    ///     are evaluated in JavaScript.
    ///   - rateLimit: an extra limiter to wait for, besides the client's own rules. Used by
    ///     extensions, whose rule predicates are evaluated in JavaScript.
    ///   - ensureSuccess: when `true` (the default, as upstream), a status outside
    ///     200–299 throws `HTTPError.status`.
    public func send(
        _ request: URLRequest,
        fetch: Fetch? = nil,
        cookies: [(String, String)] = [],
        rateLimit: RateLimiter? = nil,
        ensureSuccess: Bool = true
    ) async throws -> HTTPResponse {
        guard let url = request.url else { throw HTTPError.invalidURL("") }
        try await networkGuard?.check(url)
        try await rateLimiter.acquire(for: url)
        try await rateLimit?.acquire(for: url)

        var request = request
        if !cookies.isEmpty, let host = url.host {
            store(cookies, domain: host)
        }
        fetch?.apply(to: &request, site: site, acceptLanguage: acceptLanguage)
        let prepared = prepare(request, overriding: cookies)
        let host = url.host ?? ""

        // A site that only lets the in-app browser through: ask from there. If the browser
        // cannot make the request at all, fall back to a direct one below.
        var triedBrowser = false
        if BrowserRoute.startsInBrowser(host: host, routing: browserRouting, hasTransport: browserTransport != nil) {
            triedBrowser = true
            if let response = try await sendInBrowser(prepared) {
                return try finish(response, url: url, ensureSuccess: ensureSuccess)
            }
        }

        var (data, http) = try await perform(prepared)
        if triedBrowser, !CloudflareChallenge.isChallenge(http, body: data) {
            // The browser could not make the request but a direct one gets through again.
            browserRouting?.unroute(host)
        }

        // A hard block page (Cloudflare's "Sorry, you have been blocked") is the answer: no check can pass it.
        if CloudflareChallenge.isChallenge(http, body: data) {
            if challengeSolver == nil {
                // Keep the clearance the user earned in the WebView (a stray challenged request
                // must not delete it) and note what was sent, for the error.
                noteChallenge(sent: prepared, url: url)
            }
            // Still challenged after the user passed the check in the WebView: the browser's
            // session works where its copied cookies do not, so send this host's requests there.
            let retries = BrowserRoute.retriesInBrowser(
                host: host,
                userAgents: browserUserAgents,
                hasTransport: browserTransport != nil
            )
            if !triedBrowser, retries, let response = try await sendInBrowser(prepared) {
                browserRouting?.route(host)
                return try finish(response, url: url, ensureSuccess: ensureSuccess)
            }
            (data, http) = try await solveChallenge(for: request, cookies: cookies)
        }

        return try finish((data, http), url: url, ensureSuccess: ensureSuccess)
    }

    /// What the challenged request carried (before the challenge's own cookies were stored).
    private func noteChallenge(sent: URLRequest, url: URL) {
        ChallengeNotes.shared.record(
            host: url.host ?? "",
            hadClearance: sent.value(forHTTPHeaderField: "Cookie")?
                .contains(CloudflareChallenge.clearanceCookie + "=") ?? false,
            browserUserAgent: url.host.flatMap { browserUserAgents?.userAgent(forHost: $0) } != nil
        )
    }

    /// A Cloudflare challenge: solve it in a browser once, then retry, as J2K's interceptor.
    /// Without a solver the challenge is the answer.
    private func solveChallenge(
        for request: URLRequest,
        cookies: [(String, String)]
    ) async throws -> (Data, HTTPURLResponse) {
        guard let url = request.url else { throw HTTPError.invalidURL("") }
        guard let challengeSolver else { throw HTTPError.challenge(url: url) }
        removeCookie(named: CloudflareChallenge.clearanceCookie, for: url)
        let userAgent = request.value(forHTTPHeaderField: "User-Agent") ?? defaultHeaders["User-Agent"] ?? ""
        guard await challengeSolver.solve(url: url, userAgent: userAgent, cookieStorage: cookieStorage) else {
            throw HTTPError.challenge(url: url)
        }
        let exchange = try await perform(prepare(request, overriding: cookies))
        if CloudflareChallenge.isChallenge(exchange.1, body: exchange.0) {
            throw HTTPError.challenge(url: url)
        }
        return exchange
    }

    private func finish(
        _ exchange: (Data, HTTPURLResponse),
        url: URL,
        ensureSuccess: Bool
    ) throws -> HTTPResponse {
        let (data, http) = exchange
        if ensureSuccess, !(200 ..< 300).contains(http.statusCode) {
            throw HTTPError.status(http.statusCode, url: http.url ?? url)
        }
        return HTTPResponse(data: data, response: http)
    }

    private func perform(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        let delegate = RedirectCookieDelegate(client: self, networkGuard: networkGuard)
        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await session.data(for: request, delegate: delegate)
        } catch {
            // A refused hop cancels the task; report the refusal, not the cancellation.
            throw delegate.refusal ?? error
        }
        if let refused = delegate.refusal {
            throw refused
        }
        guard let http = response as? HTTPURLResponse else { throw HTTPError.notHTTP }
        storeCookies(from: http)
        return (data, http)
    }

    private func removeCookie(named name: String, for url: URL) {
        for cookie in cookieStorage.cookies(for: url) ?? [] where cookie.name == name {
            cookieStorage.deleteCookie(cookie)
        }
    }

    public func get(
        _ url: URL,
        headers: [String: String] = [:],
        fetch: Fetch? = nil,
        ensureSuccess: Bool = true
    ) async throws -> HTTPResponse {
        try await send(Self.request(url, method: "GET", headers: headers), fetch: fetch, ensureSuccess: ensureSuccess)
    }

    public func get(
        _ string: String,
        headers: [String: String] = [:],
        fetch: Fetch? = nil,
        ensureSuccess: Bool = true
    ) async throws -> HTTPResponse {
        try await get(Self.url(string), headers: headers, fetch: fetch, ensureSuccess: ensureSuccess)
    }

    public func post(
        _ url: URL,
        headers: [String: String] = [:],
        body: Data?,
        contentType: String? = nil,
        ensureSuccess: Bool = true
    ) async throws -> HTTPResponse {
        var request = Self.request(url, method: "POST", headers: headers)
        request.httpBody = body
        if let contentType {
            request.setValue(contentType, forHTTPHeaderField: "Content-Type")
        }
        return try await send(request, ensureSuccess: ensureSuccess)
    }

    /// POSTs `fields` as `application/x-www-form-urlencoded`, in the given order.
    public func postForm(
        _ url: URL,
        headers: [String: String] = [:],
        fields: KeyValuePairs<String, String>,
        ensureSuccess: Bool = true
    ) async throws -> HTTPResponse {
        let body = fields
            .map { "\(Self.formEncode($0.key))=\(Self.formEncode($0.value))" }
            .joined(separator: "&")
        return try await post(
            url,
            headers: headers,
            body: Data(body.utf8),
            contentType: "application/x-www-form-urlencoded",
            ensureSuccess: ensureSuccess
        )
    }

    // MARK: Cookies

    /// Cookies stored for `url`, as name → value.
    public func cookies(for url: URL) -> [String: String] {
        Dictionary(
            (cookieStorage.cookies(for: url) ?? []).map { ($0.name, $0.value) },
            uniquingKeysWith: { _, last in last }
        )
    }

    /// Adds default headers and the `Cookie` header, and turns off URLSession's own cookie handling.
    /// After the user has opened a site in the in-app browser, its User-Agent replaces the default
    /// one there, so a clearance cookie from that browser stays valid; a User-Agent set on the
    /// request itself still wins.
    func prepare(_ request: URLRequest, overriding cookies: [(String, String)] = []) -> URLRequest {
        var request = request
        if request.value(forHTTPHeaderField: "User-Agent") == nil,
           let host = request.url?.host,
           let userAgent = browserUserAgents?.userAgent(forHost: host) {
            request.setValue(userAgent, forHTTPHeaderField: "User-Agent")
        }
        for (name, value) in defaultHeaders where request.value(forHTTPHeaderField: name) == nil {
            request.setValue(value, forHTTPHeaderField: name)
        }
        request.httpShouldHandleCookies = false
        if let url = request.url, let header = cookieHeader(
            for: url,
            existing: request.value(forHTTPHeaderField: "Cookie"),
            overriding: cookies
        ) {
            request.setValue(header, forHTTPHeaderField: "Cookie")
        }
        return request
    }

    /// Stored cookies, overridden by a `Cookie` header already on the request, overridden in turn by
    /// cookie rules, which always win as upstream's `addCookie` interceptor does.
    private func cookieHeader(
        for url: URL,
        existing: String?,
        overriding overrides: [(String, String)]
    ) -> String? {
        var pairs = OrderedPairs()
        for cookie in cookieStorage.cookies(for: url) ?? [] {
            pairs[cookie.name] = cookie.value
        }
        for part in (existing ?? "").split(separator: ";") {
            let pair = part.split(separator: "=", maxSplits: 1).map { $0.trimmingCharacters(in: .whitespaces) }
            if let name = pair.first, !name.isEmpty {
                pairs[name] = pair.count > 1 ? pair[1] : ""
            }
        }
        if let rule = cookieRules.first(where: { $0.applies(to: url) }) {
            // Read the provider once, so the stored cookies and the ones sent agree.
            let cookies = rule.cookies()
            store(cookies.map { ($0.key, $0.value) }, domain: rule.domain)
            for (name, value) in cookies {
                pairs[name] = value
            }
        }
        for (name, value) in overrides {
            pairs[name] = value
        }
        return pairs.isEmpty ? nil : pairs.header
    }

    private func store(_ cookies: [(String, String)], domain: String) {
        for (name, value) in cookies {
            // A leading dot makes the cookie apply to subdomains too, like upstream's `Domain=` attribute.
            // Without it HTTPCookie treats the cookie as host-only.
            let properties: [HTTPCookiePropertyKey: Any] = [
                .domain: ".\(domain)", .path: "/", .name: name, .value: value,
            ]
            if let cookie = HTTPCookie(properties: properties) {
                cookieStorage.setCookie(cookie)
            }
        }
    }

    func storeCookies(from response: HTTPURLResponse) {
        guard let url = response.url,
              let fields = response.allHeaderFields as? [String: String] else { return }
        let cookies = HTTPCookie.cookies(withResponseHeaderFields: fields, for: url)
        cookieStorage.setCookies(cookies, for: url, mainDocumentURL: nil)
    }

    // MARK: Helpers

    static func request(_ url: URL, method: String, headers: [String: String]) -> URLRequest {
        var request = URLRequest(url: url)
        request.httpMethod = method
        for (name, value) in headers {
            request.setValue(value, forHTTPHeaderField: name)
        }
        return request
    }

    static func url(_ string: String) throws -> URL {
        guard let url = URL(string: string), url.scheme != nil else { throw HTTPError.invalidURL(string) }
        return url
    }

    /// ASCII letters and digits plus `-._*`, which OkHttp's `FormBody` leaves unencoded.
    /// (`CharacterSet.alphanumerics` would also let non-ASCII letters through.)
    private static let formAllowed = CharacterSet(
        charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._*"
    )

    /// `application/x-www-form-urlencoded`, as OkHttp's `FormBody` does it.
    static func formEncode(_ string: String) -> String {
        (string.addingPercentEncoding(withAllowedCharacters: formAllowed) ?? string)
            .replacingOccurrences(of: "%20", with: "+")
    }
}

/// Cookies added to every request for `domain` and its subdomains. Mirrors keiyoushi's
/// `addCookie`. The values are read on each request, so they can come from settings.
public struct CookieRule: Sendable {
    public let domain: String
    public let cookies: @Sendable () -> KeyValuePairs<String, String>

    public init(domain: String, cookies: @escaping @Sendable () -> KeyValuePairs<String, String>) {
        self.domain = domain
        self.cookies = cookies
    }

    public init(domain: String, _ cookies: KeyValuePairs<String, String>) {
        self.init(domain: domain) { cookies }
    }

    func applies(to url: URL) -> Bool {
        guard let host = url.host else { return false }
        return host == domain || host.hasSuffix(".\(domain)")
    }
}

/// A completed HTTP exchange.
public struct HTTPResponse: Sendable {
    public let data: Data
    public let response: HTTPURLResponse

    public var statusCode: Int {
        response.statusCode
    }

    /// Final URL after redirects.
    public var url: URL? {
        response.url
    }

    /// Body decoded with the charset the server declared, falling back to UTF-8, then Latin-1.
    public var text: String {
        if let name = response.textEncodingName {
            let cfEncoding = CFStringConvertIANACharSetNameToEncoding(name as CFString)
            if cfEncoding != kCFStringEncodingInvalidId {
                let encoding = String.Encoding(rawValue: CFStringConvertEncodingToNSStringEncoding(cfEncoding))
                if let text = String(data: data, encoding: encoding) {
                    return text
                }
            }
        }
        // Latin-1 maps every byte, so it never fails.
        return String(data: data, encoding: .utf8) ?? String(data: data, encoding: .isoLatin1) ?? ""
    }

    /// Parses the body as HTML. Relative links resolve against the final URL, as Jsoup's `asJsoup()`.
    public func document() throws -> Document {
        try SourceRuntime.parse(html: text, baseURI: url?.absoluteString ?? "")
    }

    public func json<T: Decodable>(_: T.Type = T.self, decoder: JSONDecoder = JSONDecoder()) throws -> T {
        try decoder.decode(T.self, from: data)
    }
}

public enum HTTPError: Error, Equatable, Sendable, LocalizedError {
    case status(Int, url: URL)
    case invalidURL(String)
    case notHTTP
    /// A bot check the app could not get past automatically.
    case challenge(url: URL)

    public var errorDescription: String? {
        switch self {
        case let .status(code, url): "HTTP \(code) from \(url.host ?? url.absoluteString)"
        case let .invalidURL(string): "Invalid URL: \(string)"
        case .notHTTP: "The server's response was not HTTP."
        case let .challenge(url):
            "\(url.host ?? "The site") is showing a Cloudflare check. Open it in WebView to pass it."
                + ChallengeNotes.shared.note(for: url.host ?? "")
        }
    }
}

/// Keeps cookies set by redirect responses, which a request with cookie handling turned off
/// would otherwise drop, and sends the right cookies to the redirect target.
private final class RedirectCookieDelegate: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
    let client: HTTPClient
    let networkGuard: NetworkGuard?
    private let lock = NSLock()
    private var refused: Error?

    init(client: HTTPClient, networkGuard: NetworkGuard?) {
        self.client = client
        self.networkGuard = networkGuard
    }

    /// Why a redirect hop was refused by the network guard, or nil.
    var refusal: Error? {
        lock.withLock { refused }
    }

    func urlSession(
        _: URLSession,
        task: URLSessionTask,
        willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest
    ) async -> URLRequest? {
        if let networkGuard, let url = request.url {
            do {
                try await networkGuard.check(url)
            } catch {
                lock.withLock { refused = error }
                task.cancel()
                return nil
            }
        }
        client.storeCookies(from: response)
        var request = request
        // The header copied from the original request was built for the old URL.
        request.setValue(nil, forHTTPHeaderField: "Cookie")
        return client.prepare(request)
    }
}

/// Name → value pairs that keep first-insertion order, for a stable `Cookie` header.
private struct OrderedPairs {
    private var names: [String] = []
    private var values: [String: String] = [:]

    var isEmpty: Bool {
        names.isEmpty
    }

    subscript(name: String) -> String? {
        get { values[name] }
        set {
            if values[name] == nil {
                names.append(name)
            }
            values[name] = newValue
        }
    }

    var header: String {
        names.compactMap { name in values[name].map { "\(name)=\($0)" } }.joined(separator: "; ")
    }
}
