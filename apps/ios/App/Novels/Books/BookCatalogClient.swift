import Foundation
import NovelCore

enum BookCatalogError: LocalizedError, Equatable {
    /// 401 or 403: the server refused the details (or none were given).
    case unauthorized
    case offline
    case http(Int)
    case notACatalog
    case tooLarge
    case message(String)

    var errorDescription: String? {
        switch self {
        case .unauthorized: "The server refused these sign-in details."
        case .offline: "You're offline. Connect to the internet or your network and try again."
        case let .http(code): "The server answered with an error (\(code))."
        case .notACatalog: "This address did not return an OPDS catalog."
        case .tooLarge: "This file is too large to add."
        case let .message(text): text
        }
    }

    static func from(_ error: Error) -> BookCatalogError {
        if let known = error as? BookCatalogError {
            return known
        }
        if let failure = error as? Opds.Failure {
            return failure == .notAFeed ? .notACatalog : .message(failure.localizedDescription)
        }
        if let url = error as? URLError {
            switch url.code {
            case .notConnectedToInternet, .networkConnectionLost, .dataNotAllowed, .internationalRoamingOff:
                return .offline
            case .userAuthenticationRequired:
                return .unauthorized
            case .timedOut:
                return .message("The server took too long to answer.")
            case .cannotFindHost, .cannotConnectToHost, .dnsLookupFailed:
                return .message("Can't reach the server. Check the address and that it is running.")
            default:
                return .message(url.localizedDescription)
            }
        }
        return .message(error.localizedDescription)
    }
}

/// Reads one catalog: fetches pages, searches, downloads. The sign-in goes only to the catalog's own origin (a
/// redirect to another origin drops it), and nothing here logs a header or a password.
struct BookCatalogClient: Sendable {
    let startURL: String
    var user = ""
    var password = ""
    /// Project Gutenberg's robot policy: one request at a time, two seconds apart.
    var pacer: GentleRequestPacer?

    static let maxBookBytes = 400 * 1024 * 1024

    private static let session: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 30
        config.httpCookieStorage = nil
        config.httpShouldSetCookies = false
        return URLSession(configuration: config)
    }()

    /// A request for `url`, with the sign-in when `url` is on the server's origin.
    func request(_ url: String, accept: String? = nil) throws -> URLRequest {
        guard let target = URL(string: url), ["http", "https"].contains(target.scheme?.lowercased() ?? "") else {
            throw BookCatalogError.message("Not a web address: \(url)")
        }
        var request = URLRequest(url: target)
        request.setValue("Yorin", forHTTPHeaderField: "User-Agent")
        if let accept {
            request.setValue(accept, forHTTPHeaderField: "Accept")
        }
        if Opds.sameOrigin(url, startURL), let header = Opds.basicAuthHeader(user: user, password: password) {
            request.setValue(header, forHTTPHeaderField: "Authorization")
        }
        return request
    }

    private final class OriginGuard: NSObject, URLSessionTaskDelegate {
        let origin: String

        init(origin: String) {
            self.origin = origin
        }

        func urlSession(
            _ session: URLSession,
            task: URLSessionTask,
            willPerformHTTPRedirection response: HTTPURLResponse,
            newRequest request: URLRequest
        ) async -> URLRequest? {
            var next = request
            if let url = request.url?.absoluteString, !Opds.sameOrigin(url, origin) {
                next.setValue(nil, forHTTPHeaderField: "Authorization")
            }
            return next
        }
    }

    private func perform<T: Sendable>(_ run: @Sendable () async throws -> T) async throws -> T {
        do {
            if let pacer {
                return try await pacer.run(run)
            }
            return try await run()
        } catch {
            throw BookCatalogError.from(error)
        }
    }

    private func check(_ response: URLResponse) throws {
        guard let http = response as? HTTPURLResponse else { return }
        switch http.statusCode {
        case 200 ..< 300: return
        case 401, 403: throw BookCatalogError.unauthorized
        default: throw BookCatalogError.http(http.statusCode)
        }
    }

    /// The bytes of a small resource (a catalog page, a cover) and the address it came from after redirects.
    func data(_ url: String, accept: String? = nil, paced: Bool = true) async throws -> (Data, String) {
        let request = try request(url, accept: accept)
        let guardian = OriginGuard(origin: startURL)
        let work: @Sendable () async throws -> (Data, String) = {
            let (data, response) = try await Self.session.data(for: request, delegate: guardian)
            try check(response)
            return (data, response.url?.absoluteString ?? url)
        }
        if paced {
            return try await perform(work)
        }
        do {
            return try await work()
        } catch {
            throw BookCatalogError.from(error)
        }
    }

    /// One catalog page.
    func feed(_ url: String) async throws -> Opds.Feed {
        let (data, finalURL) = try await self.data(
            url,
            accept: "application/atom+xml, application/opds+json, application/json;q=0.9, */*;q=0.5"
        )
        do {
            return try Opds.parseFeed(data, base: finalURL)
        } catch {
            throw BookCatalogError.from(error)
        }
    }

    /// The address of a search for `terms`: the feed's template, or its OpenSearch description's.
    func searchURL(_ search: Opds.Search?, terms: String, page: Int = 1) async throws -> String? {
        if let template = search?.template {
            return Opds.expandTemplate(template, terms: terms, page: page)
        }
        guard let description = search?.description else { return nil }
        let (data, finalURL) = try await self.data(description, accept: "application/opensearchdescription+xml, */*")
        do {
            let template = try Opds.parseOpenSearch(data, base: finalURL)
            return Opds.expandTemplate(template, terms: terms, page: page)
        } catch {
            throw BookCatalogError.from(error)
        }
    }

    /// A book file, written to a temporary file and read back (never held twice in memory).
    func download(_ url: String) async throws -> Data {
        let request = try request(url)
        let guardian = OriginGuard(origin: startURL)
        let work: @Sendable () async throws -> Data = {
            let (file, response) = try await Self.session.download(for: request, delegate: guardian)
            defer { try? FileManager.default.removeItem(at: file) }
            try check(response)
            let size = (try? file.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
            guard size <= Self.maxBookBytes else { throw BookCatalogError.tooLarge }
            return try Data(contentsOf: file, options: .mappedIfSafe)
        }
        return try await perform(work)
    }
}
