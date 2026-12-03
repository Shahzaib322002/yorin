import Foundation

// The values that cross the WebAssembly boundary, laid out as the aidoku-rs bindings (MIT)
// declare them. Field order is the wire order: postcard has no field names.

/// `aidoku::Manga`.
struct AixManga: Hashable, Sendable {
    enum Status: UInt64, Sendable {
        case unknown, ongoing, completed, cancelled, hiatus
    }

    var key: String
    var title: String
    var cover: String?
    var artists: [String]?
    var authors: [String]?
    var description: String?
    var url: String?
    var tags: [String]?
    var status: Status = .unknown
    /// 0 unknown, 1 safe, 2 suggestive, 3 NSFW.
    var contentRating: UInt64 = 0
    /// 0 unknown, 1 left to right, 2 right to left, 3 vertical, 4 webtoon.
    var viewer: UInt64 = 0
    /// 0 always, 1 never.
    var updateStrategy: UInt64 = 0
    var nextUpdateTime: Int64?
    var chapters: [AixChapter]?

    init(key: String, title: String) {
        self.key = key
        self.title = title
    }

    func encode(to writer: inout PostcardWriter) {
        writer.string(key)
        writer.string(title)
        writer.optionalString(cover)
        writer.optionalStrings(artists)
        writer.optionalStrings(authors)
        writer.optionalString(description)
        writer.optionalString(url)
        writer.optionalStrings(tags)
        writer.varint(status.rawValue)
        writer.varint(contentRating)
        writer.varint(viewer)
        writer.varint(updateStrategy)
        writer.optional(nextUpdateTime) { $0.int($1) }
        writer.optional(chapters) { writer, chapters in
            writer.varint(UInt64(chapters.count))
            chapters.forEach { $0.encode(to: &writer) }
        }
    }

    init(from reader: inout PostcardReader) throws {
        key = try reader.string()
        title = try reader.string()
        cover = try reader.optionalString()
        artists = try reader.optionalStrings()
        authors = try reader.optionalStrings()
        description = try reader.optionalString()
        url = try reader.optionalString()
        tags = try reader.optionalStrings()
        status = try Status(rawValue: reader.varint()) ?? .unknown
        contentRating = try reader.varint()
        viewer = try reader.varint()
        updateStrategy = try reader.varint()
        nextUpdateTime = try reader.optional { try $0.int() }
        chapters = try reader.optional { try $0.array { try AixChapter(from: &$0) } }
    }
}

/// `aidoku::Chapter`.
struct AixChapter: Hashable, Sendable {
    var key: String
    var title: String?
    var chapterNumber: Float?
    var volumeNumber: Float?
    /// Seconds since 1970.
    var dateUploaded: Int64?
    var scanlators: [String]?
    var url: String?
    var language: String?
    var thumbnail: String?
    var locked = false

    init(key: String) {
        self.key = key
    }

    func encode(to writer: inout PostcardWriter) {
        writer.string(key)
        writer.optionalString(title)
        writer.optional(chapterNumber) { $0.f32($1) }
        writer.optional(volumeNumber) { $0.f32($1) }
        writer.optional(dateUploaded) { $0.int($1) }
        writer.optionalStrings(scanlators)
        writer.optionalString(url)
        writer.optionalString(language)
        writer.optionalString(thumbnail)
        writer.bool(locked)
    }

    init(from reader: inout PostcardReader) throws {
        key = try reader.string()
        title = try reader.optionalString()
        chapterNumber = try reader.optional { try $0.f32() }
        volumeNumber = try reader.optional { try $0.f32() }
        dateUploaded = try reader.optional { try $0.int() }
        scanlators = try reader.optionalStrings()
        url = try reader.optionalString()
        language = try reader.optionalString()
        thumbnail = try reader.optionalString()
        locked = try reader.bool()
    }
}

/// `aidoku::MangaPageResult`.
struct AixMangaPage: Sendable {
    let entries: [AixManga]
    let hasNextPage: Bool

    init(from reader: inout PostcardReader) throws {
        entries = try reader.array { try AixManga(from: &$0) }
        hasNextPage = try reader.bool()
    }
}

