import Foundation
import SourceRuntime
import Testing
import WebKit
@testable import Tachiyomi

/// The browser transport against a real local server: requests go out as `fetch` from a hidden
/// WKWebView, with its cookies, and come back with status, headers and body intact.
@MainActor
@Suite(.serialized)
struct WebViewBrowserTransportTests {
    nonisolated static let bytes = Data((0 ... 255).map(UInt8.init) + (0 ... 255).map(UInt8.init))

    /// Serves `robots.txt` (setting a cookie), echoes requests at `/echo`, and binary at `/bytes`.
    func makeServer(challengePage: Bool = false) async throws -> LocalHTTPServer {
        let server = try LocalHTTPServer { request in
            if request.path == "/robots.txt" {
                if challengePage {
                    return .init(status: 403, headers: ["Server": "cloudflare"], body: Data("Just a moment...".utf8))
                }
                return .init(
                    headers: ["Content-Type": "text/plain", "Set-Cookie": "session=s1; Path=/"],
                    body: Data("User-agent: *".utf8)
                )
            }
            if request.path == "/bytes" {
                return .init(headers: ["Content-Type": "image/png"], body: Self.bytes)
            }
            let echo = [
                "method": request.method,
                "cookie": request.header("Cookie") ?? "",
                "x-test": request.header("X-Test") ?? "",
                "user-agent": request.header("User-Agent") ?? "",
                "body": String(bytes: request.body, encoding: .utf8) ?? "",
            ]
            return .init(
                status: request.path == "/missing" ? 404 : 200,
                headers: ["Content-Type": "application/json", "X-Reply": "yes"],
                body: (try? JSONEncoder().encode(echo)) ?? Data()
            )
        }
        try await server.start()
        return server
    }

    func makeTransport() -> WebViewBrowserTransport {
        let store = WKWebsiteDataStore.nonPersistent()
        return WebViewBrowserTransport(dataStore: { store })
    }

    func echo(_ response: BrowserResponse) throws -> [String: String] {
        try JSONDecoder().decode([String: String].self, from: response.body)
    }

    @Test func fetchesFromThePageWithItsCookiesAndUserAgent() async throws {
        let server = try await makeServer()
        defer { server.stop() }
        let transport = makeTransport()
        defer { transport.reset() }
        let response = try await transport.send(BrowserRequest(
            url: server.url("/echo?q=1"),
            headers: ["X-Test": "42", "Accept": "application/json"],
            origins: [server.url("/")],
            userAgent: "BrowserUA/1"
        ))
        #expect(response.status == 200)
        #expect(response.headers["x-reply"] == "yes")
        #expect(response.url == server.url("/echo?q=1"))
        let echo = try echo(response)
        #expect(echo["method"] == "GET")
        #expect(echo["x-test"] == "42")
        #expect(echo["cookie"] == "session=s1")
        #expect(echo["user-agent"] == "BrowserUA/1")
    }

    @Test func returnsBinaryBodiesPostsAndErrorStatuses() async throws {
        let server = try await makeServer()
        defer { server.stop() }
        let transport = makeTransport()
        defer { transport.reset() }
        let origin = server.url("/")
        let image = try await transport.send(BrowserRequest(url: server.url("/bytes"), origins: [origin]))
        #expect(image.body == Self.bytes)

        let posted = try await transport.send(BrowserRequest(
            url: server.url("/echo"),
            method: "POST",
            headers: ["Content-Type": "application/json"],
            body: Data(#"{"a":"é"}"#.utf8),
            origins: [origin]
        ))
        #expect(try echo(posted)["method"] == "POST")
        #expect(try echo(posted)["body"] == #"{"a":"é"}"#)

        let missing = try await transport.send(BrowserRequest(url: server.url("/missing"), origins: [origin]))
        #expect(missing.status == 404)

        // Several at once share the page.
        let statuses = try await withThrowingTaskGroup(of: Int.self) { group in
            for index in 0 ..< 8 {
                group.addTask {
                    try await transport.send(BrowserRequest(url: server.url("/echo?n=\(index)"), origins: [origin]))
                        .status
                }
            }
            var statuses: [Int] = []
            for try await status in group {
                statuses.append(status)
            }
            return statuses
        }
        #expect(statuses == Array(repeating: 200, count: 8))
    }

    /// A page on another origin is refused by CORS (the server sends no CORS headers), so the
    /// request is made again from the API's own origin.
    @Test func fallsBackToTheRequestsOwnOriginWhenCORSRefuses() async throws {
        let server = try await makeServer()
        defer { server.stop() }
        let transport = makeTransport()
        defer { transport.reset() }
        let response = try await transport.send(BrowserRequest(
            url: server.url("/echo", host: "127.0.0.1"),
            origins: [server.url("/"), server.url("/", host: "127.0.0.1")]
        ))
        #expect(response.status == 200)
        #expect(server.requests
            .contains { $0.path == "/robots.txt" && $0.header("Host")?.hasPrefix("127.0.0.1") == true })
    }

    @Test func aChallengedPageIsReportedAsAChallenge() async throws {
        let server = try await makeServer(challengePage: true)
        defer { server.stop() }
        let transport = makeTransport()
        defer { transport.reset() }
        await #expect(throws: BrowserTransportError.self) {
            try await transport.send(BrowserRequest(url: server.url("/echo"), origins: [server.url("/")]))
        }
        do {
            _ = try await transport.send(BrowserRequest(url: server.url("/echo"), origins: [server.url("/")]))
            Issue.record("Expected a challenge")
        } catch let BrowserTransportError.challenge(url) {
            #expect(url.path == "/robots.txt")
        }
    }
}
