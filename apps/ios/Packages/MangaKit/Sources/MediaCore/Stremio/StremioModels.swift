import Foundation

/// A catalog entry (`metas[]`): enough for a poster and to open the show page.
public struct StremioMetaPreview: Sendable, Hashable, Codable {
    public var id: String
    public var type: String
    public var name: String
    public var poster: String?
    public var background: String?
    public var logo: String?
    public var description: String?
    public var releaseInfo: String?
    /// Out of 10; nil when missing or zero.
    public var imdbRating: Double?
    public var genres: [String]

    public init(
        id: String,
        type: String,
        name: String,
        poster: String? = nil,
        background: String? = nil,
        logo: String? = nil,
        description: String? = nil,
        releaseInfo: String? = nil,
        imdbRating: Double? = nil,
        genres: [String] = []
    ) {
        self.id = id
        self.type = type
        self.name = name
        self.poster = poster
        self.background = background
        self.logo = logo
        self.description = description
        self.releaseInfo = releaseInfo
        self.imdbRating = imdbRating
        self.genres = genres
    }

    /// The first year in `releaseInfo` ("2008–2013", "2010").
    public var year: Int? {
        StremioJSON.year(releaseInfo)
    }

    /// The library url: `type/id`.
    public var ref: StremioRef {
        StremioRef(type: type, id: id)
    }
}

/// An episode (or a movie's video) in a meta's `videos`.
public struct StremioVideo: Sendable, Hashable, Codable {
    public var id: String
    public var title: String?
    public var season: Int?
    public var episode: Int?
    /// Milliseconds since 1970.
    public var releasedMs: Int64?
    public var thumbnail: String?
    public var overview: String?
    /// Out of 10; nil when missing or zero.
    public var rating: Double?

    public init(
        id: String,
        title: String? = nil,
        season: Int? = nil,
        episode: Int? = nil,
        releasedMs: Int64? = nil,
        thumbnail: String? = nil,
        overview: String? = nil,
        rating: Double? = nil
    ) {
        self.id = id
        self.title = title
        self.season = season
        self.episode = episode
        self.releasedMs = releasedMs
        self.thumbnail = thumbnail
        self.overview = overview
        self.rating = rating
    }
}

/// A meta link (`links[]`): IMDb, genres, cast, share.
public struct StremioMetaLink: Sendable, Hashable, Codable {
    public var name: String
    public var category: String
    public var url: String

    public init(name: String, category: String, url: String) {
        self.name = name
        self.category = category
        self.url = url
    }
}

/// A full `meta`.
public struct StremioMeta: Sendable, Hashable, Codable {
    public var id: String
    public var type: String
    public var name: String
    public var poster: String?
    public var background: String?
    public var logo: String?
    public var description: String?
    public var releaseInfo: String?
    /// The `released` date as given (ISO 8601).
    public var released: String?
    public var runtime: String?
    public var imdbRating: Double?
    public var genres: [String]
    public var cast: [String]
    public var directors: [String]
    public var writers: [String]
    public var country: String?
    public var awards: String?
    public var status: String?
    public var imdbID: String?
    /// Cinemeta's `moviedb_id`.
    public var tmdbID: Int64?
    public var videos: [StremioVideo]
    public var links: [StremioMetaLink]
    /// YouTube ids of trailers (`trailerStreams[].ytId`, else `trailers[].source`).
    public var trailers: [String]
    /// `behaviorHints.defaultVideoId`: a movie's one playable video.
    public var defaultVideoId: String?

    public init(
        id: String,
        type: String,
        name: String,
        poster: String? = nil,
        background: String? = nil,
        logo: String? = nil,
        description: String? = nil,
        releaseInfo: String? = nil,
        released: String? = nil,
        runtime: String? = nil,
        imdbRating: Double? = nil,
        genres: [String] = [],
        cast: [String] = [],
        directors: [String] = [],
        writers: [String] = [],
        country: String? = nil,
        awards: String? = nil,
        status: String? = nil,
        imdbID: String? = nil,
        tmdbID: Int64? = nil,
        videos: [StremioVideo] = [],
        links: [StremioMetaLink] = [],
        trailers: [String] = [],
        defaultVideoId: String? = nil
    ) {
        self.id = id
        self.type = type
        self.name = name
        self.poster = poster
        self.background = background
        self.logo = logo
        self.description = description
        self.releaseInfo = releaseInfo
        self.released = released
        self.runtime = runtime
        self.imdbRating = imdbRating
        self.genres = genres
        self.cast = cast
        self.directors = directors
        self.writers = writers
        self.country = country
        self.awards = awards
        self.status = status
        self.imdbID = imdbID
        self.tmdbID = tmdbID
        self.videos = videos
        self.links = links
        self.trailers = trailers
        self.defaultVideoId = defaultVideoId
    }

