import Foundation
import SourceRuntime

/// One request from the prelude's `fetch` (`__mediaHost.http` in docs/MEDIA-HOST.md).
public struct MediaHTTPRequest: Sendable, Hashable, Decodable {
    public static let defaultTimeoutMs = 20000
    public static let maxTimeoutMs = 60000

    public var url: String
    public var method: String
    public var headers: [String: String]
    public var body: String?
    /// 1–60 000; the whole request, redirects and body included.
    public var timeoutMs: Int
    public var followRedirects: Bool
    /// `text` or `base64`.
    public var responseType: String
    public var sourceId: String

    public init(
        url: String,
        method: String = "GET",
        headers: [String: String] = [:],
        body: String? = nil,
        timeoutMs: Int = MediaHTTPRequest.defaultTimeoutMs,
        followRedirects: Bool = true,
        responseType: String = "text",
        sourceId: String = ""
    ) {
        self.url = url
        self.method = method
        self.headers = headers
        self.body = body
        self.timeoutMs = Self.clampTimeout(timeoutMs)
        self.followRedirects = followRedirects
        self.responseType = responseType
        self.sourceId = sourceId
    }

    private enum CodingKeys: String, CodingKey {
        case url, method, headers, body, timeoutMs, followRedirects, responseType, sourceId
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        try self.init(
            url: container.decode(String.self, forKey: .url),
            method: (container.decodeIfPresent(String.self, forKey: .method) ?? "GET").uppercased(),
            headers: container.decodeIfPresent([String: String].self, forKey: .headers) ?? [:],
            body: container.decodeIfPresent(String.self, forKey: .body),
            timeoutMs: container.decodeIfPresent(Int.self, forKey: .timeoutMs) ?? Self.defaultTimeoutMs,
            followRedirects: container.decodeIfPresent(Bool.self, forKey: .followRedirects) ?? true,
            responseType: container.decodeIfPresent(String.self, forKey: .responseType) ?? "text",
            sourceId: container.decodeIfPresent(String.self, forKey: .sourceId) ?? ""
        )
    }

    static func clampTimeout(_ ms: Int) -> Int {
        ms <= 0 ? defaultTimeoutMs : min(ms, maxTimeoutMs)
    }

    /// The header named `name`, whatever its case.
    func header(_ name: String) -> String? {
        headers.first { $0.key.caseInsensitiveCompare(name) == .orderedSame }?.value
    }
}

/// A response as the bridge hands it to the prelude, before the body is turned into text or Base64.
public struct MediaHTTPExchange: Sendable, Hashable {
    public var status: Int
    public var statusText: String
    /// The final URL after redirects.
    public var url: String
    /// Lower-case names, repeated headers joined with ", ", `set-cookie` left out.
    public var headers: [String: String]
    /// Every `Set-Cookie` value, in order.
    public var setCookie: [String]
    public var body: Data

    public init(
        status: Int,
        statusText: String = "",
        url: String,
        headers: [String: String] = [:],
        setCookie: [String] = [],
        body: Data = Data()
    ) {
        self.status = status
        self.statusText = statusText
        self.url = url
        self.headers = headers
        self.setCookie = setCookie
        self.body = body
    }
}

/// Sends the bridge's HTTP requests. Every HTTP status is a response; throw only for transport
/// failures (DNS, TLS, connection, refused address, size cap). The bridge enforces `timeoutMs`.
public protocol MediaHTTPTransport: Sendable {
    func send(_ request: MediaHTTPRequest) async throws -> MediaHTTPExchange
}

/// The app's transport: `URLSession`, the network guard, the shared cookie store (the one the
/// manga `HTTPClient` and the WebView challenge flow use, so a clearance the user earned in the
/// WebView goes with media requests too), and the WebView's User-Agent for hosts the user opened
/// there.
public final class URLSessionMediaTransport: MediaHTTPTransport {
    public static let maxBodyBytes = 20 * 1024 * 1024

