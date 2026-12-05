import Foundation

public struct MediaHTTPResponse: Sendable {
    public var status: Int
    public var body: Data

    public init(status: Int, body: Data) {
        self.status = status
        self.body = body
    }
}

/// The one HTTP call MediaCore clients make, injectable so tests use stubs and the app can route through its own
/// client (proxy, user agent, rate limits).
public protocol MediaHTTP: Sendable {
    func get(_ url: String, headers: [String: String]) async throws -> MediaHTTPResponse
    /// Any method with an optional body (media servers sign in and report playback with POST). Conformers that only
    /// GET keep the default, which refuses other methods.
    func send(
        _ method: MediaHTTPMethod,
        _ url: String,
        headers: [String: String],
        body: Data?
    ) async throws -> MediaHTTPResponse
}

public enum MediaHTTPMethod: String, Sendable {
    case get = "GET"
    case post = "POST"
    case delete = "DELETE"
    /// WebDAV folder listings (shared folders, `docs/MEDIA_SERVERS.md` Part 2).
    case propfind = "PROPFIND"
}

public extension MediaHTTP {
    func send(
        _ method: MediaHTTPMethod,
        _ url: String,
        headers: [String: String],
        body _: Data?
    ) async throws -> MediaHTTPResponse {
        guard method == .get else { throw URLError(.unsupportedURL) }
        return try await get(url, headers: headers)
    }
}

/// A plain `URLSession` implementation.
public struct URLSessionMediaHTTP: MediaHTTP {
    private let session: URLSession

    public init(session: URLSession = .shared) {
        self.session = session
    }

    public func get(_ url: String, headers: [String: String]) async throws -> MediaHTTPResponse {
        try await send(.get, url, headers: headers, body: nil)
    }

    public func send(
        _ method: MediaHTTPMethod,
        _ url: String,
        headers: [String: String],
        body: Data?
    ) async throws -> MediaHTTPResponse {
        guard let target = URL(string: url) else { throw URLError(.badURL) }
        var request = URLRequest(url: target)
        request.httpMethod = method.rawValue
        request.httpBody = body
        for (name, value) in headers {
            request.setValue(value, forHTTPHeaderField: name)
        }
        let (data, response) = try await session.data(for: request)
        return MediaHTTPResponse(status: (response as? HTTPURLResponse)?.statusCode ?? 0, body: data)
    }
}
