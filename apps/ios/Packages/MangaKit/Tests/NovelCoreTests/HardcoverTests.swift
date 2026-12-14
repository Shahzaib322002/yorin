import Foundation
import Testing
@testable import NovelCore

private struct SentRequest {
    var token: String
    var query: String
    var variables: String
}

/// The answers are recorded in the shape of the API's (desktop's `hardcover.rs` samples); the titles are invented.
struct HardcoverTests {
    private final class Session: HardcoverSession, @unchecked Sendable {
        var token: String?
        var userID: Int64?
        init(token: String? = "tok", user: Int64? = 42) {
            self.token = token
            userID = user
        }

        func save(token: String, userID: Int64, username _: String) {
            self.token = token
            self.userID = userID
        }
    }

    /// Answers by a part of the query; keeps every request that was sent.
    private final class Mock: @unchecked Sendable {
        let answers: [(String, String)]
        private(set) var sent: [SentRequest] = []

        init(_ answers: [(String, String)]) {
            self.answers = answers
        }

        var transport: HardcoverTransport {
            { [self] token, query, variables in
                sent.append(SentRequest(token: token, query: query, variables: variables))
                guard let answer = answers.first(where: { query.contains($0.0) })?.1 else {
                    Issue.record("no answer for \(query)")
                    throw HardcoverError.api("no answer")
                }
                return Data(answer.utf8)
            }
        }

        func bodies(_ part: String) -> [String] {
            sent.filter { $0.query.contains(part) }.map(\.variables)
        }
    }

    private func api(_ mock: Mock, _ session: Session = Session()) -> HardcoverAPI {
        HardcoverAPI(session: session, transport: mock.transport)
    }

    private func rowReading() throws -> String {
        try BookFixtures.text("hardcover/row_reading.json")
    }

    private func track(
        progress: Double = 5, score: Double = 0, status: Int = 1, libraryID: Int64? = 900
    ) -> HardcoverTrack {
        HardcoverTrack(remoteID: 77, libraryID: libraryID, status: status, progress: progress, total: 20, score: score)
    }

    @Test func statusesMapBothWays() {
        for (stored, hc) in [(1, 2), (5, 1), (2, 3), (3, 4), (4, 5)] {
            #expect(Hardcover.status(forStored: stored) == hc)
            #expect(Hardcover.storedStatus(forHardcover: hc) == stored)
        }
        #expect(Hardcover.storedStatus(forHardcover: Hardcover.ignored) == 4)
        #expect(Hardcover.status(forStored: 6) == Hardcover.currentlyReading)
    }

    @Test func tokensAreCleaned() {
        #expect(Hardcover.cleanToken("  Bearer abc.def \n") == "abc.def")
        #expect(Hardcover.cleanToken("\"abc\"") == "abc")
        #expect(Hardcover.cleanToken("abc") == "abc")
    }

    @Test func progressConvertsThroughPages() {
        #expect(Hardcover.chapters(forPagesRead: 100, pages: 400, total: 20) == 5)
        #expect(Hardcover.pages(forChapters: 5, total: 20, pages: 400) == 100)
        #expect(Hardcover.pages(forChapters: 25, total: 20, pages: 400) == 400)
        #expect(Hardcover.pages(forChapters: 5, total: 0, pages: 400) == 0)
        #expect(Hardcover.chapters(forPagesRead: 10, pages: 0, total: 20) == 0)
        #expect(Hardcover.rating(forScore: 8) == 4)
        #expect(Hardcover.rating(forScore: 7) == 3.5)
        #expect(Hardcover.rating(forScore: 0) == nil)
    }

    @Test func aRowBecomesAnEntry() throws {
        let row = try #require(JSONSerialization.jsonObject(with: Data(rowReading().utf8)) as? [String: Any])
        let entry = try #require(HardcoverRows.entry(row, total: 20))
        #expect(entry.libraryID == 900)
        #expect(entry.remoteID == 77)
        #expect(entry.status == 1)
        // 100 of the edition's 400 pages is a quarter of 20 chapters.
        #expect(entry.progress == 5)
        #expect(entry.score == 7)
        #expect(entry.url == "https://hardcover.app/books/the-lantern-year")
        #expect(entry.updatedAt > 0)
        #expect(entry.startDate > 0)
        #expect(entry.cover == "https://assets.example/c.jpg")
        // Without a chapter total the progress stays unknown.
        #expect(try #require(HardcoverRows.entry(row, total: 0)).progress == 0)
        // Read means every chapter.
        let doneText = try rowReading().replacingOccurrences(of: "\"status_id\":2", with: "\"status_id\":3")
        let done = try #require(JSONSerialization.jsonObject(with: Data(doneText.utf8)) as? [String: Any])
        #expect(try #require(HardcoverRows.entry(done, total: 20)).progress == 20)
    }

