import Foundation

/// A site showed a Cloudflare or captcha check. The runtime never solves it (house rule): the app
/// offers "Open in WebView" for `url`, and after the user passes the check, the WebView's cookies
/// (copied into the shared cookie store) and User-Agent go with this source's later requests.
public struct ChallengeRequired: Error, Sendable, Hashable, LocalizedError {
    public let host: String
    /// `https://<host>/`, the page to open in the WebView.
    public let url: URL

    public init(host: String) {
        self.host = host
        url = URL(string: "https://\(host)/") ?? URL(string: "https://invalid.invalid/")!
    }

    public var errorDescription: String? {
        "\(host) is showing a Cloudflare or captcha check. Open it in the WebView to continue."
    }
}

/// A call failed inside the source's script: `<Source> <method> failed: <message>`.
public struct SourceError: Error, Sendable, Hashable, LocalizedError {
    public let method: String
    /// The first line of the script's message.
    public let message: String
    /// The script's stack and the rest of the message, when it gave one.
    public let details: String?

    public init(method: String, message: String, details: String? = nil) {
        self.method = method
        self.message = message
        self.details = details
    }

    public var errorDescription: String? {
        message
    }
}

/// Everything else the media runtime can fail with.
public enum MediaRuntimeError: Error, Sendable, Hashable, LocalizedError {
    /// The script could not be loaded or registered (syntax error, not a media source, …).
    case load(String)
    /// The source needs a newer prelude than this app implements.
    case unsupportedAPI(required: Int, available: Int)
    /// A script's SHA-256 differs from the repository's (or, for Zangetsu repos, from what was
    /// trusted on first use for that version).
    case integrity(expected: String, actual: String)
    /// A call did not finish in time.
    case timeout(method: String, seconds: Double)
    /// A call's result could not be read.
    case invalidResult(method: String, reason: String)
    /// A repository index is neither of the supported formats, or could not be fetched.
    case repository(String)
    /// The source id is not installed.
    case notInstalled(Int64)

    public var errorDescription: String? {
        switch self {
        case let .load(message): "The media source could not be loaded: \(message)"
        case let .unsupportedAPI(required, available):
            "This source needs media API \(required); the app supports \(available). Update the app."
        case let .integrity(expected, actual):
            "The source's file does not match its repository "
                + "(expected \(expected.prefix(12))…, got \(actual.prefix(12))…)."
        case let .timeout(method, seconds): "\(method) took longer than \(Int(seconds)) s."
        case let .invalidResult(method, reason): "\(method) returned unexpected data: \(reason)"
        case let .repository(message): message
        case let .notInstalled(id): "Media source \(id) is not installed."
        }
    }
}

enum MediaErrorMapping {
    private static let challengePrefix = "challenge: "

    /// Maps an `invoke` error string (docs/MEDIA-HOST.md "Errors") to a Swift error.
    static func error(from message: String, method: String) -> any Error {
        if message.hasPrefix(challengePrefix) {
            let rest = message.dropFirst(challengePrefix.count)
            let host = rest.split(separator: " ", maxSplits: 1).first.map(String.init) ?? ""
            if !host.isEmpty {
                return ChallengeRequired(host: host)
            }
        }
        let firstLine = message.split(separator: "\n", maxSplits: 1, omittingEmptySubsequences: false)
        let head = firstLine.first.map(String.init) ?? message
        let details = firstLine.count > 1 ? String(firstLine[1]) : nil
        let marker = " \(method) failed: "
        if let range = head.range(of: marker) {
            return SourceError(method: method, message: String(head[range.upperBound...]), details: details)
        }
        return SourceError(method: method, message: head, details: details)
    }
}
