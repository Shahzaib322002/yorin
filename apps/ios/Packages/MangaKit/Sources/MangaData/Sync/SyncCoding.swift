import Foundation

// Compact JSON for the bulky parts of a snapshot (one entry per manga and per chapter with
// state): fields at their default that never changed are left out and read back as defaults.

extension KeyedEncodingContainer {
    mutating func encode<V: SyncValue>(_ stamped: Stamped<V>, forKey key: Key, unless defaultValue: V) throws {
        guard stamped.updatedAt != 0 || stamped.value != defaultValue else { return }
        try encode(stamped, forKey: key)
    }

    mutating func encodeUnlessZero(_ value: Millis, forKey key: Key) throws {
        guard value != 0 else { return }
        try encode(value, forKey: key)
    }
}

extension KeyedDecodingContainer {
    func decode<V: SyncValue>(_ key: Key, default defaultValue: V) throws -> Stamped<V> {
        try decodeIfPresent(Stamped<V>.self, forKey: key) ?? Stamped(defaultValue)
    }
}

extension SyncChapter: Codable {
    enum CodingKeys: String, CodingKey {
        case url = "u", info = "i", read = "r", bookmark = "b", lastPageRead = "p", lastPageDevice = "pd"
        case lastRead = "h", timeRead = "ht", historyCleared = "hc"
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        url = try container.decode(String.self, forKey: .url)
        info = try container.decodeIfPresent(SyncChapterInfo.self, forKey: .info)
        read = try container.decode(.read, default: false)
        bookmark = try container.decode(.bookmark, default: false)
        lastPageRead = try container.decode(.lastPageRead, default: 0)
        // A malformed device never costs the chapter: it only labels the position.
        lastPageDevice = try? container.decodeIfPresent(SyncPositionDevice.self, forKey: .lastPageDevice)
        lastRead = try container.decodeIfPresent(Millis.self, forKey: .lastRead) ?? 0
        timeRead = try container.decodeIfPresent(Millis.self, forKey: .timeRead) ?? 0
        historyCleared = try container.decodeIfPresent(Millis.self, forKey: .historyCleared) ?? 0
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(url, forKey: .url)
        try container.encodeIfPresent(info, forKey: .info)
        try container.encode(read, forKey: .read, unless: false)
        try container.encode(bookmark, forKey: .bookmark, unless: false)
        try container.encode(lastPageRead, forKey: .lastPageRead, unless: 0)
        try container.encodeIfPresent(lastPageDevice, forKey: .lastPageDevice)
        try container.encodeUnlessZero(lastRead, forKey: .lastRead)
        try container.encodeUnlessZero(timeRead, forKey: .timeRead)
        try container.encodeUnlessZero(historyCleared, forKey: .historyCleared)
    }
}

extension SyncManga: Codable {
    enum CodingKeys: String, CodingKey {
        case source = "s", url = "u", title = "t", author = "au", artist = "ar", genre = "g", status = "st"
        case thumbnailURL = "th", sourceName = "sn"
        case library = "l", viewerFlags = "v", chapterFlags = "cf", categories = "c", customInfo = "e"
        case tracks = "tr", chapters = "ch", excludedScanlators = "xs"
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        key = try SyncMangaKey(
            source: container.decode(Int64.self, forKey: .source),
            url: container.decode(String.self, forKey: .url)
        )
        title = try container.decodeIfPresent(String.self, forKey: .title) ?? ""
        author = try container.decodeIfPresent(String.self, forKey: .author)
        artist = try container.decodeIfPresent(String.self, forKey: .artist)
        genre = try container.decodeIfPresent(String.self, forKey: .genre)
        status = try container.decodeIfPresent(Int.self, forKey: .status) ?? 0
        thumbnailURL = try container.decodeIfPresent(String.self, forKey: .thumbnailURL)
        sourceName = try container.decodeIfPresent(String.self, forKey: .sourceName)
        library = try container.decode(.library, default: SyncLibraryState(favorite: false, dateAdded: 0))
        viewerFlags = try container.decode(.viewerFlags, default: 0)
        chapterFlags = try container.decode(.chapterFlags, default: 0)
        excludedScanlators = try container.decode(.excludedScanlators, default: [])
        categories = try container.decode(.categories, default: [])
        customInfo = try container.decode(.customInfo, default: nil)
        tracks = try container.decodeIfPresent([SyncTrack].self, forKey: .tracks) ?? []
        chapters = try container.decodeIfPresent([SyncChapter].self, forKey: .chapters) ?? []
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(key.source, forKey: .source)
        try container.encode(key.url, forKey: .url)
        try container.encode(title, forKey: .title)
        try container.encodeIfPresent(author, forKey: .author)
        try container.encodeIfPresent(artist, forKey: .artist)
        try container.encodeIfPresent(genre, forKey: .genre)
        if status != 0 {
            try container.encode(status, forKey: .status)
        }
        try container.encodeIfPresent(thumbnailURL, forKey: .thumbnailURL)
        try container.encodeIfPresent(sourceName, forKey: .sourceName)
        try container.encode(library, forKey: .library)
        try container.encode(viewerFlags, forKey: .viewerFlags, unless: 0)
        try container.encode(chapterFlags, forKey: .chapterFlags, unless: 0)
        try container.encode(excludedScanlators, forKey: .excludedScanlators, unless: [])
        try container.encode(categories, forKey: .categories, unless: [])
        try container.encode(customInfo, forKey: .customInfo, unless: nil)
        if !tracks.isEmpty {
            try container.encode(tracks, forKey: .tracks)
        }
        if !chapters.isEmpty {
            try container.encode(chapters, forKey: .chapters)
        }
    }
}

extension SyncCategory: Codable {
    enum CodingKeys: String, CodingKey {
        case id, name = "n", order = "o", flags = "f", sort = "so", deleted = "x"
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(String.self, forKey: .id)
        name = try container.decode(Stamped<String>.self, forKey: .name)
        order = try container.decode(Stamped<Int>.self, forKey: .order)
        flags = try container.decode(Stamped<Int>.self, forKey: .flags)
        sort = try container.decode(.sort, default: "")
        deleted = try container.decode(Stamped<Bool>.self, forKey: .deleted)
    }

    /// `sort` is left out until it has been set, so files stay as older builds wrote them.
    public func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(id, forKey: .id)
        try container.encode(name, forKey: .name)
        try container.encode(order, forKey: .order)
        try container.encode(flags, forKey: .flags)
        try container.encode(sort, forKey: .sort, unless: "")
        try container.encode(deleted, forKey: .deleted)
    }
}
