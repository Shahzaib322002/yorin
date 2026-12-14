import Foundation
import SourceRuntime

/// One request from the runtime's `fetch` (`__novelHost.http`, shared/novel-runtime/README.md).
public struct NovelHTTPRequest: Sendable, Hashable {
    public var url: String
    public var method: String
    /// Lower-case names.
    public var headers: [String: String]
    public var body: Data?
    /// A charset name (`gbk`) the host decodes the text body with; empty means the Content-Type's, else UTF-8.
    public var encoding: String?

    public init(
        url: String,
        method: String = "GET",
        headers: [String: String] = [:],
        body: Data? = nil,
        encoding: String? = nil
    ) {
        self.url = url
        self.method = method
        self.headers = headers
        self.body = body
        self.encoding = encoding
    }
}

public struct NovelHTTPResponse: Sendable, Hashable {
    public var status: Int
    /// The final URL after redirects.
    public var url: String
    public var headers: [String: String]
    public var body: Data

    public init(status: Int, url: String, headers: [String: String] = [:], body: Data = Data()) {
        self.status = status
        self.url = url
        self.headers = headers
        self.body = body
    }
}

/// Sends the runtime's requests. Every HTTP status is a response; throw only for transport failures.
public protocol NovelHTTPTransport: Sendable {
    func send(_ request: NovelHTTPRequest) async throws -> NovelHTTPResponse
}

/// The app's transport: `SourceRuntime.HTTPClient`, so cookies are the shared store the WebView challenge flow
/// writes to (a check the user solved there counts), and a User-Agent the WebView passed a check with replaces ours.
public struct HTTPClientNovelTransport: NovelHTTPTransport {
    private let client: HTTPClient

    public init(client: HTTPClient = HTTPClientNovelTransport.defaultClient) {
        self.client = client
    }

    /// Plugins choose their own addresses, so the client refuses local and private ones on the URL and every redirect
    /// hop (`NetworkGuard`). OPDS book servers are the user's own and use their own client.
    public static let defaultClient = HTTPClient(browserUserAgents: .shared, networkGuard: NetworkGuard())

    public func send(_ request: NovelHTTPRequest) async throws -> NovelHTTPResponse {
        guard let url = URL(string: request.url) else { throw HTTPError.invalidURL(request.url) }
        var urlRequest = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData)
        urlRequest.httpMethod = request.method
        urlRequest.httpBody = request.body
        for (name, value) in request.headers {
            urlRequest.setValue(value, forHTTPHeaderField: name)
        }
        // A challenge page is an answer (the runtime names it), not a failure.
        let response: HTTPResponse
        do {
            response = try await client.send(urlRequest, fetch: .xhr, ensureSuccess: false)
        } catch let HTTPError.challenge(challenged) {
            return NovelHTTPResponse(
                status: 403,
                url: challenged.absoluteString,
                headers: ["content-type": "text/html"],
                body: Data("<title>Just a moment...</title>".utf8)
            )
        }
        var headers: [String: String] = [:]
        for (key, value) in response.response.allHeaderFields {
            if let name = (key as? String)?.lowercased() {
                headers[name] = headers[name].map { "\($0), \(value)" } ?? "\(value)"
            }
        }
        return NovelHTTPResponse(
            status: response.statusCode,
            url: response.url?.absoluteString ?? request.url,
            headers: headers,
            body: response.data
        )
    }
}
