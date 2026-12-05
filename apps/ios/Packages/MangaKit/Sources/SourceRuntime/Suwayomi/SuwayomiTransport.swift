import Foundation

/// The HTTP calls the Suwayomi client makes, injectable so tests answer from the fixtures.
public protocol SuwayomiTransport: Sendable {
    /// Sends a request and returns the status code and body. Network failures throw.
    func send(_ request: URLRequest) async throws -> (status: Int, body: Data)
}

/// `URLSession` without cookies or a shared cache: the server's answers stay out of the app's other caches.
public struct URLSessionSuwayomiTransport: SuwayomiTransport {
    private let session: URLSession

    public init(session: URLSession? = nil) {
        self.session = session ?? {
            let config = URLSessionConfiguration.ephemeral
            config.timeoutIntervalForRequest = 30
            config.httpCookieStorage = nil
            return URLSession(configuration: config)
        }()
    }

    public func send(_ request: URLRequest) async throws -> (status: Int, body: Data) {
        let (data, response) = try await session.data(for: request)
        return ((response as? HTTPURLResponse)?.statusCode ?? 200, data)
    }
}
