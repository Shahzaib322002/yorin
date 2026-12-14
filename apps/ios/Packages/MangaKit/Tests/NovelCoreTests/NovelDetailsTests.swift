import Foundation
import Testing
@testable import NovelCore

/// Runs every file of `contracts/fixtures/novels/details/` (the files desktop and Android read too).
struct NovelDetailsTests {
    private func json(_ name: String) throws -> [String: Any] {
        try NovelFixtures.json("details/\(name)")
    }

    private func raw(_ name: String) throws -> Any {
        try JSONSerialization.jsonObject(with: NovelFixtures.data("details/\(name)"))
    }

    private func decode<T: Decodable>(_ type: T.Type, _ value: Any) throws -> T {
        try JSONDecoder().decode(type, from: JSONSerialization.data(withJSONObject: value, options: .fragmentsAllowed))
    }

    private func list(_ value: Any?) -> [[String: Any]] {
        value as? [[String: Any]] ?? []
    }

    @Test func matchCases() throws {
        let cases = try json("match-cases.json")
        #expect(cases["threshold"] as? Int == NovelDetailsMatch.threshold)
        for item in list(cases["cases"]) {
            let name = item["name"] as? String ?? ""
            let given = item["query"] as? [String: Any] ?? [:]
            let query = NovelDetailsQuery(
                title: given["title"] as? String ?? "",
                author: given["author"] as? String,
                year: (given["year"] as? NSNumber)?.int64Value
            )
            let candidates = try list(item["candidates"]).map { try decode(NovelCatalogDetails.self, $0) }
            let scores = item["scores"] as? [Int] ?? []
            #expect(scores.count == candidates.count, "\(name)")
            for (candidate, want) in zip(candidates, scores) {
                #expect(NovelDetailsMatch.score(query, candidate) == want, "\(name): score of \(candidate.id)")
            }
            #expect(NovelDetailsMatch.best(query, in: candidates)?.details.id == item["match"] as? String, "\(name)")
        }
    }

    @Test func linkCases() throws {
        let cases = try json("link-cases.json")
        #expect(cases["provider"] as? String == NovelDetailsLink.provider)
        for item in list(cases["links"]) {
            let name = item["name"] as? String ?? ""
            let state = NovelDetailsLink.parse(item["existing"] as? String)
            var found: NovelDetailsLink.Link?
            if case let .linked(link) = NovelDetailsLink.parse(item["candidate"] as? String) {
                found = link
            }
            let next: NovelDetailsLink.State? = switch item["action"] as? String {
            case "auto": found.flatMap { NovelDetailsLink.afterAuto(state, found: $0) }
            case "manual": found.map(NovelDetailsLink.afterManual)
            case "unlink": NovelDetailsLink.afterUnlink
            default: nil
            }
            #expect(next.map(NovelDetailsLink.format) == item["written"] as? String, "\(name)")
        }
    }

    @Test func cacheCases() throws {
        let cases = try json("cache-cases.json")
        #expect(cases["ttlDays"] as? Int64 == NovelDetailsCache.ttlDays)
        #expect(cases["noMatchTtlDays"] as? Int64 == NovelDetailsCache.noMatchTTLDays)
        let now: Int64 = 1_800_000_000_000
        for item in list(cases["cases"]) {
            let name = item["name"] as? String ?? ""
            let link = NovelDetailsLink.parse(item["link"] as? String)
            var entry: NovelDetailsCacheEntry?
            if let stored = item["entry"] as? [String: Any] {
                var details: NovelCatalogDetails?
                if let key = stored["details"] as? String {
                    let parts = key.split(separator: ":", maxSplits: 1).map(String.init)
                    details = try NovelCatalogDetails(
                        catalog: #require(DetailsCatalog(rawValue: parts[0])),
                        id: parts[1],
                        title: "x"
                    )
                }
                let hours = (stored["ageHours"] as? NSNumber)?.doubleValue ?? 0
                entry = NovelDetailsCacheEntry(fetchedAt: now - Int64(hours * 3_600_000), details: details)
            }
            let want = NovelDetailsCache.Freshness(rawValue: item["expected"] as? String ?? "")
            #expect(NovelDetailsCache.freshness(entry, link: link, now: now) == want, "\(name)")
        }
    }

