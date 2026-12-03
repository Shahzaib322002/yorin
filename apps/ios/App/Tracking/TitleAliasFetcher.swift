import Foundation
import MangaData

/// Looks up English titles for library series (`docs/english-titles.md`): AniList by id (25 per request, GraphQL
/// aliases), MyAnimeList's `alternative_titles.en` by id, and the strict AniList search (10 per request). Public
/// endpoints, no login. Requests are spaced out; a 429 or a network failure ends the pass with what it has.
struct TitleAliasFetcher {
    static let idBatch = 25
    static let searchBatch = 10
    static let aniListSpacing: Duration = .milliseconds(2500)
    static let malSpacing: Duration = .seconds(1)
    static let passLimit = 500

    struct Stop: Error {}

    var send: @Sendable (URLRequest) async throws -> (Data, HTTPURLResponse) = { request in
        try await TrackerHTTP.data(for: request, step: "Looking up English titles")
    }

    var pause: @Sendable (Duration) async throws -> Void = { try await Task.sleep(for: $0) }

    /// Looks up the subjects and returns the rows to save. Stops early (keeping what it found) on a 429, a network
    /// failure or cancellation.
    func fetch(_ subjects: [TitleAliasSubject], now: @Sendable () -> Millis = { .now }) async -> [TitleAliasRecord] {
        var rows: [TitleAliasRecord] = []
        var mal: [(TitleAliasSubject, Int64)] = []
        var search: [TitleAliasSubject] = []
        var aniList: [(TitleAliasSubject, Int64)] = []
        for subject in subjects.prefix(Self.passLimit) {
            switch subject.wanted {
            case let .aniList(id): aniList.append((subject, id))
            case let .myAnimeList(id): mal.append((subject, id))
            case .search: search.append(subject)
            }
        }
        var requested = false
        do {
            for start in stride(from: 0, to: aniList.count, by: Self.idBatch) {
                let batch = Array(aniList[start ..< min(start + Self.idBatch, aniList.count)])
                if requested { try await pause(Self.aniListSpacing) }
                requested = true
                let found = try await aniListByID(batch.map { ($0.1, $0.0.kind) })
                for (index, (subject, id)) in batch.enumerated() {
                    if let media = found[index] {
                        rows.append(row(subject, english: media.english, source: .aniList, id: id, now: now()))
                    } else if let malID = subject.malID, malID > 0 {
                        mal.append((subject, malID))
                    } else {
                        search.append(subject)
                    }
                }
            }
            var malRequested = false
            for (subject, id) in mal {
                if malRequested { try await pause(Self.malSpacing) }
                malRequested = true
                if let english = try await malEnglish(id: id, kind: subject.kind) {
                    rows.append(row(subject, english: english.value, source: .myAnimeList, id: id, now: now()))
                } else {
                    search.append(subject)
                }
            }
            for start in stride(from: 0, to: search.count, by: Self.searchBatch) {
                let batch = Array(search[start ..< min(start + Self.searchBatch, search.count)])
                if requested { try await pause(Self.aniListSpacing) }
                requested = true
                let results = try await aniListSearch(batch.map { ($0.title, $0.kind) })
                for (index, subject) in batch.enumerated() {
                    if let match = TitleAliasRules.match(title: subject.title, kind: subject.kind, candidates: results[index]) {
                        rows.append(row(subject, english: match.english, source: .search, id: match.id, now: now()))
                    } else {
                        rows.append(row(subject, english: nil, source: .none, id: nil, now: now()))
                    }
                }
            }
        } catch {
            // Rate limited, offline or cancelled: keep what was found, the rest stays due.
        }
        return rows
    }

    private func row(_ subject: TitleAliasSubject, english: String?, source: TitleAliasSource, id: Int64?, now: Millis) -> TitleAliasRecord {
        TitleAliasRecord(
            titleKey: subject.key,
            kind: subject.kind,
            english: english.flatMap { $0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : $0 },
            source: source,
            remoteID: id,
            fetchedAt: now
        )
    }

    // MARK: AniList

    static let mediaFields = "id type title { english romaji native } synonyms"

    static func type(_ kind: TitleKind) -> String {
        kind == .manga ? "MANGA" : "ANIME"
    }

