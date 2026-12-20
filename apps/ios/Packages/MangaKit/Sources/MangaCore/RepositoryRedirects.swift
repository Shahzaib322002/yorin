import Foundation

/// Redirects on repository fetches (indexes, extension lists) and APK downloads: up to five, the Location resolved
/// against the answering address, never from https to http. Golden cases in
/// `contracts/fixtures/extension-host/redirects.json`, shared with the extension host and Android.
public enum RepositoryRedirects {
    public static let maxRedirects = 5

    public enum Next: Equatable, Sendable {
        /// The status is the answer.
        case done
        case follow(URL)
        /// `tooManyRedirects`, `insecureRedirect` or `badRedirect`.
        case refuse(String)
    }

    /// What to do with a `status` answer of `from`; `hop` is this redirect's number, 1 for the first.
    public static func next(from: URL, status: Int, location: String?, hop: Int) -> Next {
        guard [301, 302, 303, 307, 308].contains(status) else { return .done }
        guard let location = location?.trimmingCharacters(in: .whitespaces), !location.isEmpty,
              let target = URL(string: location, relativeTo: from)?.absoluteURL,
              let scheme = target.scheme?.lowercased(), scheme == "http" || scheme == "https", target.host != nil
        else { return .refuse("badRedirect") }
        if hop > maxRedirects { return .refuse("tooManyRedirects") }
        if from.scheme?.lowercased() == "https", scheme == "http" { return .refuse("insecureRedirect") }
        return .follow(target)
    }

    /// `URLSession.data(for:)` with these rules: a refused redirect ends the request with the 3xx answer itself.
    public static func data(for request: URLRequest, session: URLSession = .shared) async throws -> (Data, URLResponse) {
        try await session.data(for: request, delegate: Delegate())
    }

    /// Counts one request's redirects; a new one per request.
    final class Delegate: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
        private let lock = NSLock()
        private var hops = 0

        func urlSession(
            _: URLSession,
            task _: URLSessionTask,
            willPerformHTTPRedirection response: HTTPURLResponse,
            newRequest request: URLRequest,
            completionHandler: @escaping @Sendable (URLRequest?) -> Void
        ) {
            let hop = lock.withLock {
                hops += 1
                return hops
            }
            guard let from = response.url else { return completionHandler(nil) }
            let location = response.value(forHTTPHeaderField: "Location")
            guard case let .follow(target) = RepositoryRedirects.next(
                from: from, status: response.statusCode, location: location, hop: hop
            ) else { return completionHandler(nil) }
            var next = request
            next.url = target
            completionHandler(next)
        }
    }
}
