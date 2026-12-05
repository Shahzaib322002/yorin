import Foundation
#if canImport(FoundationXML)
    import FoundationXML
#endif

/// `PROPFIND` (`Depth: 1`) and its `multistatus` answer, read namespace-agnostically (servers write `D:`, `d:`,
/// `lp1:` or a default namespace) and only from the `200` propstat.
public enum WebDAVPropfind {
    /// The request body: only what a listing needs.
    public static let body =
        "<?xml version=\"1.0\" encoding=\"utf-8\"?><D:propfind xmlns:D=\"DAV:\"><D:prop><D:resourcetype/><D:getcontentlength/><D:getlastmodified/></D:prop></D:propfind>"
    public static let contentType = "application/xml; charset=utf-8"

    /// One `<response>`: its href as sent, whether it is a collection, its size.
    public struct Response: Sendable, Hashable {
        public var href = ""
        public var folder = false
        public var size: Int64?
    }

    struct NotMultistatus: Error {}

    /// The responses of a `multistatus` document. Throws when it isn't one.
    public static func parse(_ data: Data) throws -> [Response] {
        let reader = Reader()
        let parser = XMLParser(data: data)
        parser.shouldProcessNamespaces = true
        parser.delegate = reader
        guard parser.parse(), reader.sawMultistatus else { throw NotMultistatus() }
        return reader.out
    }

    /// The decoded path of an href (absolute URL or absolute path), without a trailing slash.
    public static func hrefPath(_ href: String) -> String {
        var path = Substring(href)
        if let scheme = href.range(of: "://") {
            let rest = href[scheme.upperBound...]
            path = rest.firstIndex(of: "/").map { rest[$0...] } ?? ""
        }
        if let cut = path.firstIndex(where: { $0 == "?" || $0 == "#" }) {
            path = path[..<cut]
        }
        var decoded = ShareURL.decodePercent(String(path))
        while decoded.hasSuffix("/") {
            decoded.removeLast()
        }
        return decoded
    }

    /// A folder's entries from its `PROPFIND` answer: the folder itself is the response at the requested path (or,
    /// when a proxy rewrote the prefix, the first response if it is a collection); entries are its direct children.
    public static func entries(_ data: Data, base: String, folder: String) throws -> [ShareEntry] {
        let responses = try parse(data)
        var trimmed = folder
        while trimmed.hasSuffix("/") {
            trimmed.removeLast()
        }
        let wanted = hrefPath(base) + trimmed
        let paths = responses.map { hrefPath($0.href) }
        let me = paths.firstIndex { $0.lowercased() == wanted.lowercased() }
            ?? (responses.first?.folder == true ? 0 : nil)
        let own = (me.map { paths[$0] } ?? wanted).lowercased()
        var raw: [ShareRawEntry] = []
        for (index, (response, path)) in zip(responses, paths).enumerated() where index != me {
            guard let slash = path.lastIndex(of: "/") else { continue }
            let parent = path[..<slash]
            let name = String(path[path.index(after: slash)...])
            guard parent.lowercased() == own, !name.isEmpty else { continue }
            raw.append(ShareRawEntry(name: name, folder: response.folder, size: response.size))
        }
        return ShareListing.build(folder: folder, raw)
    }

    private final class Reader: NSObject, XMLParserDelegate {
        var out: [Response] = []
        var sawMultistatus = false
        private var stack: [String] = []
        private var current: Response?
        private var inPropstat = false
        private var propFolder = false
        private var propSize = ""
        private var propStatus = ""
        private var text = ""

        func parser(
            _: XMLParser,
            didStartElement elementName: String,
            namespaceURI _: String?,
            qualifiedName _: String?,
            attributes _: [String: String] = [:]
        ) {
            let name = local(elementName)
            switch name {
            case "multistatus": sawMultistatus = true
            case "response": current = Response()
            case "propstat":
                inPropstat = true
                propFolder = false
                propSize = ""
                propStatus = ""
            case "collection" where stack.contains("resourcetype"): propFolder = true
            default: break
            }
            text = ""
            stack.append(name)
        }

        func parser(_: XMLParser, foundCharacters string: String) {
            text += string
        }

        func parser(_: XMLParser, foundCDATA block: Data) {
            text += String(decoding: block, as: UTF8.self)
        }