    @Test func recordedResponsesParse() throws {
        let cases = try json("parse-cases.json")
        for item in list(cases["cases"]) {
            let name = item["name"] as? String ?? ""
            let response = try raw("responses/\(item["response"] as? String ?? "")")
            let expected = item["expected"] as Any
            switch item["parser"] as? String {
            case "openLibrarySearch":
                #expect(
                    try NovelDetailsParser.openLibrary(response) == decode([NovelCatalogDetails].self, expected),
                    "\(name)"
                )
            case "googleBooksSearch":
                #expect(
                    try NovelDetailsParser.googleBooks(response) == decode([NovelCatalogDetails].self, expected),
                    "\(name)"
                )
            case "anilistSearch":
                #expect(
                    try NovelDetailsParser.aniList(response) == decode([NovelCatalogDetails].self, expected),
                    "\(name)"
                )
            case "googleBooksVolume":
                #expect(
                    try NovelDetailsParser.googleVolumeDetails(response) == decode(NovelCatalogDetails?.self, expected),
                    "\(name)"
                )
            case "anilistMedia":
                #expect(
                    try NovelDetailsParser.aniListSingle(response) == decode(NovelCatalogDetails?.self, expected),
                    "\(name)"
                )
            case "openLibraryWork":
                #expect(NovelDetailsParser.openLibraryWork(response) == expected as? String, "\(name)")
            default:
                Issue.record("unknown parser in \(name)")
            }
        }
    }

    @Test func textAndSeriesCases() throws {
        let cases = try json("parse-cases.json")
        let text = list(cases["text"])
        #expect(!text.isEmpty)
        for item in text {
            #expect(NovelDetailsParser.cleanText(item["in"] as? String ?? "") == item["out"] as? String, "\(item)")
        }
        let series = list(cases["series"])
        #expect(!series.isEmpty)
        for item in series {
            let got = NovelDetailsParser.seriesFromTitle(item["title"] as? String ?? "")
            let want = try (item["series"] as? [String: Any]).map { try decode(DetailsSeries.self, $0) }
            #expect(got == want, "\(item)")
        }
    }

    @Test func fillCases() throws {
        let cases = try json("fill-cases.json")
        #expect(cases["shortDescription"] as? Int == NovelDetailsPage.shortDescription)
        #expect(cases["maxGenres"] as? Int == NovelDetailsPage.maxGenres)
        for item in list(cases["cases"]) {
            let name = item["name"] as? String ?? ""
            let entry = item["entry"] as? [String: Any] ?? [:]
            let fields = NovelDetailsPage.EntryFields(
                description: entry["description"] as? String,
                genres: entry["genres"] as? [String] ?? [],
                coverUrl: entry["coverUrl"] as? String
            )
            var details: NovelCatalogDetails?
            if let given = item["details"] as? [String: Any] {
                details = try decode(NovelCatalogDetails.self, given)
            }
            let got = NovelDetailsPage.merge(fields, details)
            let want = item["expected"] as? [String: Any] ?? [:]
            #expect(got.description == want["description"] as? String, "\(name): description")
            #expect(got.descriptionFrom?.rawValue == want["descriptionFrom"] as? String, "\(name): descriptionFrom")
            #expect(got.genres == want["genres"] as? [String], "\(name): genres")
            #expect(got.genresFrom?.rawValue == want["genresFrom"] as? String, "\(name): genresFrom")
            #expect(got.coverUrl == want["coverUrl"] as? String, "\(name): coverUrl")
            #expect(got.coverFrom?.rawValue == want["coverFrom"] as? String, "\(name): coverFrom")
            #expect(got.coverFallback == want["coverFallback"] as? String, "\(name): coverFallback")
            let rows = list(want["rows"]).map { [$0["label"] as? String ?? "", $0["value"] as? String ?? ""] }
            #expect(got.rows.map { [$0.label, $0.value] } == rows, "\(name): rows")
            let stars = want["stars"] as? [String: Any]
            #expect(got.stars?.full == stars?["full"] as? Int, "\(name): stars")
            #expect(got.stars?.half == stars?["half"] as? Bool, "\(name): half star")
            #expect(got.source == want["source"] as? String, "\(name): source")
            #expect(got.sourceUrl == want["sourceUrl"] as? String, "\(name): sourceUrl")
        }
    }

    @Test func coverCases() throws {
        let cases = try json("cover-cases.json")
        #expect(list(cases["cases"]).count >= 24)
        for item in list(cases["cases"]) {
            let name = item["name"] as? String ?? ""
            let shown = NovelCoverPick.pick(
                NovelCoverPick.Mode(rawValue: item["mode"] as? String ?? "") ?? .source,
                entry: NovelCoverPick.Entry(rawValue: item["entry"] as? String ?? "") ?? .ok,
                catalog: NovelCoverPick.Catalog(rawValue: item["catalog"] as? String ?? "") ?? .none
            )
            #expect(shown.rawValue == item["shown"] as? String, "\(name)")
        }
        let queue = cases["queue"] as? [String: Any] ?? [:]
        #expect(queue["maxInFlight"] as? Int == NovelCoverPick.maxInFlight)
        #expect(queue["ttlDays"] as? Int64 == NovelDetailsCache.ttlDays)
    }

    @Test func coverEntriesStayForTheTTL() {
        let day: Int64 = 86_400_000
        let hit = NovelDetailsCache.CoverEntry(fetchedAt: 0, cover: "https://c.example/1.jpg")
        let miss = NovelDetailsCache.CoverEntry(fetchedAt: 0, cover: nil)
        #expect(NovelDetailsCache.coverFresh(hit, now: 29 * day) && NovelDetailsCache.coverFresh(miss, now: 29 * day))
        #expect(!NovelDetailsCache.coverFresh(hit, now: 31 * day))
    }

    @Test func urlsAreGenericAndEncoded() {
        #expect(NovelDetailsRequests.openLibrarySearch(
            title: "The Lantern Year: A Novel",
            author: "Ada Example & Bo Example",
            limit: 10
        ) == "https://openlibrary.org/search.json?title=The%20Lantern%20Year&author=Ada%20Example&limit=10&fields="
            + NovelDetailsRequests.openLibraryFields)
        #expect(NovelDetailsRequests.openLibraryByID("OL100W").contains("q=key%3A%2Fworks%2FOL100W"))
        #expect(NovelDetailsRequests.openLibraryWork("OL100W") == "https://openlibrary.org/works/OL100W.json")
        #expect(NovelDetailsRequests.googleBooksSearch(title: "Moon Letters", author: nil, limit: 10)
            .hasPrefix("https://www.googleapis.com/books/v1/volumes?q=intitle%3A%22Moon%20Letters%22&maxResults=10"))
        #expect(NovelDetailsRequests.googleBooksVolume("gb2") == "https://www.googleapis.com/books/v1/volumes/gb2")
        #expect(NovelDetailsRequests.aniListSearch.contains("format: NOVEL"))
        #expect(NovelDetailsRequests.aniListSearch.contains("isAdult: false"))
    }

    @MainActor
    @Test func lookupQueueRunsTwoAtATimeAndKeepsMisses() async {
        var running = 0
        var most = 0
        var order: [String] = []
        let queue = LookupQueue<String?>(run: { key in
            running += 1
            most = max(most, running)
            order.append(key)
            try await Task.sleep(for: .milliseconds(20))
            running -= 1
            return key == "b" ? nil : "cover-\(key)"
        }, done: { _, _ in })
        for key in ["a", "b", "c", "d", "e", "a"] {
            queue.ask(key)
        }
        #expect(queue.inFlight == 2)
        try? await Task.sleep(for: .milliseconds(300))
        #expect(most == 2)
        #expect(order == ["a", "b", "c", "d", "e"])
        #expect(queue.inFlight == 0)
        #expect(queue.value(for: "c") == .some("cover-c"))
        #expect(queue.value(for: "b") == .some(nil))
        queue.ask("b")
        #expect(queue.inFlight == 0)
    }

    @MainActor
    @Test func lookupQueueRetriesAFailureOnlyWhenAskedAgain() async {
        var calls = 0
        let queue = LookupQueue<String?>(run: { _ in
            calls += 1
            if calls == 1 {
                throw URLError(.notConnectedToInternet)
            }
            return nil
        }, done: { _, _ in })
        queue.ask("a")
        try? await Task.sleep(for: .milliseconds(50))
        #expect(queue.value(for: "a") == nil)
        queue.ask("a")
        try? await Task.sleep(for: .milliseconds(50))
        #expect(calls == 2)
        #expect(queue.value(for: "a") == .some(nil))
    }
}