    public var year: Int? {
        StremioJSON.year(releaseInfo)
    }

    public var isMovie: Bool {
        type == "movie"
    }

    /// The video a movie plays: `defaultVideoId`, its only video, else the meta id.
    public var movieVideoId: String {
        defaultVideoId ?? (videos.count == 1 ? videos[0].id : id)
    }

    /// The trailers as YouTube watch URLs.
    public var trailerURLs: [String] {
        trailers.map { StremioStreams.youTubeURL($0) }
    }
}

/// A subtitle track from a subtitles add-on or a stream.
public struct StremioSubtitle: Sendable, Hashable, Codable {
    public var id: String?
    public var url: String
    public var lang: String?
    /// A name to show for it ("English", "English (forced)"), when the stream gave one (plugins do).
    public var label: String?

    public init(id: String? = nil, url: String, lang: String? = nil, label: String? = nil) {
        self.id = id
        self.url = url
        self.lang = lang
        self.label = label
    }
}

/// A stream as an add-on returned it; `StremioStreams.map` decides what the app can do with it.
public struct StremioStream: Sendable, Hashable, Codable {
    public var url: String?
    public var ytId: String?
    public var externalUrl: String?
    public var infoHash: String?
    /// The file to play in a torrent (`infoHash` streams).
    public var fileIdx: Int?
    /// Torrent peer sources: `tracker:<url>`, `dht:<hash>` or bare tracker URLs.
    public var sources: [String]
    public var name: String?
    public var title: String?
    public var description: String?
    /// `behaviorHints.proxyHeaders.request`.
    public var headers: [String: String]
    public var notWebReady: Bool
    public var bingeGroup: String?
    public var filename: String?
    public var videoSize: Int64?
    public var videoHash: String?
    public var subtitles: [StremioSubtitle]

    public init(
        url: String? = nil,
        ytId: String? = nil,
        externalUrl: String? = nil,
        infoHash: String? = nil,
        fileIdx: Int? = nil,
        sources: [String] = [],
        name: String? = nil,
        title: String? = nil,
        description: String? = nil,
        headers: [String: String] = [:],
        notWebReady: Bool = false,
        bingeGroup: String? = nil,
        filename: String? = nil,
        videoSize: Int64? = nil,
        videoHash: String? = nil,
        subtitles: [StremioSubtitle] = []
    ) {
        self.url = url
        self.ytId = ytId
        self.externalUrl = externalUrl
        self.infoHash = infoHash
        self.fileIdx = fileIdx
        self.sources = sources
        self.name = name
        self.title = title
        self.description = description
        self.headers = headers
        self.notWebReady = notWebReady
        self.bingeGroup = bingeGroup
        self.filename = filename
        self.videoSize = videoSize
        self.videoHash = videoHash
        self.subtitles = subtitles
    }
}

/// `type/id`, how Stremio entries (and episodes, with a video id) are stored in the library.
public struct StremioRef: Sendable, Hashable, Codable {
    public var type: String
    public var id: String

    public init(type: String, id: String) {
        self.type = type
        self.id = id
    }

    public var url: String {
        "\(type)/\(id)"
    }

    /// Splits at the first `/`; ids may hold `:` and further `/`.
    public static func parse(_ url: String) -> StremioRef? {
        guard let slash = url.firstIndex(of: "/"), slash != url.startIndex else { return nil }
        let id = url[url.index(after: slash)...]
        guard !id.isEmpty else { return nil }
        return StremioRef(type: String(url[..<slash]), id: String(id))
    }
}

