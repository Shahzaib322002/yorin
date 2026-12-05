import Foundation
@testable import MediaCore
import Testing

/// `contracts/fixtures/anime-detect` (desktop `tests/anime_detect.rs` and Android `AnimeDetectTest` check the same).
struct AnimeDetectTests {
    private static func title(_ value: Any?) -> AnimeDetect.Title {
        let object = JSONValue.object(value) ?? [:]
        return AnimeDetect.Title(
            imdbID: JSONValue.string(object["imdbId"]) ?? "",
            isMovie: JSONValue.string(object["type"]) == "movie",
            name: JSONValue.string(object["name"]) ?? "",
            year: JSONValue.int(object["year"]),
            genres: JSONValue.array(object["genres"]).compactMap { $0 as? String },
            country: JSONValue.string(object["country"])
        )
    }

    /// The three steps as the app runs them, the case's answers standing in for the network.
    private static func run(_ item: [String: Any], asks: inout [String]) -> AnimeDetect.Detection {
        let title = title(item["meta"])
        if let early = AnimeDetect.beforeLookup(title) {
            return early
        }
        asks.append("anizip")
        let aniZip: AnimeDetect.Answer<[String: Any]>
        if item["anizip"] as? String == "failed" {
            aniZip = .failed
        } else if let answer = JSONValue.object(item["anizip"]), JSONValue.int(answer["status"]) == 200 {
            aniZip = .found(JSONValue.object(answer["body"]) ?? [:])
        } else {
            aniZip = .notFound
        }
        if let decided = AnimeDetect.afterAniZip(title, aniZip) {
            return decided
        }
        asks.append("anilist")
        let failed = if case .failed = aniZip { true } else { false }
        let aniList: AnimeDetect.Answer<[AnimeDetect.Candidate]> = if item["anilist"] as? String == "failed" {
            .failed
        } else {
            .found(JSONValue.array(item["anilist"]).compactMap { ($0 as? [String: Any]).flatMap(AnimeDetect.candidate) })
        }
        return AnimeDetect.afterAniList(title, aniZipFailed: failed, aniList)
    }

    @Test func everyCaseMatchesTheFixture() throws {
        let cases = try JSONValue.array(Fixtures.json("anime-detect/cases.json")["cases"])
        #expect(cases.count >= 10)
        for value in cases {
            let item = JSONValue.object(value) ?? [:]
            let name = JSONValue.string(item["name"]) ?? ""
            let expect = JSONValue.object(item["expect"]) ?? [:]
            var asks: [String] = []
            let got = Self.run(item, asks: &asks)
            #expect(asks == JSONValue.array(expect["asks"]).compactMap { $0 as? String }, "\(name)")
            switch got {
            case let .anime(ids):
                #expect(JSONValue.string(expect["result"]) == "anime", "\(name)")
                #expect(ids.anilistID == JSONValue.int(expect["anilistId"]), "\(name)")
                #expect(ids.malID == JSONValue.int(expect["malId"]), "\(name)")
                #expect(ids.kitsuID == JSONValue.int(expect["kitsuId"]), "\(name)")
                #expect(ids.via.rawValue == JSONValue.string(expect["via"]), "\(name)")
                #expect(ids.score == JSONValue.int(expect["score"]), "\(name)")
            case .notAnime:
                #expect(JSONValue.string(expect["result"]) == "notAnime", "\(name)")
            case .unknown:
                #expect(JSONValue.string(expect["result"]) == "unknown", "\(name)")
            }
        }
    }

    @Test func years() throws {
        for value in try JSONValue.array(Fixtures.json("anime-detect/cases.json")["years"]) {
            let item = JSONValue.object(value) ?? [:]
            #expect(AnimeDetect.year(JSONValue.string(item["raw"])) == JSONValue.int(item["year"]))
        }
    }

    @Test func cacheLifetimes() {
        #expect(AnimeDetect.Detection.notAnime.cacheDays == 1)
        #expect(AnimeDetect.Detection.unknown.cacheDays == nil)
        let ids = AnimeDetect.IDs(anilistID: 1, malID: nil, kitsuID: nil, via: .anilist, score: 100)
        #expect(AnimeDetect.Detection.anime(ids).cacheDays == 30)
    }
}