        func parser(_: XMLParser, didEndElement elementName: String, namespaceURI _: String?, qualifiedName _: String?) {
            let name = stack.popLast() ?? local(elementName)
            let value = text.trimmingCharacters(in: .whitespacesAndNewlines)
            switch name {
            case "href" where !inPropstat: current?.href = value
            case "getcontentlength" where inPropstat: propSize = value
            case "status" where inPropstat: propStatus = value
            case "propstat":
                inPropstat = false
                let parts = propStatus.split(whereSeparator: \.isWhitespace)
                let code = parts.count > 1 ? String(parts[1]) : "200"
                if code == "200", var response = current {
                    response.folder = response.folder || propFolder
                    if let size = Int64(propSize) {
                        response.size = size
                    }
                    current = response
                }
            case "response":
                if let response = current, !response.href.isEmpty {
                    out.append(response)
                }
                current = nil
            default: break
            }
            text = ""
        }

        /// The local name, whatever the parser kept of the prefix.
        private func local(_ name: String) -> String {
            (name.split(separator: ":").last.map(String.init) ?? name).lowercased()
        }
    }
}

public enum ShareError: Error, Sendable, Hashable, CustomStringConvertible {
    /// 401/403: wrong username or password.
    case unauthorized
    /// 404: the folder or file isn't there (any more).
    case notFound
    /// The address answered, but not as a WebDAV server.
    case notWebDAV
    case http(status: Int)
    case invalidAddress

    public var description: String {
        switch self {
        case .unauthorized: "Wrong username or password"
        case .notFound: "This folder isn't on the server any more"
        case .notWebDAV: "No WebDAV share at this address"
        case let .http(status): "The server answered HTTP \(status)"
        case .invalidAddress: "That doesn't look like a share address"
        }
    }
}

extension ShareError: LocalizedError {
    public var errorDescription: String? {
        description
    }
}

/// A client for one WebDAV share over `MediaHTTP`. The password only travels in the `Authorization` header, and the
/// description never prints it.
public struct WebDAVClient: Sendable, CustomStringConvertible {
    private let http: any MediaHTTP
    public let base: String
    public let user: String
    private let password: String

    public init(http: any MediaHTTP, base: String, user: String, password: String) {
        self.http = http
        self.base = base
        self.user = user
        self.password = password
    }

    public var description: String {
        "WebDAVClient(\(base), user \(user))"
    }

    /// The auth header, for requests and for the player (empty for a share without an account).
    public var headers: [String: String] {
        ShareURL.basicAuth(user: user, password: password).map { ["Authorization": $0] } ?? [:]
    }

    public func url(_ path: String, folder: Bool = false) -> String {
        ShareURL.fileURL(base: base, path: path, folder: folder)
    }

    /// A folder's folders and video files (`PROPFIND`, `Depth: 1`), with the shared rules applied.
    public func list(_ folder: String) async throws -> [ShareEntry] {
        var headers = headers
        headers["Depth"] = "1"
        headers["Content-Type"] = WebDAVPropfind.contentType
        let response = try await http.send(
            .propfind,
            url(folder, folder: true),
            headers: headers,
            body: Data(WebDAVPropfind.body.utf8)
        )
        switch response.status {
        case 200 ..< 300:
            do {
                return try WebDAVPropfind.entries(response.body, base: base, folder: folder)
            } catch {
                throw ShareError.notWebDAV
            }
        case 401, 403: throw ShareError.unauthorized
        case 404: throw ShareError.notFound
        case 405, 501: throw ShareError.notWebDAV
        default: throw ShareError.http(status: response.status)
        }
    }

    /// A file's stream: the file with the auth header and the subtitles found next to it.
    public func stream(_ entry: ShareEntry) -> MediaStream {
        ShareStreams.stream(url: url(entry.path), name: entry.name, headers: headers, subtitles: entry.subtitles.map {
            ($0, url($0.path))
        })
    }
}

/// A share file as a player stream (WebDAV plays the server URL; SMB plays the loopback bridge's URL).
public enum ShareStreams {
    public static func stream(
        url: String,
        name: String,
        headers: [String: String],
        subtitles: [(ShareSubtitle, String)]
    ) -> MediaStream {
        let ext = ShareListing.fileExtension(name) ?? ""
        let container: StreamContainer = switch ext {
        case "mp4", "m4v", "mov": .mp4
        case "mkv": .mkv
        default: .unknown
        }
        return MediaStream(
            url: url,
            quality: nil,
            label: name,
            container: container,
            headers: headers,
            kind: .raw,
            subtitles: subtitles.map { sub, link in
                SubtitleRef(url: link, label: sub.lang ?? sub.name, lang: sub.lang, format: sub.format)
            }
        )
    }
}
