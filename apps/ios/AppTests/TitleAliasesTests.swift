import Foundation
import MangaData
import Testing
@testable import Tachiyomi

/// "English titles": the AniList and MAL lookups and the switch (`docs/english-titles.md`).
@MainActor
struct TitleAliasesTests {
    @Test func buildsBatchedQueries() {
        let ids = TitleAliasFetcher.idQuery([(16498, .anime), (30002, .manga)])
        #expect(ids.contains("a0: Media(id: 16498, type: ANIME)"))
        #expect(ids.contains("a1: Media(id: 30002, type: MANGA)"))
        let search = TitleAliasFetcher.searchQuery([("Berserk", .manga), ("Frieren", .anime)])
        #expect(search.query.hasPrefix("query ($q0: String, $q1: String)"))
        #expect(search.query.contains("s0: Page(perPage: 10) { media(search: $q0, type: MANGA, format_not_in: [NOVEL])"))
        #expect(search.query.contains("s1: Page(perPage: 10) { media(search: $q1, type: ANIME)"))
        #expect(search.variables["q1"] as? String == "Frieren")
    }

    @Test func readsPartialAniListAnswers() throws {
        let body = Data("""
        {"data": {"a0": {"id": 1, "type": "MANGA", "title": {"english": "Berserk", "romaji": "Berserk", "native": "ベルセルク"},
        "synonyms": ["Berserk: The Prototype"]}, "a1": null}, "errors": [{"message": "Not Found.", "status": 404}]}
        """.utf8)
        let data = try TitleAliasFetcher.data(body, status: 404)
        #expect(TitleAliasFetcher.candidate(data["a0"])?.names.contains("ベルセルク") == true)
        #expect(TitleAliasFetcher.candidate(data["a1"]) == nil)
        #expect(throws: TitleAliasFetcher.Stop.self) { try TitleAliasFetcher.data(body, status: 429) }
    }

    @Test func readsMALEnglish() throws {
        let body = Data(#"{"id": 2, "alternative_titles": {"en": "Berserk", "ja": "ベルセルク"}}"#.utf8)
        #expect(try TitleAliasFetcher.malEnglish(body, status: 200)?.value == "Berserk")
        #expect(try TitleAliasFetcher.malEnglish(Data(), status: 404) == nil)
        let request = TitleAliasFetcher.malRequest(id: 2, kind: .anime)
        #expect(request.url?.absoluteString == "https://api.myanimelist.net/v2/anime/2?fields=alternative_titles")
        #expect(request.value(forHTTPHeaderField: "X-MAL-CLIENT-ID") != nil)
    }

    /// A link AniList no longer knows falls through to the strict search; a 429 keeps what was found.
    @Test func fetchFallsThroughAndStopsOn429() async {
        let calls = Calls()
        var fetcher = TitleAliasFetcher()
        fetcher.pause = { _ in }
        fetcher.send = { request in
            let body = String(data: request.httpBody ?? Data(), encoding: .utf8) ?? ""
            let n = await calls.next()
            let json = if body.contains("Media(id:") {
                #"{"data": {"a0": null}}"#
            } else {
                #"{"data": {"s0": {"media": [{"id": 9, "type": "MANGA", "title": {"romaji": "Kaguya-sama wa Kokurasetai", "english": "Kaguya-sama: Love Is War", "native": null}, "synonyms": []}]}}}"#
            }
            let status = n > 2 ? 429 : 200
            return (Data(json.utf8), HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: nil)!)
        }
        let subject = TitleAliasSubject(title: "Kaguya-sama wa Kokurasetai", kind: .manga, aniListID: 5, malID: nil)
        let rows = await fetcher.fetch([subject], now: { 7 })
        #expect(rows.count == 1)
        #expect(rows.first?.english == "Kaguya-sama: Love Is War")
        #expect(rows.first?.source == .search)
        #expect(rows.first?.remoteID == 9)
    }

    @Test func mergesTheOldSwitch() throws {
        let defaults = try #require(UserDefaults(suiteName: "TitleAliasesTests-\(UUID().uuidString)"))
        defaults.set(true, forKey: TitleAliases.legacyKey)
        let aliases = TitleAliases(defaults: defaults)
        #expect(aliases.englishOn)
        #expect(defaults.object(forKey: TitleAliases.legacyKey) == nil)
        let fresh = try #require(UserDefaults(suiteName: "TitleAliasesTests-\(UUID().uuidString)"))
        fresh.set(false, forKey: TitleAliases.legacyKey)
        #expect(!TitleAliases(defaults: fresh).englishOn)
    }

    @Test func displaysByKind() {
        let aliases = TitleAliases(defaults: nil)
        #expect(aliases.display("Sousou no Frieren", kind: .anime) == "Sousou no Frieren")
        #expect(TitleAliases.kind(.anime) == .anime)
        #expect(TitleAliases.kind(.movie) == nil)
        #expect(aliases.matches("Sousou no Frieren", kind: .anime, query: "frieren"))
    }
}

private actor Calls {
    var count = 0

    func next() -> Int {
        count += 1
        return count
    }
}
