import Foundation
import MangaData

/// Kitsu's anime side, on the same login: library entries with `anime` media, and Algolia search of anime. As for
/// manga, a Kitsu row keeps the library entry id in `remote_id` and the anime id in its URL.
extension KitsuAPI {
    static let algoliaAnimeFilter = "&facetFilters=%5B%22kind%3Aanime%22%5D&attributesToRetrieve=%5B%22synopsis%22%2C"
        + "%22canonicalTitle%22%2C%22episodeCount%22%2C%22posterImage%22%2C%22startDate%22%2C%22subtype%22%2C"
        + "%22endDate%22%2C%20%22id%22%5D"

    static func animeURL(_ id: Int64) -> String {
        "https://kitsu.io/anime/\(id)"
    }

    func findAnimeEntryRequest(animeID: Int64, userID: String) -> URLRequest {
        authorized(URL(string: "\(Self.baseURL)library-entries?filter%5Banime_id%5D=\(animeID)"
                + "&filter%5Buser_id%5D=\(userID)&include=anime")!)
    }

    func animeEntryRequest(libraryID: Int64) -> URLRequest {
        authorized(URL(string: "\(Self.baseURL)library-entries?filter%5Bid%5D=\(libraryID)&include=anime")!)
    }

    func addAnimeRequest(_ track: MediaTrackRecord, animeID: Int64, userID: String) -> URLRequest {
        let status = track.animeStatus
        let data: [String: Any] = [
            "type": "libraryEntries",
            "attributes": [
                "status": status.kitsuName,
                "progress": track.progress,
                "reconsuming": status == .rewatching,
                "private": track.isPrivate,
            ],
            "relationships": [
                "user": ["data": ["id": userID, "type": "users"]],
                "media": ["data": ["id": animeID, "type": "anime"]],
            ],
        ]
        return authorized(TrackerHTTP.jsonRequest(
            URL(string: "\(Self.baseURL)library-entries")!, body: ["data": data], contentType: Self.jsonAPI
        ))
    }

    /// Progress capped at the total, score in twentieths, `null` clearing an unset score or date.
    func updateAnimeRequest(_ track: MediaTrackRecord) -> URLRequest {
        let status = track.animeStatus
        let progress = track.totalEpisodes > 0 ? min(track.totalEpisodes, track.progress) : track.progress
        let attributes: [String: Any] = [
            "status": status.kitsuName,
            "progress": progress,
            "reconsuming": status == .rewatching,
            "ratingTwenty": track.score > 0 ? String(Int(track.score * 2)) as Any : NSNull(),
            "startedAt": Self.isoDate(fromMillis: track.startDate) ?? NSNull(),
            "finishedAt": Self.isoDate(fromMillis: track.finishDate) ?? NSNull(),
            "private": track.isPrivate,
        ]
        let libraryID = track.libraryID ?? track.remoteID
        let body: [String: Any] = ["data": ["type": "libraryEntries", "id": libraryID, "attributes": attributes]]
        return authorized(TrackerHTTP.jsonRequest(
            URL(string: "\(Self.baseURL)library-entries/\(libraryID)")!,
            method: "PATCH", body: body, contentType: Self.jsonAPI
        ))
    }

    static func algoliaAnimeRequest(query: String, key: String) -> URLRequest {
        var allowed = CharacterSet.alphanumerics
        allowed.insert(charactersIn: "-._~")
        let encoded = query.addingPercentEncoding(withAllowedCharacters: allowed) ?? query
        var request = TrackerHTTP.jsonRequest(algoliaURL, body: ["params": "query=\(encoded)\(algoliaAnimeFilter)"])
        request.setValue(algoliaAppID, forHTTPHeaderField: "X-Algolia-Application-Id")
        request.setValue(key, forHTTPHeaderField: "X-Algolia-API-Key")
        return request
    }

    // MARK: Calls

