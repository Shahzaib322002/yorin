import Foundation

/// How a browser would make a request: as a page navigation, a script's `fetch()`/XHR, or an
/// image load. Mirrors keiyoushi's `Fetch`; the headers are its WebKit (Safari/WKWebView) set,
/// which matches the Safari user agent this app sends.
///
/// Headers already on the request always win.
public struct Fetch: Sendable, Hashable {
    public enum Kind: Sendable, Hashable {
        case document, xhr, image
    }

    public let kind: Kind
    /// The page the request is made from. `nil` means the `Referer` header, then the source's site.
    public let initiator: URL?

    public static let document = Fetch(kind: .document, initiator: nil)
    public static let xhr = Fetch(kind: .xhr, initiator: nil)
    public static let image = Fetch(kind: .image, initiator: nil)

    /// The same kind of request, made from `page`. Mirrors `Fetch.DOCUMENT.from(url)`.
    public func from(_ page: URL) -> Fetch {
        Fetch(kind: kind, initiator: page)
    }

    /// Adds the browser headers for `request`, made on behalf of a source whose site is `site`.
    func apply(to request: inout URLRequest, site: URL?, acceptLanguage: String) {
        guard let url = request.url else { return }
        func fill(_ name: String, _ value: String?) {
            if let value, request.value(forHTTPHeaderField: name) == nil {
                request.setValue(value, forHTTPHeaderField: name)
            }
        }
        let initiator = initiator
            ?? request.value(forHTTPHeaderField: "Referer").flatMap(URL.init(string:))
            ?? site

        fill("Accept-Language", acceptLanguage.isEmpty ? nil : acceptLanguage)
        fill("Accept", accept)
        // Browsers send fetch metadata to secure origins only.
        if url.scheme == "https" {
            fill("Sec-Fetch-Site", initiator.map { Self.relation(from: $0, to: url) } ?? "none")
            fill("Sec-Fetch-Mode", mode)
            fill("Sec-Fetch-Dest", destination)
        }
        fill("Priority", priority)

        let method = request.httpMethod ?? "GET"
        if let initiator, request.value(forHTTPHeaderField: "Origin") == nil {
            let crossOriginXHR = kind == .xhr && Self.origin(of: initiator) != Self.origin(of: url)
            if (method != "GET" && method != "HEAD") || crossOriginXHR {
                request.setValue(Self.origin(of: initiator), forHTTPHeaderField: "Origin")
            }
        }
    }

    private var accept: String {
        switch kind {
        case .document: "text/html,application/xhtml+xml,application/xml;q=0.9,*/*;q=0.8"
        case .image:
            "image/webp,image/avif,image/jxl,image/heic,image/heic-sequence,video/*;q=0.8,"
                + "image/png,image/svg+xml,image/*;q=0.8,*/*;q=0.5"
        case .xhr: "*/*"
        }
    }

    private var mode: String {
        switch kind {
        case .document: "navigate"
        case .xhr: "cors"
        case .image: "no-cors"
        }
    }

    private var destination: String {
        switch kind {
        case .document: "document"
        case .xhr: "empty"
        case .image: "image"
        }
    }

    private var priority: String {
        switch kind {
        case .document: "u=0, i"
        case .xhr: "u=3, i"
        case .image: "u=5, i"
        }
    }

    /// `Sec-Fetch-Site` for a request to `target` made from `initiator`.
    static func relation(from initiator: URL, to target: URL) -> String {
        if origin(of: initiator) == origin(of: target) {
            return "same-origin"
        }
        if let lhs = registrableDomain(initiator.host), lhs == registrableDomain(target.host) {
            return "same-site"
        }
        return "cross-site"
    }

    static func origin(of url: URL) -> String {
        var origin = "\(url.scheme ?? "https")://\(url.host ?? "")"
        if let port = url.port {
            origin += ":\(port)"
        }
        return origin
    }

    /// The last two labels of `host`. Good enough for the sites ported here; a public-suffix list
    /// would be needed for hosts such as `example.co.uk`.
    static func registrableDomain(_ host: String?) -> String? {
        guard let labels = host?.split(separator: "."), labels.count >= 2 else { return host }
        return labels.suffix(2).joined(separator: ".")
    }

    /// `Accept-Language` from the device's preferred languages, as browsers send it:
    /// `en-US,en;q=0.9,de;q=0.8`.
    public static func acceptLanguage(for languages: [String] = Locale.preferredLanguages) -> String {
        var tags: [String] = []
        for language in languages {
            let tag = language.replacingOccurrences(of: "_", with: "-")
            if !tags.contains(tag) {
                tags.append(tag)
            }
            // Browsers follow a regional tag with its base language.
            if let base = tag.split(separator: "-").first.map(String.init), base != tag, !tags.contains(base) {
                tags.append(base)
            }
        }
        return tags.prefix(5).enumerated().map { index, tag in
            index == 0 ? tag : "\(tag);q=0.\(10 - index)"
        }.joined(separator: ",")
    }
}