/// Parsers for catalog, meta, stream and subtitles responses. All of them skip entries they can't use.
public enum StremioParser {
    /// Catalog `metas[]`, duplicates by id dropped.
    public static func catalog(_ data: Data) -> [StremioMetaPreview] {
        var seen = Set<String>()
        return StremioJSON.objects(StremioJSON.object(data), "metas").compactMap(preview).filter {
            seen.insert($0.id).inserted
        }
    }

    public static func preview(_ obj: [String: Any]) -> StremioMetaPreview? {
        guard let id = StremioJSON.text(obj, "id") ?? StremioJSON.text(obj, "imdb_id"),
              let name = StremioJSON.text(obj, "name")
        else { return nil }
        let genres = StremioJSON.list(obj, "genres")
        return StremioMetaPreview(
            id: id,
            type: StremioJSON.text(obj, "type") ?? "movie",
            name: name,
            poster: StremioJSON.text(obj, "poster"),
            background: StremioJSON.text(obj, "background"),
            logo: StremioJSON.text(obj, "logo"),
            description: StremioJSON.text(obj, "description"),
            releaseInfo: StremioJSON.text(obj, "releaseInfo") ?? StremioJSON.text(obj, "year"),
            imdbRating: positive(StremioJSON.number(obj, "imdbRating")),
            genres: genres.isEmpty ? StremioJSON.list(obj, "genre") : genres
        )
    }

    /// The `meta` object, or nil when missing or without an id.
    public static func meta(_ data: Data) -> StremioMeta? {
        guard let obj = StremioJSON.object(data)?["meta"] as? [String: Any],
              let id = StremioJSON.text(obj, "id") ?? StremioJSON.text(obj, "imdb_id")
        else { return nil }
        let links = StremioJSON.objects(obj, "links").compactMap { link -> StremioMetaLink? in
            guard let name = StremioJSON.text(link, "name"), let url = StremioJSON.text(link, "url") else { return nil }
            return StremioMetaLink(name: name, category: StremioJSON.text(link, "category") ?? "", url: url)
        }
        func linked(_ category: String) -> [String] {
            links.filter { $0.category.caseInsensitiveCompare(category) == .orderedSame }.map(\.name)
        }
        func listOrLinks(_ keys: [String], _ category: String) -> [String] {
            for key in keys {
                let values = StremioJSON.list(obj, key)
                if !values.isEmpty {
                    return values
                }
            }
            return linked(category)
        }
        let imdb = StremioJSON.text(obj, "imdb_id") ?? (isIMDbID(id) ? id : nil)
        return StremioMeta(
            id: id,
            type: StremioJSON.text(obj, "type") ?? "movie",
            name: StremioJSON.text(obj, "name") ?? id,
            poster: StremioJSON.text(obj, "poster"),
            background: StremioJSON.text(obj, "background"),
            logo: StremioJSON.text(obj, "logo"),
            description: StremioJSON.text(obj, "description"),
            releaseInfo: StremioJSON.text(obj, "releaseInfo") ?? StremioJSON.text(obj, "year"),
            released: StremioJSON.text(obj, "released"),
            runtime: StremioJSON.text(obj, "runtime"),
            imdbRating: positive(StremioJSON.number(obj, "imdbRating")),
            genres: listOrLinks(["genres", "genre"], "genres"),
            cast: listOrLinks(["cast"], "cast"),
            directors: listOrLinks(["director"], "directors"),
            writers: listOrLinks(["writer"], "writers"),
            country: StremioJSON.text(obj, "country"),
            awards: StremioJSON.text(obj, "awards"),
            status: StremioJSON.text(obj, "status"),
            imdbID: imdb,
            tmdbID: StremioJSON.int64(obj, "moviedb_id"),
            videos: StremioJSON.objects(obj, "videos").compactMap(video),
            links: links,
            trailers: trailerIDs(obj),
            defaultVideoId: StremioJSON.text(obj["behaviorHints"] as? [String: Any] ?? [:], "defaultVideoId")
        )
    }

