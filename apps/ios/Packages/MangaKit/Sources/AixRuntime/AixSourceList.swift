import Foundation

/// An Aidoku source list (`index.min.json`), as built by `aidoku build`: `{"name": …, "sources": [{"id", "name", "version", "iconURL", "downloadURL",
/// "languages", "contentRating", "baseURL", …}]}`. Paths are relative to the list's URL.
public struct AixSourceList: Sendable, Hashable {
    public let url: URL
    public let name: String
    public let sources: [Entry]

    public struct Entry: Codable, Sendable, Hashable, Identifiable {
        public let id: String
        public let name: String
        public let version: Int
        public let iconURL: String?
        public let downloadURL: String
        public let languages: [String]
        /// 0 no NSFW content, 1 some, 2 mostly.
        public let contentRating: Int?
        public let baseURL: String?
        public let altNames: [String]?
        public let minAppVersion: String?
        public let maxAppVersion: String?

        public init(
            id: String,
            name: String,
            version: Int,
            iconURL: String? = nil,
            downloadURL: String,
            languages: [String],
            contentRating: Int? = nil,
            baseURL: String? = nil
        ) {
            self.id = id
            self.name = name
            self.version = version
            self.iconURL = iconURL
            self.downloadURL = downloadURL
            self.languages = languages
            self.contentRating = contentRating
            self.baseURL = baseURL
            altNames = nil
            minAppVersion = nil
            maxAppVersion = nil
        }

        /// The language Browse files the source under: its only language, or "all".
        public var lang: String {
            languages.count == 1 ? languages[0] : "all"
        }

        public var isNSFW: Bool {
            (contentRating ?? 0) >= 2
        }

        public var containsNSFW: Bool {
            (contentRating ?? 0) >= 1
        }

        public func packageURL(in list: URL) -> URL? {
            URL(string: downloadURL, relativeTo: list)?.absoluteURL
        }

        public func iconURL(in list: URL) -> URL? {
            iconURL.flatMap { URL(string: $0, relativeTo: list)?.absoluteURL }
        }
    }

    public enum Failure: Error, LocalizedError, Equatable {
        /// A list for Aidoku before 0.7, whose sources use an older ABI this app does not run.
        case legacyFormat
        case notASourceList

        public var errorDescription: String? {
            switch self {
            case .legacyFormat: "This is a source list for old versions of Aidoku, which this app cannot run."
            case .notASourceList: "This is not an Aidoku source list."
            }
        }
    }

    private struct Body: Decodable {
        let name: String?
        let sources: [Entry]
    }

    public init(url: URL, name: String, sources: [Entry]) {
        self.url = url
        self.name = name
        self.sources = sources
    }

    public init(data: Data, url: URL) throws {
        if let body = try? JSONDecoder().decode(Body.self, from: data) {
            self.init(url: url, name: body.name ?? url.host ?? "Source list", sources: body.sources)
            return
        }
        if let array = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]],
           let first = array.first, first["id"] != nil, first["file"] != nil, first["pkg"] == nil {
            throw Failure.legacyFormat
        }
        throw Failure.notASourceList
    }

    /// Whether `data` looks like an Aidoku list rather than a JavaScript extension index.
    public static func isAidokuList(_ data: Data) -> Bool {
        guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return false }
        return object["sources"] is [Any]
    }
}
