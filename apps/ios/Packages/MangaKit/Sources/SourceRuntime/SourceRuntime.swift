import SwiftSoup

/// Services every ported source runs on: `HTTPClient` (cookies, rate limits, user agent),
/// HTML parsing with SwiftSoup, and `JavaScriptEvaluator`. The WebView challenge solver and
/// image transforms follow in Phase 7.
public enum SourceRuntime {
    /// Parses `html` into a document, so callers do not need to import SwiftSoup directly.
    ///
    /// - Parameter baseURI: URL the HTML came from. With it, `absUrl("href")` resolves relative
    ///   links, as Jsoup does for a document parsed from a response.
    public static func parse(html: String, baseURI: String = "") throws -> Document {
        try SwiftSoup.parse(html, baseURI)
    }
}