    /// `trailerStreams[].ytId`, else `trailers[].source`, duplicates dropped.
    private static func trailerIDs(_ obj: [String: Any]) -> [String] {
        var trailers = StremioJSON.objects(obj, "trailerStreams").compactMap { StremioJSON.text($0, "ytId") }
        if trailers.isEmpty {
            trailers = StremioJSON.objects(obj, "trailers").compactMap { StremioJSON.text($0, "source") }
        }
        var seen = Set<String>()
        return trailers.filter { seen.insert($0).inserted }
    }

    private static func video(_ obj: [String: Any]) -> StremioVideo? {
        guard let id = StremioJSON.text(obj, "id") else { return nil }
        return StremioVideo(
            id: id,
            title: StremioJSON.text(obj, "name") ?? StremioJSON.text(obj, "title"),
            season: StremioJSON.int(obj, "season"),
            episode: StremioJSON.int(obj, "episode") ?? StremioJSON.int(obj, "number"),
            releasedMs: StremioJSON.dateMs(StremioJSON.text(obj, "released") ?? StremioJSON.text(obj, "firstAired")),
            thumbnail: StremioJSON.text(obj, "thumbnail"),
            overview: StremioJSON.text(obj, "overview") ?? StremioJSON.text(obj, "description"),
            rating: positive(StremioJSON.number(obj, "rating"))
        )
    }

    /// `streams[]`; entries with none of url, ytId, externalUrl or infoHash are dropped.
    public static func streams(_ data: Data) -> [StremioStream] {
        StremioJSON.objects(StremioJSON.object(data), "streams").compactMap(stream)
    }

    /// Whether the answer says `"partial": true` (the engine answered before the extension finished).
    public static func isPartial(_ data: Data) -> Bool {
        (StremioJSON.object(data)?["partial"] as? Bool) == true
    }

    private static func stream(_ obj: [String: Any]) -> StremioStream? {
        let hints = obj["behaviorHints"] as? [String: Any] ?? [:]
        let request = (hints["proxyHeaders"] as? [String: Any])?["request"] as? [String: Any] ?? [:]
        var headers: [String: String] = [:]
        for (key, value) in request {
            if let value = value as? String {
                headers[key] = value
            }
        }
        let stream = StremioStream(
            url: StremioJSON.text(obj, "url"),
            ytId: StremioJSON.text(obj, "ytId"),
            externalUrl: StremioJSON.text(obj, "externalUrl"),
            infoHash: StremioJSON.text(obj, "infoHash"),
            fileIdx: StremioJSON.int(obj, "fileIdx"),
            sources: StremioJSON.strings(obj, "sources") ?? [],
            name: StremioJSON.text(obj, "name"),
            title: StremioJSON.text(obj, "title"),
            description: StremioJSON.text(obj, "description"),
            headers: headers,
            notWebReady: StremioJSON.bool(hints, "notWebReady") ?? false,
            bingeGroup: StremioJSON.text(hints, "bingeGroup"),
            filename: StremioJSON.text(hints, "filename"),
            videoSize: StremioJSON.int64(hints, "videoSize"),
            videoHash: StremioJSON.text(hints, "videoHash"),
            subtitles: subtitleList(obj["subtitles"])
        )
        let usable = stream.url != nil || stream.ytId != nil || stream.externalUrl != nil || stream.infoHash != nil
        return usable ? stream : nil
    }

    /// `subtitles[]`, entries without a url and repeated urls dropped.
    public static func subtitles(_ data: Data) -> [StremioSubtitle] {
        subtitleList(StremioJSON.object(data)?["subtitles"])
    }

    private static func subtitleList(_ value: Any?) -> [StremioSubtitle] {
        var seen = Set<String>()
        return ((value as? [Any]) ?? []).compactMap { item -> StremioSubtitle? in
            guard let obj = item as? [String: Any], let url = StremioJSON.text(obj, "url"),
                  seen.insert(url).inserted
            else { return nil }
            return StremioSubtitle(id: StremioJSON.text(obj, "id"), url: url, lang: StremioJSON.text(obj, "lang"))
        }
    }

    /// `tt` followed by digits only.
    public static func isIMDbID(_ id: String) -> Bool {
        id.count > 2 && id.hasPrefix("tt") && id.dropFirst(2).allSatisfy { $0.isASCII && $0.isNumber }
    }

    private static func positive(_ value: Double?) -> Double? {
        guard let value, value > 0 else { return nil }
        return value
    }
}
