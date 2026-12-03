import Foundation

/// Serves canned responses so HTTP tests never touch the network.
///
/// Public because it is shared by several test targets.
///
/// Handlers are registered per host, and every test uses its own host, so tests stay
/// independent when Swift Testing runs them in parallel.
public final class StubURLProtocol: URLProtocol, @unchecked Sendable {
    public struct Reply: Sendable {
        public var status: Int
        public var headers: [String: String]
        public var body: Data
        /// When set, the response is a redirect to this URL instead.
        public var redirect: URL?

        public init(status: Int = 200, headers: [String: String] = [:], body: Data = Data(), redirect: URL? = nil) {
            self.status = status
            self.headers = headers
            self.body = body
            self.redirect = redirect
        }
    }

    public typealias Handler = @Sendable (URLRequest) -> Reply

    private static let lock = NSLock()
    private nonisolated(unsafe) static var handlers: [String: Handler] = [:]
    private nonisolated(unsafe) static var received: [String: [URLRequest]] = [:]

    /// A session whose requests all go to this stub.
    public static func session() -> URLSession {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [StubURLProtocol.self]
        configuration.httpShouldSetCookies = false
        return URLSession(configuration: configuration)
    }

    /// An empty in-memory cookie store, separate from `HTTPCookieStorage.shared`.
    public static func cookieStorage() -> HTTPCookieStorage {
        URLSessionConfiguration.ephemeral.httpCookieStorage!
    }

    public static func register(host: String, handler: @escaping Handler) {
        lock.withLock { handlers[host] = handler }
    }

    /// Requests that reached `host`, in order, with bodies read into `httpBody`.
    public static func requests(to host: String) -> [URLRequest] {
        lock.withLock { received[host] ?? [] }
    }

    override public static func canInit(with _: URLRequest) -> Bool {
        true
    }

    override public static func canonicalRequest(for request: URLRequest) -> URLRequest {
        request
    }

    override public func startLoading() {
        guard let url = request.url, let host = url.host else { return fail() }
        var recorded = request
        recorded.httpBody = request.httpBody ?? request.httpBodyStream.map(Self.read)
        let handler = Self.lock.withLock {
            Self.received[host, default: []].append(recorded)
            return Self.handlers[host]
        }
        guard let handler else { return fail() }

        let reply = handler(recorded)
        var headers = reply.headers
        if let redirect = reply.redirect {
            headers["Location"] = redirect.absoluteString
        }
        let response = HTTPURLResponse(
            url: url,
            statusCode: reply.status,
            httpVersion: "HTTP/1.1",
            headerFields: headers
        )!
        if let redirect = reply.redirect {
            client?.urlProtocol(self, wasRedirectedTo: URLRequest(url: redirect), redirectResponse: response)
            return
        }
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: reply.body)
        client?.urlProtocolDidFinishLoading(self)
    }

    override public func stopLoading() {}

    private func fail() {
        client?.urlProtocol(self, didFailWithError: URLError(.unsupportedURL))
    }

    private static func read(_ stream: InputStream) -> Data {
        stream.open()
        defer { stream.close() }
        var data = Data()
        var buffer = [UInt8](repeating: 0, count: 4096)
        while stream.hasBytesAvailable {
            let count = stream.read(&buffer, maxLength: buffer.count)
            guard count > 0 else { break }
            data.append(buffer, count: count)
        }
        return data
    }
}