/// `aidoku::Page`, with its `PageContent`.
struct AixPage: Sendable {
    enum Content: Sendable {
        case url(String, context: [String: String]?)
        case text(String)
        /// A descriptor of an image the source drew.
        case image(Int32)
        case zip(url: String, path: String)
    }

    let content: Content
    let thumbnail: String?
    let description: String?

    init(from reader: inout PostcardReader) throws {
        switch try reader.varint() {
        case 0: content = try .url(reader.string(), context: reader.optional { try $0.map() })
        case 1: content = try .text(reader.string())
        case 2: content = try .image(reader.int32())
        case 3: content = try .zip(url: reader.string(), path: reader.string())
        case let other: throw PostcardReader.Failure(description: "Unknown page content \(other)")
        }
        thumbnail = try reader.optionalString()
        _ = try reader.bool()
        description = try reader.optionalString()
    }
}

/// `aidoku::Listing`.
public struct AixListing: Hashable, Sendable, Decodable {
    public let id: String
    public let name: String
    /// 0 grid, 1 list.
    public let kind: Int

    init(id: String, name: String, kind: Int = 0) {
        self.id = id
        self.name = name
        self.kind = kind
    }

    init(from reader: inout PostcardReader) throws {
        id = try reader.string()
        name = try reader.string()
        kind = try Int(reader.varint())
    }

    func encode(to writer: inout PostcardWriter) {
        writer.string(id)
        writer.string(name)
        writer.varint(UInt64(kind))
    }

    private enum CodingKeys: String, CodingKey {
        case id, name, kind
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        // Either may be left out; each defaults to the other.
        let name = try container.decodeIfPresent(String.self, forKey: .name)
        let id = try container.decodeIfPresent(String.self, forKey: .id)
        guard let label = id ?? name else {
            let context = DecodingError.Context(codingPath: decoder.codingPath, debugDescription: "No id or name")
            throw DecodingError.keyNotFound(CodingKeys.id, context)
        }
        self.id = id ?? label
        self.name = name ?? label
        kind = try container.decodeIfPresent(Int.self, forKey: .kind) ?? 0
    }
}

/// `aidoku::FilterValue`: one filter's state, sent with a search.
enum AixFilterValue: Hashable, Sendable {
    case text(id: String, value: String)
    case sort(id: String, index: Int32, ascending: Bool)
    /// `value` is 1 for included, 0 for excluded.
    case check(id: String, value: Int32)
    case select(id: String, value: String)
    case multiSelect(id: String, included: [String], excluded: [String])
    case range(id: String, from: Float?, to: Float?)

    func encode(to writer: inout PostcardWriter) {
        switch self {
        case let .text(id, value): writer.varint(0)
            writer.string(id)
            writer.string(value)
        case let .sort(id, index, ascending): writer.varint(1)
            writer.string(id)
            writer.int(Int64(index))
            writer.bool(ascending)
        case let .check(id, value): writer.varint(2)
            writer.string(id)
            writer.int(Int64(value))
        case let .select(id, value): writer.varint(3)
            writer.string(id)
            writer.string(value)
        case let .multiSelect(id, included, excluded): writer.varint(4)
            writer.string(id)
            writer.strings(included)
            writer.strings(excluded)
        case let .range(id, from, to): writer.varint(5)
            writer.string(id)
            writer.optional(from) { $0.f32($1) }
            writer.optional(to) { $0.f32($1) }
        }
    }
}

/// `aidoku::ImageResponse`: what `process_page_image` receives.
struct AixImageResponse {
    let code: Int
    let headers: [String: String]
    let requestURL: String?
    let requestHeaders: [String: String]
    let image: Int32

    func encode(to writer: inout PostcardWriter) {
        writer.varint(UInt64(max(code, 0)))
        writer.map(headers)
        writer.optionalString(requestURL)
        writer.map(requestHeaders)
        writer.int(Int64(image))
    }
}

extension PostcardWriter {
    static func encode(_ body: (inout PostcardWriter) -> Void) -> [UInt8] {
        var writer = PostcardWriter()
        body(&writer)
        return writer.bytes
    }
}