    func animeSearch(_ query: String) async throws -> [TrackerMedia] {
        let key = try await Self.parseAlgoliaKey(send(authorized(Self.algoliaKeyURL), step: "Searching Kitsu"))
        let (data, response) = try await TrackerHTTP.data(
            for: Self.algoliaAnimeRequest(query: query, key: key), step: "Searching Kitsu", session: session
        )
        if response.statusCode == 429 {
            throw TrackerError.rateLimited(.kitsu, retryAfter: TrackerHTTP.retryAfter(response))
        }
        guard (200 ..< 300).contains(response.statusCode) else {
            throw TrackerError.api("Kitsu search returned HTTP \(response.statusCode).")
        }
        return try Self.parseAnimeSearch(data)
    }

    func findAnimeEntry(animeID: Int64, userID: String) async throws -> RemoteAnimeEntry? {
        try await Self.parseAnimeEntries(send(findAnimeEntryRequest(animeID: animeID, userID: userID))).first
    }

    func animeEntry(libraryID: Int64) async throws -> RemoteAnimeEntry? {
        try await Self.parseAnimeEntries(send(animeEntryRequest(libraryID: libraryID))).first
    }

    /// Adds the anime; returns the new library entry id.
    func addAnime(_ track: MediaTrackRecord, animeID: Int64, userID: String) async throws -> Int64 {
        try await Self.parseCreatedID(send(addAnimeRequest(track, animeID: animeID, userID: userID)))
    }

    func updateAnime(_ track: MediaTrackRecord) async throws {
        _ = try await send(updateAnimeRequest(track))
    }

    // MARK: Parsing

    static func parseAnimeSearch(_ data: Data) throws -> [TrackerMedia] {
        let hits = try object(data)["hits"] as? [[String: Any]] ?? []
        return hits.compactMap { hit in
            guard let id = int64Value(hit["id"]), let title = hit["canonicalTitle"] as? String else { return nil }
            let poster = hit["posterImage"] as? [String: Any]
            return TrackerMedia(
                tracker: .kitsu,
                id: id,
                title: title,
                cover: poster?["original"] as? String,
                format: (hit["subtype"] as? String)?.uppercased(),
                status: hit["endDate"] is String ? "Finished" : "Airing",
                chapters: (hit["episodeCount"] as? Int).flatMap { $0 > 0 ? $0 : nil },
                summary: hit["synopsis"] as? String,
                url: animeURL(id),
                year: (hit["startDate"] as? String).flatMap { Int($0.prefix(4)) }
            )
        }
    }

    /// Library entries with their included anime.
    static func parseAnimeEntries(_ data: Data) throws -> [RemoteAnimeEntry] {
        let root = try object(data)
        let entries = root["data"] as? [[String: Any]] ?? []
        let included = root["included"] as? [[String: Any]] ?? []
        return entries.compactMap { entry in
            guard let libraryID = int64Value(entry["id"]),
                  let attributes = entry["attributes"] as? [String: Any] else { return nil }
            let relationships = entry["relationships"] as? [String: Any]
            let ref = ((relationships?["anime"] ?? relationships?["media"]) as? [String: Any])?["data"]
                as? [String: Any]
            let anime = included.first { stringValue($0["id"]) == stringValue(ref?["id"]) } ?? included.first
            let animeAttributes = anime?["attributes"] as? [String: Any] ?? [:]
            let animeID = int64Value(anime?["id"]) ?? 0
            return RemoteAnimeEntry(
                tracker: .kitsu,
                remoteID: libraryID,
                animeID: animeID,
                libraryID: libraryID,
                title: animeAttributes["canonicalTitle"] as? String ?? "",
                progress: attributes["progress"] as? Int ?? 0,
                totalEpisodes: animeAttributes["episodeCount"] as? Int ?? 0,
                status: AnimeStatus(
                    kitsuName: attributes["status"] as? String ?? "",
                    reconsuming: attributes["reconsuming"] as? Bool ?? false
                ),
                score: (stringValue(attributes["ratingTwenty"]).flatMap(Double.init) ?? 0) / 2,
                startDate: millis(fromISODate: attributes["startedAt"] as? String),
                finishDate: millis(fromISODate: attributes["finishedAt"] as? String),
                updatedAt: millis(fromISODate: attributes["updatedAt"] as? String),
                isPrivate: attributes["private"] as? Bool ?? false,
                url: animeID > 0 ? animeURL(animeID) : "",
                airing: (animeAttributes["status"] as? String).map { $0 != "finished" }
            )
        }
    }
}
