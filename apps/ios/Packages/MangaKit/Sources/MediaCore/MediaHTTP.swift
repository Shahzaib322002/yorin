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
}

/// A plain `URLSession` implementation.
public struct URLSessionMediaHTTP: MediaHTTP {
    private let session: URLSession

    public init(session: URLSession = .shared) {
        self.session = session
    }

    public func get(_ url: String, headers: [String: String]) async throws -> MediaHTTPResponse {
        guard let target = URL(string: url) else { throw URLError(.badURL) }
        var request = URLRequest(url: target)
        for (name, value) in headers {
            request.setValue(value, forHTTPHeaderField: name)
        }
        let (data, response) = try await session.data(for: request)
        return MediaHTTPResponse(status: (response as? HTTPURLResponse)?.statusCode ?? 0, body: data)
    }
}