    /// `query { a0: Media(id: 1, type: MANGA) { … } a1: … }`
    static func idQuery(_ items: [(Int64, TitleKind)]) -> String {
        let fields = items.enumerated().map { index, item in
            "a\(index): Media(id: \(item.0), type: \(type(item.1))) { \(mediaFields) }"
        }
        return "query { \(fields.joined(separator: " ")) }"
    }

    /// `query ($q0: String, …) { s0: Page(perPage: 10) { media(search: $q0, type: MANGA, format_not_in: [NOVEL]) { … } } … }`
    static func searchQuery(_ items: [(String, TitleKind)]) -> (query: String, variables: [String: Any]) {
        var variables: [String: Any] = [:]
        var declarations: [String] = []
        var fields: [String] = []
        for (index, item) in items.enumerated() {
            variables["q\(index)"] = item.0
            declarations.append("$q\(index): String")
            let format = item.1 == .manga ? ", format_not_in: [NOVEL]" : ""
            fields.append(
                "s\(index): Page(perPage: 10) { media(search: $q\(index), type: \(type(item.1))\(format)) { \(mediaFields) } }"
            )
        }
        return ("query (\(declarations.joined(separator: ", "))) { \(fields.joined(separator: " ")) }", variables)
    }

    /// An AniList media object as a candidate.
    static func candidate(_ object: Any?) -> TitleAliasRules.Candidate? {
        guard let media = object as? [String: Any], let id = (media["id"] as? NSNumber)?.int64Value else { return nil }
        let title = media["title"] as? [String: Any] ?? [:]
        let kind: TitleKind = (media["type"] as? String) == "ANIME" ? .anime : .manga
        return TitleAliasRules.Candidate(
            id: id,
            kind: kind,
            romaji: title["romaji"] as? String,
            native: title["native"] as? String,
            english: title["english"] as? String,
            synonyms: media["synonyms"] as? [String] ?? []
        )
    }

    /// The `data` object of an AniList answer, which carries partial results (null aliases) next to "Not Found"
    /// errors. Throws `Stop` on 429, a server error or an answer without data.
    static func data(_ body: Data, status: Int) throws -> [String: Any] {
        if status == 429 || status >= 500 { throw Stop() }
        guard let json = try? JSONSerialization.jsonObject(with: body) as? [String: Any],
              let data = json["data"] as? [String: Any] else { throw Stop() }
        return data
    }

    func aniListByID(_ items: [(Int64, TitleKind)]) async throws -> [TitleAliasRules.Candidate?] {
        let request = try AniListAPI.request(Self.idQuery(items), variables: [:], token: "")
        let (body, response) = try await send(request)
        let data = try Self.data(body, status: response.statusCode)
        return items.indices.map { Self.candidate(data["a\($0)"]) }
    }

    func aniListSearch(_ items: [(String, TitleKind)]) async throws -> [[TitleAliasRules.Candidate]] {
        let (query, variables) = Self.searchQuery(items)
        let request = try AniListAPI.request(query, variables: variables, token: "")
        let (body, response) = try await send(request)
        let data = try Self.data(body, status: response.statusCode)
        return items.indices.map { index in
            let page = data["s\(index)"] as? [String: Any]
            return (page?["media"] as? [Any] ?? []).compactMap(Self.candidate)
        }
    }

    // MARK: MyAnimeList

    struct English {
        var value: String?
    }

    static func malRequest(id: Int64, kind: TitleKind) -> URLRequest {
        let path = kind == .manga ? "manga" : "anime"
        var request = URLRequest(url: URL(string: "\(MyAnimeListAPI.apiBase)/\(path)/\(id)?fields=alternative_titles")!)
        request.setValue(MyAnimeListAPI.clientID, forHTTPHeaderField: "X-MAL-CLIENT-ID")
        return request
    }

    /// MAL's English title: `English(nil)` when it has none, nil when MAL doesn't know the id (fall through to search).
    static func malEnglish(_ body: Data, status: Int) throws -> English? {
        if status == 404 { return nil }
        guard (200 ..< 300).contains(status) else { throw Stop() }
        let json = try? JSONSerialization.jsonObject(with: body) as? [String: Any]
        let alternatives = json?["alternative_titles"] as? [String: Any]
        return English(value: alternatives?["en"] as? String)
    }

    func malEnglish(id: Int64, kind: TitleKind) async throws -> English? {
        let (body, response) = try await send(Self.malRequest(id: id, kind: kind))
        return try Self.malEnglish(body, status: response.statusCode)
    }
}
