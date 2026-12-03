import Foundation
import Testing
import TestSupport
@testable import SourceRuntime

/// Answers like a browser with a valid clearance, or with a check, or not at all.
final class FakeTransport: BrowserTransport, @unchecked Sendable {
    enum Mode { case content, challenge, pageChallenge, failure }

    private let lock = NSLock()
    private var sent: [BrowserRequest] = []
    let mode: Mode

    init(_ mode: Mode) {
        self.mode = mode
    }

    var requests: [BrowserRequest] {
        lock.withLock { sent }
    }

    func send(_ request: BrowserRequest) async throws -> BrowserResponse {
        lock.withLock { sent.append(request) }
        switch mode {
        case .content:
            return BrowserResponse(
                status: 200,
                url: request.url,
                headers: ["content-type": "text/plain; charset=utf-8"],
                body: Data("from browser".utf8)
            )
        case .challenge:
            return BrowserResponse(status: 403, url: request.url, headers: ["server": "cloudflare"], body: Data())
        case .pageChallenge:
            throw BrowserTransportError.challenge(url: request.origins[0])
        case .failure:
            throw BrowserTransportError.failed("TypeError: Load failed")
        }
    }
}

struct BrowserRouteTests {
    @Test func startsInTheBrowserOnlyForRoutedHostsWithATransport() {
        let routing = BrowserRouting()
        routing.route("API.site.test")
        #expect(BrowserRoute.startsInBrowser(host: "api.site.test", routing: routing, hasTransport: true))
        #expect(!BrowserRoute.startsInBrowser(host: "api.site.test", routing: routing, hasTransport: false))
        #expect(!BrowserRoute.startsInBrowser(host: "site.test", routing: routing, hasTransport: true))
        #expect(!BrowserRoute.startsInBrowser(host: "api.site.test", routing: nil, hasTransport: true))
    }

    @Test func retriesInTheBrowserOnlyAfterTheWebViewWasUsed() {
        let agents = WebViewUserAgents()
        #expect(!BrowserRoute.retriesInBrowser(host: "api.site.test", userAgents: agents, hasTransport: true))
        agents.set("Browser/1", forHost: "site.test")
        #expect(BrowserRoute.retriesInBrowser(host: "api.site.test", userAgents: agents, hasTransport: true))
        #expect(!BrowserRoute.retriesInBrowser(host: "api.site.test", userAgents: agents, hasTransport: false))
    }

    @Test func asksAnAPISubdomainFromTheSiteFirstAndOtherSitesFromTheirOwnOrigin() throws {
        let site = URL(string: "https://www.site.test/manga")
        let api = try #require(URL(string: "https://api.site.test/v1/list?x=1"))
        #expect(BrowserRoute.origins(for: api, site: site).map(\.absoluteString)
            == ["https://www.site.test/", "https://api.site.test/"])
        let page = try #require(URL(string: "https://www.site.test/a"))
        #expect(BrowserRoute.origins(for: page, site: site).map(\.absoluteString) == ["https://www.site.test/"])
        let other = try #require(URL(string: "https://api.other.test:8443/x"))
        #expect(BrowserRoute.origins(for: other, site: site).map(\.absoluteString) == ["https://api.other.test:8443/"])
        #expect(BrowserRoute.origins(for: other, site: nil).count == 1)
    }

    @Test func dropsHeadersFetchCannotSet() {
        let headers = BrowserRoute.browserHeaders([
            "User-Agent": "x", "Cookie": "a=b", "Referer": "r", "Origin": "o", "Sec-Fetch-Mode": "cors",
            "Accept": "application/json", "X-Api-Key": "k", "Content-Type": "application/json",
        ])
        #expect(headers == ["Accept": "application/json", "X-Api-Key": "k", "Content-Type": "application/json"])
    }

    @Test func routingIsSaved() throws {
        let defaults = try #require(UserDefaults(suiteName: "tests.\(UUID().uuidString)"))
        BrowserRouting(defaults: defaults).route("kept.test")
        #expect(BrowserRouting(defaults: defaults).isRouted("kept.test"))
        BrowserRouting(defaults: defaults).unroute("kept.test")
        #expect(!BrowserRouting(defaults: defaults).isRouted("kept.test"))
    }
}

struct BrowserTransportClientTests {
    func client(_ transport: FakeTransport?, agents: WebViewUserAgents, routing: BrowserRouting) -> HTTPClient {
        HTTPClient(
            session: StubURLProtocol.session(),
            cookieStorage: StubURLProtocol.cookieStorage(),
            headers: ["X-Source": "1", "Referer": "https://site.test/"],
            site: URL(string: "https://site.test"),
            browserUserAgents: agents,
            browserTransport: transport,
            browserRouting: routing
        )
    }

    func challenged(_ host: String) {
        StubURLProtocol.register(host: host) { _ in
            .init(status: 403, headers: ["Server": "cloudflare"], body: Data("Just a moment...".utf8))
        }
    }

