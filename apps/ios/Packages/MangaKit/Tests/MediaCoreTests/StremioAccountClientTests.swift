import Foundation
import Testing
@testable import MediaCore

/// The Stremio account client against canned answers: link code, polling, library fetches, errors.
struct StremioAccountClientTests {
    /// Answers by URL tail; records every request body.
    final class Stub: MediaHTTP, @unchecked Sendable {
        private let lock = NSLock()
        var answers: [String: [Data]] = [:]
        var bodies: [String: [[String: Any]]] = [:]
        var failure: (any Error)?

        func on(_ tail: String, _ json: Any...) {
            answers[tail] = json.map { (try? JSONSerialization.data(withJSONObject: $0)) ?? Data() }
        }

        func get(_ url: String, headers: [String: String]) async throws -> MediaHTTPResponse {
            try await send(.get, url, headers: headers, body: nil)
        }

        func send(_ method: MediaHTTPMethod, _ url: String, headers _: [String: String], body: Data?) async throws
            -> MediaHTTPResponse {
            try lock.withLock {
                if let failure {
                    throw failure
                }
                guard let key = answers.keys.first(where: { url.hasSuffix($0) || url.contains($0 + "?") }) else {
                    throw URLError(.cannotFindHost)
                }
                if let body, let object = try? JSONSerialization.jsonObject(with: body) as? [String: Any] {
                    bodies[key, default: []].append(object)
                }
                var queue = answers[key] ?? []
                let data = queue.count > 1 ? queue.removeFirst() : queue[0]
                answers[key] = queue
                return MediaHTTPResponse(status: 200, body: data)
            }
        }
    }

    @Test func createsAndReadsTheLinkCode() async throws {
        let stub = Stub()
        stub.on(
            "/create",
            ["result": ["code": "4HO4", "link": "https://www.stremio.com/link?code=4HO4"], "error": NSNull()]
        )
        stub.on(
            "/read",
            ["error": ["code": 101, "message": "not yet"]],
            ["result": ["success": true, "authKey": "key-1"]]
        )
        let client = StremioAccountClient(http: stub)
        let link = try await client.createLink()
        #expect(link == StremioLinkCode(code: "4HO4", link: "https://www.stremio.com/link?code=4HO4"))
        #expect(try await client.readLink(code: "4HO4") == nil)
        #expect(try await client.readLink(code: "4HO4") == "key-1")
    }

    @Test func pollsUntilConfirmedAndKeepsGoingThroughHiccups() async throws {
        let stub = Stub()
        stub.on("/read", ["error": ["code": 101]], ["error": ["code": 101]], ["result": ["authKey": "key-2"]])
        let sleeps = Counter()
        let key = try await StremioLinking.waitForKey(StremioAccountClient(http: stub), code: "ABCD") { _ in
            sleeps.increment()
        }
        #expect(key == "key-2")
        #expect(sleeps.value == 2)
    }

    @Test func givesUpAfterTheTimeout() async throws {
        let stub = Stub()
        stub.on("/read", ["error": ["code": 101]])
        let sleeps = Counter()
        await #expect(throws: StremioAccountError.codeExpired) {
            try await StremioLinking.waitForKey(StremioAccountClient(http: stub), code: "ABCD") { _ in
                sleeps.increment()
            }
        }
        // 10 minutes at one poll every 2 seconds.
        #expect(sleeps.value == 300)
    }

    @Test func aRefusedCodeEndsThePolling() async throws {
        let stub = Stub()
        stub.on("/read", ["error": ["code": 102, "message": "expired"]])
        await #expect(throws: StremioAccountError.codeExpired) {
            try await StremioLinking.waitForKey(StremioAccountClient(http: stub), code: "ABCD") { _ in }
        }
    }

    @Test func readsTheEmailAndMapsSessionErrors() async throws {
        let stub = Stub()
        stub.on("/getUser", ["result": ["email": "you@example.com"]])
        let client = StremioAccountClient(http: stub)
        #expect(try await client.email(authKey: "k") == "you@example.com")
        #expect(stub.bodies["/getUser"]?.first?["authKey"] as? String == "k")
        stub.on("/getUser", ["error": ["message": "Session does not exist", "code": 1]])
        await #expect(throws: StremioAccountError.sessionEnded) { try await client.email(authKey: "k") }
    }

    @Test func fetchesAllItemsTheFirstTimeThenOnlyChangedOnes() async throws {
        let stub = Stub()
        let item: (String, String) -> [String: Any] = { id, mtime in
            [
                "_id": id,
                "name": "Example \(id)",
                "type": "movie",
                "removed": false,
                "temp": false,
                "_mtime": mtime,
                "state": [:],
            ]
        }
        stub.on("/datastoreGet", ["result": [item("tt9000101", "2026-03-01T00:00:00.000Z"), ["bad": true]]])
        let client = StremioAccountClient(http: stub)
        let first = try await client.libraryItems(authKey: "k", since: nil)
        #expect(first.count == 2)
        #expect(stub.bodies["/datastoreGet"]?.first?["all"] as? Bool == true)
        #expect(first[0].item.entry?.stremioUrl == "movie/tt9000101")
        #expect(first[1].item == .skipped(.malformed))

        stub.bodies = [:]
        stub.on(
            "/datastoreMeta",
            ["result": [["tt9000101", "2026-03-01T00:00:00.000Z"], ["tt9000102", "2026-05-01T00:00:00.000Z"]]]
        )
        stub.on("/datastoreGet", ["result": [item("tt9000102", "2026-05-01T00:00:00.000Z")]])
        let since = Lenient.time("2026-04-01T00:00:00.000Z")
        let later = try await client.libraryItems(authKey: "k", since: since)
        #expect(later.count == 1)
        #expect(stub.bodies["/datastoreGet"]?.first?["ids"] as? [String] == ["tt9000102"])
        #expect(stub.bodies["/datastoreGet"]?.first?["all"] as? Bool == false)
    }

    @Test func offlineAndUnreachable() async throws {
        let stub = Stub()
        stub.failure = URLError(.notConnectedToInternet)
        await #expect(throws: StremioAccountError.offline) { try await StremioAccountClient(http: stub).createLink() }
        stub.failure = URLError(.timedOut)
        await #expect(throws: StremioAccountError.unreachable) {
            try await StremioAccountClient(http: stub).createLink()
        }
    }

    @Test func countsWatchedBitsWithoutAVideoList() {
        // eJxjBwAACAAI: bits for the first three of five episodes (watched-bitfield fixture).
        #expect(StremioImportRules.watchedCount("tt9000001:1:3:3:eJxjBwAACAAI") == 3)
        #expect(StremioImportRules.watchedCount("nonsense") == nil)
    }
}

final class Counter: @unchecked Sendable {
    private let lock = NSLock()
    private var count = 0

    var value: Int {
        lock.withLock { count }
    }

    func increment() {
        lock.withLock { count += 1 }
    }
}
