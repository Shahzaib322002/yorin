import Testing
@testable import MediaCore

/// `contracts/fixtures/cloudstream-anime` "matches" (Android `CloudStreamAnimeMatchTest` and desktop
/// `tests/cloudstream_anime.rs` check the same cases), then a few cases of its own.
struct CloudStreamAnimeMatchTests {
    private typealias Candidate = CloudStreamAnimeMatch.Candidate

    @Test func everyFixtureCase() throws {
        let cases = try JSONValue.array(Fixtures.json("cloudstream-anime/cases.json")["matches"])
        #expect(cases.count >= 10)
        for value in cases {
            let item = JSONValue.object(value) ?? [:]
            let candidates = JSONValue.array(item["candidates"]).map { value in
                let candidate = JSONValue.object(value) ?? [:]
                return Candidate(
                    id: JSONValue.string(candidate["id"]) ?? "",
                    type: JSONValue.string(candidate["type"]) ?? "",
                    name: JSONValue.string(candidate["name"]) ?? "",
                    year: JSONValue.int(candidate["year"])
                )
            }
            let found = CloudStreamAnimeMatch.best(
                titles: JSONValue.array(item["titles"]).compactMap(JSONValue.string),
                year: JSONValue.int(item["year"]),
                candidates: candidates
            )
            #expect(found?.id == JSONValue.string(item["expect"]), "\(JSONValue.string(item["name"]) ?? "")")
        }
    }

    @Test func picksTheExactTitle() {
        let found = CloudStreamAnimeMatch.best(
            titles: ["Sousou no Frieren", "Frieren: Beyond Journey's End"],
            year: 2023,
            candidates: [
                Candidate(id: "a", type: "series", name: "Sousou no Frieren Movie", year: nil),
                Candidate(id: "b", type: "series", name: "Frieren: Beyond Journey's End", year: 2023),
            ]
        )
        #expect(found?.id == "b")
    }

    @Test func aDifferentSeasonIsNotTheTitle() {
        let found = CloudStreamAnimeMatch.best(
            titles: ["Mob Psycho 100 II"],
            year: nil,
            candidates: [Candidate(id: "a", type: "series", name: "Mob Psycho 100 III")]
        )
        #expect(found == nil)
    }

    @Test func aFarYearIsRejected() {
        let candidates = [Candidate(id: "a", type: "series", name: "Death Note", year: 2020)]
        #expect(CloudStreamAnimeMatch.best(titles: ["Death Note"], year: 2006, candidates: candidates) == nil)
        #expect(CloudStreamAnimeMatch.best(titles: ["Death Note"], year: 2021, candidates: candidates)?.id == "a")
        #expect(CloudStreamAnimeMatch.best(titles: ["Death Note"], year: nil, candidates: candidates)?.id == "a")
    }

    @Test func nothingCloseMatchesNothing() {
        let found = CloudStreamAnimeMatch.best(
            titles: ["One Piece"], year: nil, candidates: [Candidate(id: "a", type: "movie", name: "Cars")]
        )
        #expect(found == nil)
    }
}

struct CloudStreamChoiceTests {
    @Test func chosenComesFirst() {
        #expect(CloudStreamChoice.ordered(["a", "b", "c"], chosen: "c") == ["c", "a", "b"])
    }

    @Test func chosenIsAddedWhenTheSelectionLeftItOut() {
        #expect(CloudStreamChoice.ordered(["a", "b"], chosen: "x") == ["x", "a", "b"])
    }

    @Test func noChoiceKeepsTheOrder() {
        #expect(CloudStreamChoice.ordered(["a", "b"], chosen: nil) == ["a", "b"])
    }
}
