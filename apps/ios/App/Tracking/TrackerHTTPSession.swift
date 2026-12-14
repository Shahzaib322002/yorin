import Foundation

/// The network session shared by the trackers (and the TV catalog clients). The request helpers and error wording
/// are in `TrackerHTTP.swift`; this part is Foundation-only so the Apple TV target can share it.
/// Trackers get their own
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
}
