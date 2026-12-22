import Foundation
import MangaData
import MediaCore

/// Ids for a title from a CloudStream engine's catalog (`cs3:…`) whose meta gave neither `imdb_id` nor `moviedb_id`:
/// Cinemeta's search by name and year, accepted only for the same type, a year within one and an equal normalized
/// name (`StremioLibrary.cinemetaMatch`). Found ids are kept in memory for the session (keyed by the title's engine
/// id, so an unsaved title is searched once too) and stored with the entry when there is one.
@MainActor
enum EngineTitleIDs {
    struct Found: Equatable {
        var imdb: String
        var tmdb: Int?
    }

    /// Titles searched this session; a nil value is a search that found nothing (not repeated).
    private static var session: [String: Found?] = [:]

    /// What `resolve` needs to know about the title; `search` is replaceable for tests.
    static var searcher: (String, Int?, Bool) async -> Found? = { name, year, movie in
        await search(name: name, year: year, movie: movie).map { Found(imdb: $0.imdb, tmdb: $0.tmdb) }
    }

    static func forgetSession() {
        session = [:]
    }

    /// The ids for the title, from the session or Cinemeta; stored with `mediaID`'s entry when it exists. `name` and
    /// `year` fall back to the entry's own when the caller has none.
    static func resolve(
        database: AppDatabase,
        key: String,
        mediaID: Int64?,
        name: String?,
        year: Int?,
        movie: Bool
    ) async -> Found? {
        if let known = session[key] {
            return known
        }
        var name = name?.trimmingCharacters(in: .whitespacesAndNewlines)
        var year = year
        if let mediaID, name?.isEmpty != false || year == nil,
           let media = await (try? database.media(id: mediaID)) {
            if name?.isEmpty != false {
                name = media.title
            }
            year = year ?? media.year
        }
        let found = await searcher(name ?? "", year, movie)
        session[key] = .some(found)
        if let found, let mediaID {
            var ids = ["imdb": found.imdb]
            if let tmdb = found.tmdb {
                ids["tmdb"] = String(tmdb)
            }
            let stored = await (try? database.externalIDs(mediaID: mediaID)) ?? [:]
            try? await database.setExternalIDs(mediaID: mediaID, ids.filter { stored[$0.key] == nil })
        }
        return found
    }

    static func search(name: String, year: Int?, movie: Bool) async -> (imdb: String, tmdb: Int?)? {
        guard year != nil, let url = AnimeStremio.cinemetaSearchURL(title: name, movie: movie) else { return nil }
        var request = URLRequest(url: url)
        request.timeoutInterval = 8
        guard let (data, response) = try? await TrackerHTTP.session.data(for: request),
              (response as? HTTPURLResponse)?.statusCode == 200 else { return nil }
        return StremioLibrary.cinemetaMatch(searchJSON: data, name: name, year: year, movie: movie)
    }

    /// The log line for a title's ids.
    static func logLine(title: String, year: Int?, imdb: String?, tmdb: Int?, via: String) -> String {
        "STREAMLOOKUP ids for \(title) (\(year.map(String.init) ?? "no year")): "
            + "imdb=\(imdb ?? "none") tmdb=\(tmdb.map(String.init) ?? "none") via \(via)"
    }
}