    @Test func searchDocumentsBecomeCards() async throws {
        let search = try BookFixtures.text("hardcover/search.json")
        let mock = Mock([("query_type", #"{"search":{"error":null,"results":\#(search)}}"#)])
        let hits = try await api(mock).search("lantern year")
        #expect(hits.count == 2)
        #expect(hits[0].remoteID == 77)
        #expect(hits[0].year == 2019)
        #expect(hits[1].url == "https://hardcover.app/id/book/78")
        #expect(mock.sent[0].token == "tok")
        #expect(mock.bodies("query_type")[0].contains("lantern year"))
        // The same results as JSON text.
        let quoted = try JSONSerialization.data(withJSONObject: [search])
        let encoded = try #require(String(bytes: quoted, encoding: .utf8)).dropFirst().dropLast()
        let asText = Mock([("query_type", #"{"search":{"results":\#(encoded)}}"#)])
        #expect(try await api(asText).search("x").count == 2)
    }

    @Test func aLoginReadsMeAndKeepsTheCleanedToken() async throws {
        let session = Session(token: nil, user: nil)
        let mock = Mock([("me {", #"{"me":[{"id":42,"username":"reader"}]}"#)])
        try await api(mock, session).login("Bearer secret")
        #expect(session.token == "secret")
        #expect(session.userID == 42)
        #expect(mock.sent[0].token == "secret")
    }

    @Test func responsesAreJudged() throws {
        func judge(_ status: Int, _ body: String) throws -> Data {
            try Hardcover.judge(status: status, body: Data(body.utf8))
        }
        #expect(throws: HardcoverError.unauthorized) { try judge(401, "{}") }
        #expect(throws: HardcoverError.unauthorized) {
            try judge(
                200,
                #"{"errors":[{"message":"Could not verify JWT: JWTExpired","extensions":{"code":"invalid-jwt"}}]}"#
            )
        }
        #expect(throws: HardcoverError.rateLimited) { try judge(429, "{}") }
        #expect(throws: HardcoverError.network("Hardcover: HTTP 503")) { try judge(503, "{}") }
        do {
            _ = try judge(403, "{}")
            Issue.record("403 should throw")
        } catch {
            #expect(error.localizedDescription.contains("refused this token"))
        }
        do {
            _ = try judge(200, #"{"errors":[{"message":"nope"}]}"#)
            Issue.record("an error should throw")
        } catch {
            #expect(error.localizedDescription.contains("nope"))
        }
        #expect(try String(bytes: judge(200, #"{"data":{"a":1}}"#), encoding: .utf8) == #"{"a":1}"#)
    }

    @Test func anExistingRowIsTakenElseTheBookIsAddedAsWantToRead() async throws {
        let found = try Mock([("user_books(where", #"{"user_books":[\#(rowReading())]}"#)])
        let entry = try #require(await api(found).entry(remoteID: 77, total: 20))
        #expect(entry.libraryID == 900)
        #expect(entry.progress == 5)

        let none = try Mock([
            ("user_books(where", #"{"user_books":[]}"#),
            ("insert_user_book", #"{"insert_user_book":{"error":null,"id":901,"user_book":null}}"#),
            ("user_books_by_pk", #"{"user_books_by_pk":\#(BookFixtures.text("hardcover/row_new.json"))}"#),
        ])
        let client = api(none)
        #expect(try await client.entry(remoteID: 77, total: 20) == nil)
        let saved = try await client.save(track(progress: 0, status: 5, libraryID: nil))
        #expect(saved.libraryID == 901)
        let sent = none.bodies("insert_user_book")[0]
        #expect(sent.contains("\"status_id\":1"))
        #expect(sent.contains("\"book_id\":77"))
    }

    @Test func aMutationErrorIsReported() async throws {
        let mock = Mock([
            ("user_books(where", #"{"user_books":[]}"#),
            ("insert_user_book", #"{"insert_user_book":{"error":"Book not found","id":null,"user_book":null}}"#),
        ])
        do {
            _ = try await api(mock).save(track(libraryID: nil))
            Issue.record("the error should throw")
        } catch {
            #expect(error.localizedDescription.contains("Book not found"))
        }
    }

    @Test func saveSendsOnlyWhatChangedAndReadsBeforeItWrites() async throws {
        let mock = try Mock([
            ("user_books_by_pk", #"{"user_books_by_pk":\#(rowReading())}"#),
            ("update_user_book_read", BookFixtures.text("hardcover/update_read.json")),
            ("update_user_book(", BookFixtures.text("hardcover/update_rating.json")),
        ])
        // Reading as it is, a new rating (8 of 10 is 4 stars) and chapter 10 of 20 (200 of 400 pages).
        let saved = try await api(mock).save(track(progress: 10, score: 8))
        #expect(saved.libraryID == 900)
        let update = mock.bodies("update_user_book(")[0]
        #expect(update.contains("\"rating\":4"))
        #expect(!update.contains("status_id"))
        #expect(mock.bodies("update_user_book_read")[0].contains("\"progress_pages\":200"))
    }

    @Test func saveWithNothingNewWritesNothing() async throws {
        let mock = try Mock([("user_books_by_pk", #"{"user_books_by_pk":\#(rowReading())}"#)])
        // 5 of 20 chapters is page 100 already, and 7 of 10 is the 3.5 stars it has.
        _ = try await api(mock).save(track(progress: 5, score: 7))
        #expect(mock.sent.count == 1)
    }

    @Test func aChangedStatusIsSentAndWithoutPagesProgressIsSkipped() async throws {
        let mock = try Mock([
            ("user_books_by_pk", #"{"user_books_by_pk":\#(BookFixtures.text("hardcover/row_want.json"))}"#),
            ("update_user_book(", BookFixtures.text("hardcover/update_status.json")),
        ])
        _ = try await api(mock).save(track())
        #expect(mock.sent.count == 2)
        #expect(mock.bodies("update_user_book(")[0].contains("\"status_id\":2"))
    }

    @Test func deleteAndList() async throws {
        let read = #"{"id":901,"status_id":3,"book":{"id":78,"title":"Read"}}"#
        let mock = try Mock([
            ("delete_user_book", #"{"delete_user_book":{"id":900}}"#),
            ("$offset", #"{"user_books":[\#(rowReading()),\#(read)]}"#),
        ])
        let client = api(mock)
        try await client.delete(track())
        #expect(mock.bodies("delete_user_book")[0].contains("\"id\":900"))
        let items = try await client.list()
        #expect(items.map(\.remoteID) == [77, 78])
        #expect(items[0].cover == "https://assets.example/c.jpg")
        #expect(mock.sent.last?.query.contains("_in: [1, 2, 3, 4, 5]") == true)
    }
}