    /// Cookies and redirects are handled here, not by the session.
    public static let sharedSession: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.httpShouldSetCookies = false
        configuration.httpCookieAcceptPolicy = .never
        configuration.urlCache = nil
        configuration.timeoutIntervalForResource = TimeInterval(MediaHTTPRequest.maxTimeoutMs / 1000 + 5)
        return URLSession(configuration: configuration)
    }()

    private let session: URLSession
    private let cookieStorage: HTTPCookieStorage
    private let networkGuard: MediaNetworkGuard
    private let userAgents: WebViewUserAgents?
    private let maxBodyBytes: Int

    public init(
        session: URLSession = URLSessionMediaTransport.sharedSession,
        cookieStorage: HTTPCookieStorage = .shared,
        networkGuard: MediaNetworkGuard = MediaNetworkGuard(),
        userAgents: WebViewUserAgents? = .shared,
        maxBodyBytes: Int = URLSessionMediaTransport.maxBodyBytes
    ) {
        self.session = session
        self.cookieStorage = cookieStorage
        self.networkGuard = networkGuard
        self.userAgents = userAgents
        self.maxBodyBytes = maxBodyBytes
    }

    public func send(_ request: MediaHTTPRequest) async throws -> MediaHTTPExchange {
        guard let url = URL(string: request.url) else { throw URLError(.badURL) }
        try await networkGuard.check(url)
        let prepared = prepare(request, url: url)
        let delegate = MediaRedirectDelegate(
            followRedirects: request.followRedirects,
            cookieStorage: cookieStorage,
            networkGuard: networkGuard
        )
        let (data, response) = try await session.data(for: prepared, delegate: delegate)
        if let refused = delegate.refused {
            throw refused
        }
        guard let http = response as? HTTPURLResponse else { throw URLError(.badServerResponse) }
        guard data.count <= maxBodyBytes else { throw MediaTransportError.tooLarge }
        Self.storeCookies(from: http, in: cookieStorage)
        return Self.exchange(http, body: data, requestURL: url)
    }

    private func prepare(_ request: MediaHTTPRequest, url: URL) -> URLRequest {
        var prepared = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData)
        prepared.httpMethod = request.method
        prepared.timeoutInterval = TimeInterval(request.timeoutMs) / 1000
        if let body = request.body {
            prepared.httpBody = Data(body.utf8)
        }
        for (name, value) in request.headers {
            prepared.setValue(value, forHTTPHeaderField: name)
        }
        // A User-Agent the WebView passed a check with wins: clearance cookies are tied to it.
        let host = url.host(percentEncoded: false) ?? ""
        if let browser = userAgents?.userAgent(forHost: host) {
            prepared.setValue(browser, forHTTPHeaderField: "User-Agent")
        } else if request.header("User-Agent") == nil {
            prepared.setValue(HTTPClient.defaultUserAgent, forHTTPHeaderField: "User-Agent")
        }
        if request.header("Cookie") == nil {
            Self.attachCookies(to: &prepared, from: cookieStorage)
        }
        return prepared
    }

    static func attachCookies(to request: inout URLRequest, from storage: HTTPCookieStorage) {
        guard let url = request.url, let cookies = storage.cookies(for: url), !cookies.isEmpty else { return }
        for (name, value) in HTTPCookie.requestHeaderFields(with: cookies) {
            request.setValue(value, forHTTPHeaderField: name)
        }
    }

    static func storeCookies(from response: HTTPURLResponse, in storage: HTTPCookieStorage) {
        guard let url = response.url else { return }
        let fields = response.allHeaderFields.reduce(into: [String: String]()) { result, pair in
            if let name = pair.key as? String, let value = pair.value as? String {
                result[name] = value
            }
        }
        let cookies = HTTPCookie.cookies(withResponseHeaderFields: fields, for: url)
        storage.setCookies(cookies, for: url, mainDocumentURL: nil)
    }

    static func exchange(_ http: HTTPURLResponse, body: Data, requestURL: URL) -> MediaHTTPExchange {
        var headers: [String: String] = [:]
        var setCookie: [String] = []
        for (key, value) in http.allHeaderFields {
            guard let name = (key as? String)?.lowercased() else { continue }
            let text = "\(value)"
            if name == "set-cookie" {
                setCookie += splitSetCookie(text)
            } else {
                headers[name] = headers[name].map { "\($0), \(text)" } ?? text
            }
        }
        return MediaHTTPExchange(
            status: http.statusCode,
            statusText: HTTPURLResponse.localizedString(forStatusCode: http.statusCode),
            url: (http.url ?? requestURL).absoluteString,
            headers: headers,
            setCookie: setCookie,
            body: body
        )
    }

    /// Foundation joins repeated `Set-Cookie` headers with ", ". Splits them again at commas
    /// followed by a `name=`, which an `Expires` date ("Thu, 01 Jan …") never is.
    static func splitSetCookie(_ joined: String) -> [String] {
        guard let pattern = try? NSRegularExpression(pattern: #",\s*(?=[^;,\s=]+=)"#) else { return [joined] }
        let range = NSRange(joined.startIndex..., in: joined)
        var parts: [String] = []
        var start = joined.startIndex
        for match in pattern.matches(in: joined, range: range) {
            guard let cut = Range(match.range, in: joined) else { continue }
            parts.append(String(joined[start ..< cut.lowerBound]))
            start = cut.upperBound
        }
        parts.append(String(joined[start...]))
        return parts.map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
    }
}

enum MediaTransportError: Error, LocalizedError {
    case tooLarge

    var errorDescription: String? {
        "response too large"
    }
}

/// Stores cookies set on redirects, applies the network guard to every hop, re-attaches cookies
/// for the new URL, and stops at the 3xx when the request asked for `followRedirects: false`.
private final class MediaRedirectDelegate: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
    let followRedirects: Bool
    let cookieStorage: HTTPCookieStorage
    let networkGuard: MediaNetworkGuard
    private let lock = NSLock()
    private var refusedError: (any Error)?

    var refused: (any Error)? {
        lock.withLock { refusedError }
    }

    init(followRedirects: Bool, cookieStorage: HTTPCookieStorage, networkGuard: MediaNetworkGuard) {
        self.followRedirects = followRedirects
        self.cookieStorage = cookieStorage
        self.networkGuard = networkGuard
    }

    func urlSession(
        _: URLSession,
        task _: URLSessionTask,
        willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest,
        completionHandler: @escaping @Sendable (URLRequest?) -> Void
    ) {
        URLSessionMediaTransport.storeCookies(from: response, in: cookieStorage)
        guard followRedirects, let url = request.url else {
            completionHandler(nil)
            return
        }
        var next = request
        next.setValue(nil, forHTTPHeaderField: "Cookie")
        URLSessionMediaTransport.attachCookies(to: &next, from: cookieStorage)
        let redirected = next
        Task {
            do {
                try await networkGuard.check(url)
                completionHandler(redirected)
            } catch {
                lock.withLock { refusedError = error }
                completionHandler(nil)
            }
        }
    }
}
