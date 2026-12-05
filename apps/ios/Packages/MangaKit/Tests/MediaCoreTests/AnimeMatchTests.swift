import Foundation
@testable import MediaCore
import Testing

/// `contracts/fixtures/anime-match` against its answer key, `answers.json` (desktop and Android check the same).
struct AnimeMatchTests {
    private static func identity(_ value: Any?) -> AnimeMatch.Identity {
        let object = JSONValue.object(value) ?? [:]
        return AnimeMatch.Identity(
            anilistID: JSONValue.int(object["anilistId"]) ?? 0,
            malID: JSONValue.int(object["malId"]),
            romaji: JSONValue.string(object["romaji"]),
            english: JSONValue.string(object["english"]),
            native: JSONValue.string(object["native"]),
            synonyms: JSONValue.array(object["synonyms"]).compactMap { $0 as? String },
            year: JSONValue.int(object["year"]),
            format: JSONValue.string(object["format"]),
            episodes: JSONValue.int(object["episodes"])
        )
    }

    private static func candidate(_ value: Any) -> AnimeMatch.Candidate {
        let object = JSONValue.object(value) ?? [:]
        return AnimeMatch.Candidate(
            url: JSONValue.string(object["url"]) ?? "",
            title: JSONValue.string(object["title"]) ?? "",
            englishTitle: JSONValue.string(object["englishTitle"]),
            year: JSONValue.string(object["year"]),
            type: JSONValue.string(object["type"]),
            episodes: JSONValue.int(object["episodes"])
        )
    }

    @Test func everyCaseMatchesTheAnswerKey() async throws {
        let cases = try JSONValue.array(Fixtures.json("anime-match/cases.json")["cases"])
        let answers = try JSONValue.object(Fixtures.json("anime-match/answers.json")["cases"]) ?? [:]
        #expect(cases.count == answers.count && !cases.isEmpty)
        for value in cases {
            let item = JSONValue.object(value) ?? [:]
            let name = JSONValue.string(item["name"]) ?? ""
            let answer = try #require(JSONValue.object(answers[name]), "\(name) has an answer")
            let identity = Self.identity(item["identity"])
            let candidates = JSONValue.array(item["candidates"]).map(Self.candidate)
            let malIDs = JSONValue.object(item["malIds"]) ?? [:]

            let ranked = AnimeMatch.rank(identity, candidates).map { [$0.candidate.url, String($0.score)] }
            let wantRanked = JSONValue.array(answer["ranked"]).map { pair in
                JSONValue.array(pair).map { ($0 as? String) ?? JSONValue.int($0).map(String.init) ?? "" }
            }
            #expect(ranked == wantRanked, "\(name) ranked")

            var asked: [String] = []
            let pick = await AnimeMatch.pick(identity, candidates) { candidate in
                asked.append(candidate.url)
                return JSONValue.int(malIDs[candidate.url])
            }
            #expect(asked == JSONValue.array(answer["malAsked"]).compactMap { $0 as? String }, "\(name) malAsked")
            if let want = JSONValue.object(answer["pick"]) {
                #expect(pick == AnimeMatch.Match(
                    url: JSONValue.string(want["url"]) ?? "",
                    score: JSONValue.int(want["score"]) ?? -1,
                    verified: JSONValue.bool(want["verified"])
                ), "\(name) pick")
            } else {
                #expect(pick == nil, "\(name) pick")
            }
        }
    }

    @Test func queriesMatchTheAnswerKey() throws {
        let queries = try JSONValue.array(Fixtures.json("anime-match/cases.json")["queries"])
        let answers = try JSONValue.object(Fixtures.json("anime-match/answers.json")["queries"]) ?? [:]
        #expect(queries.count == answers.count && !queries.isEmpty)
        for value in queries {
            let item = JSONValue.object(value) ?? [:]
            let name = JSONValue.string(item["name"]) ?? ""
            let got = Self.identity(item["identity"]).queries(max: JSONValue.int(item["max"]) ?? 3)
            #expect(got == JSONValue.array(answers[name]).compactMap { $0 as? String }, "\(name)")
        }
    }

    @Test func aniListFailingFallsBackToALabelledSourceSearch() {
        struct Offline: Error {}
        let identity = AnimeMatch.Identity(anilistID: 1, romaji: "Cowboy Bebop")
        #expect(AnimeMatchBasis.from(.success(identity)) == .anilist(identity))
        #expect(AnimeMatchBasis.from(.success(identity)).fallbackLabel(source: "TestMedia") == nil)
        #expect(AnimeMatchBasis.from(.failure(Offline())).fallbackLabel(source: "TestMedia")
            == "AniList unavailable — showing TestMedia search")
        #expect(AnimeMatchBasis.from(.success(nil)).fallbackLabel(source: "TestMedia")
            == "AniList doesn't know this title — showing TestMedia search")
    }

    @Test func confidenceLabels() {
        #expect(AnimeMatch.Match(url: "/a", score: 80, verified: true).confidenceLabel == "Verified by MAL id")
        #expect(AnimeMatch.Match(url: "/a", score: 92, verified: false).confidenceLabel == "92% title match")
    }
}
