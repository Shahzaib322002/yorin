import Foundation

/// The network session and error wording shared by the trackers. Trackers get their own
/// ephemeral session rather than `URLSession.shared`: no cookies copied in from the WebView or
/// the source browser transport, no cached responses or remembered protocol upgrades, and
/// timeouts short enough that a stalled request fails while the user is still looking.
enum TrackerHTTP {
    /// Seconds without any data before a request gives up.
    static let requestTimeout: TimeInterval = 20
    /// Seconds a whole request may take, retries by URLSession included.
    static let resourceTimeout: TimeInterval = 45

    static let session: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = requestTimeout
        configuration.timeoutIntervalForResource = resourceTimeout
        configuration.waitsForConnectivity = false
        configuration.httpShouldSetCookies = false
        configuration.httpCookieAcceptPolicy = .never
        configuration.urlCache = nil
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        configuration.httpAdditionalHeaders = ["User-Agent": userAgent]
        return URLSession(configuration: configuration)
    }()

    static var userAgent: String {
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "1.0"
        return "Tachiyomi-iOS/\(version)"
    }

    /// Sends a request; a network failure becomes a message naming the step (`"Exchanging the
    /// MyAnimeList login code"`) and what went wrong. With `retries`, a timeout or dropped
    /// connection is tried again that many times.
    static func data(
        for request: URLRequest,
        step: String,
        session: URLSession = session,
        retries: Int = 0
    ) async throws -> (Data, HTTPURLResponse) {
        do {
            let (data, response) = try await session.data(for: request)
            guard let http = response as? HTTPURLResponse else {
                throw TrackerError.api("\(step) failed: the server sent no HTTP response.")
            }
            return (data, http)
        } catch let error as URLError {
            if retries > 0, isTransient(error) {
                return try await data(for: request, step: step, session: session, retries: retries - 1)
            }
            throw describe(error, step: step, host: request.url?.host())
        }
    }

    /// A 429's `Retry-After` in seconds, when it's given as a number.
    static func retryAfter(_ response: HTTPURLResponse) -> Double? {
        response.value(forHTTPHeaderField: "Retry-After").flatMap { Double($0.trimmingCharacters(in: .whitespaces)) }
    }

    static func isTransient(_ error: URLError) -> Bool {
        [.timedOut, .networkConnectionLost].contains(error.code)
    }

    /// The user-facing reason for a network failure in `step`.
    static func describe(_ error: URLError, step: String, host: String?) -> Error {
        let server = host ?? "The server"
        switch error.code {
        case .cancelled:
            return CancellationError()
        case .timedOut:
            return TrackerError.api(
                "\(step) timed out: \(server) didn't answer within \(Int(requestTimeout)) seconds. "
                    + "Check the connection (a VPN, iCloud Private Relay or a DNS blocker can stall it) and try again."
            )
        case .notConnectedToInternet, .dataNotAllowed:
            return TrackerError.api("\(step) failed: you're offline.")
        case .cannotFindHost, .dnsLookupFailed:
            return TrackerError.api("\(step) failed: couldn't look up \(server). A DNS blocker may be filtering it.")
        case .secureConnectionFailed, .serverCertificateUntrusted, .serverCertificateHasBadDate:
            return TrackerError.api("\(step) failed: the secure connection to \(server) was refused.")
        default:
            return TrackerError.api("\(step) failed: \(error.localizedDescription)")
        }
    }

    // MARK: Request building

    /// A form-encoded request (`application/x-www-form-urlencoded`), as OkHttp's `FormBody`.
    static func formRequest(_ url: URL, method: String = "POST", fields: [(String, String)]) -> URLRequest {
        var request = URLRequest(url: url)
        request.httpMethod = method
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        request.httpBody = Data(formEncoded(fields).utf8)
        return request
    }

    static func formEncoded(_ fields: [(String, String)]) -> String {
        var allowed = CharacterSet.alphanumerics
        allowed.insert(charactersIn: "-._~")
        return fields.map { name, value in
            "\(name)=\(value.addingPercentEncoding(withAllowedCharacters: allowed) ?? value)"
        }.joined(separator: "&")
    }

    /// A request with a JSON body; `NSNull` values are sent as `null`.
    static func jsonRequest(
        _ url: URL,
        method: String = "POST",
        body: Any,
        contentType: String = "application/json"
    ) -> URLRequest {
        var request = URLRequest(url: url)
        request.httpMethod = method
        request.setValue(contentType, forHTTPHeaderField: "Content-Type")
        request.httpBody = try? JSONSerialization.data(withJSONObject: body, options: [.sortedKeys])
        return request
    }
}