    @Test func aChallengedHostPassedInTheWebViewGoesThroughTheBrowserAndStaysThere() async throws {
        challenged("api.br-route.test")
        let agents = WebViewUserAgents()
        agents.set("Browser/9", forHost: "br-route.test")
        let routing = BrowserRouting()
        let transport = FakeTransport(.content)
        let client = HTTPClient(
            session: StubURLProtocol.session(),
            cookieStorage: StubURLProtocol.cookieStorage(),
            headers: ["X-Source": "1"],
            site: URL(string: "https://br-route.test"),
            browserUserAgents: agents,
            browserTransport: transport,
            browserRouting: routing
        )
        let first = try await client.get("https://api.br-route.test/list")
        #expect(first.text == "from browser")
        #expect(routing.isRouted("api.br-route.test"))
        #expect(StubURLProtocol.requests(to: "api.br-route.test").count == 1)

        // Routed now: no direct request first.
        _ = try await client.post(
            #require(URL(string: "https://api.br-route.test/search")),
            body: Data("{}".utf8),
            contentType: "application/json"
        )
        #expect(StubURLProtocol.requests(to: "api.br-route.test").count == 1)
        let sent = try #require(transport.requests.last)
        #expect(sent.method == "POST")
        #expect(sent.body == Data("{}".utf8))
        #expect(sent.headers["Content-Type"] == "application/json")
        #expect(sent.headers["X-Source"] == "1")
        #expect(sent.headers["User-Agent"] == nil)
        #expect(sent.userAgent == "Browser/9")
        #expect(sent.origins.map(\.absoluteString) == ["https://br-route.test/", "https://api.br-route.test/"])
    }

    @Test func withoutTheWebViewTheChallengeIsShownAndTheBrowserIsNotAsked() async throws {
        challenged("br-fresh.test")
        let transport = FakeTransport(.content)
        let url = try #require(URL(string: "https://br-fresh.test/x"))
        await #expect(throws: HTTPError.challenge(url: url)) {
            try await client(transport, agents: WebViewUserAgents(), routing: BrowserRouting()).get(url)
        }
        #expect(transport.requests.isEmpty)
    }

    @Test func aChallengeInTheBrowserSendsTheUserBackToTheWebView() async throws {
        challenged("br-again.test")
        let agents = WebViewUserAgents()
        agents.set("Browser/1", forHost: "br-again.test")
        let url = try #require(URL(string: "https://br-again.test/x"))
        for mode in [FakeTransport.Mode.challenge, .pageChallenge] {
            let routing = BrowserRouting()
            await #expect(throws: HTTPError.challenge(url: url)) {
                try await client(FakeTransport(mode), agents: agents, routing: routing).get(url)
            }
            #expect(!routing.isRouted("br-again.test"))
        }
        // Already routed: the browser's challenge is final, without a direct request.
        let routing = BrowserRouting()
        routing.route("br-again.test")
        let before = StubURLProtocol.requests(to: "br-again.test").count
        await #expect(throws: HTTPError.challenge(url: url)) {
            try await client(FakeTransport(.challenge), agents: agents, routing: routing).get(url)
        }
        #expect(StubURLProtocol.requests(to: "br-again.test").count == before)
        #expect(HTTPError.challenge(url: url).localizedDescription.contains("Browser request: challenged"))
    }

    @Test func aBrowserThatCannotMakeTheRequestFallsBackToADirectOne() async throws {
        StubURLProtocol.register(host: "br-fallback.test") { _ in .init(body: Data("direct".utf8)) }
        let routing = BrowserRouting()
        routing.route("br-fallback.test")
        let transport = FakeTransport(.failure)
        let response = try await client(transport, agents: WebViewUserAgents(), routing: routing)
            .get("https://br-fallback.test/x")
        #expect(response.text == "direct")
        #expect(transport.requests.count == 1)
        #expect(!routing.isRouted("br-fallback.test"))
    }

    @Test func aFailedBrowserRetryKeepsTheChallengeAndSaysWhy() async throws {
        challenged("br-fail.test")
        let agents = WebViewUserAgents()
        agents.set("Browser/1", forHost: "br-fail.test")
        let url = try #require(URL(string: "https://br-fail.test/x"))
        await #expect(throws: HTTPError.challenge(url: url)) {
            try await client(FakeTransport(.failure), agents: agents, routing: BrowserRouting()).get(url)
        }
        #expect(HTTPError.challenge(url: url).localizedDescription.contains("Load failed"))
    }
}

struct ChallengeNotesTests {
    @Test func saysWhatTheBrowserHadAndWhatWasNotCopied() {
        let notes = ChallengeNotes()
        #expect(notes.note(for: "n.test").isEmpty)
        notes.record(host: "n.test", hadClearance: false, browserUserAgent: false)
        #expect(notes.note(for: "n.test").isEmpty)
        notes.record(host: "n.test", hadClearance: false, browserUserAgent: true)
        notes.recordBrowserCookies(
            .init(names: ["cf_clearance", "session"], partitioned: ["cf_clearance"], notCopied: ["cf_clearance"]),
            host: "n.test"
        )
        let note = notes.note(for: "N.test")
        #expect(note.contains("no clearance cookie, browser User-Agent."))
        #expect(note.contains("WebView had: cf_clearance (partitioned), session."))
        #expect(note.contains("Not copied to the app: cf_clearance."))
        notes.recordBrowserFetch(host: "n.test", outcome: "timed out")
        #expect(notes.note(for: "n.test").contains("Browser request: timed out."))
    }
}
