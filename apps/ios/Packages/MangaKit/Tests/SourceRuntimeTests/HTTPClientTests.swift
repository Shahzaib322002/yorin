import Foundation
import Testing
import TestSupport
@testable import SourceRuntime

struct HTTPClientTests {
    /// A client wired to the stub, with its own empty cookie store.
    func makeClient(
        userAgent: String = HTTPClient.defaultUserAgent,
        headers: [String: String] = [:],
        rateLimits: [RateLimitRule] = [],
        cookies: [CookieRule] = []
    ) -> HTTPClient {
        HTTPClient(
            session: StubURLProtocol.session(),
            cookieStorage: StubURLProtocol.cookieStorage(),
            userAgent: userAgent,
            headers: headers,
            rateLimits: rateLimits,
            cookies: cookies
        )
    }

    @Test func getReturnsBodyStatusAndText() async throws {
        StubURLProtocol.register(host: "get.test") { _ in
            .init(headers: ["Content-Type": "text/plain; charset=utf-8"], body: Data("héllo".utf8))
        }
        let response = try await makeClient().get("https://get.test/a")
        #expect(response.statusCode == 200)
        #expect(response.text == "héllo")
    }

    @Test func textHonoursTheDeclaredCharset() async throws {
        StubURLProtocol.register(host: "latin1.test") { _ in
            .init(headers: ["Content-Type": "text/html; charset=ISO-8859-1"], body: Data([0x63, 0x61, 0x66, 0xE9]))
        }
        let response = try await makeClient().get("https://latin1.test/")
        #expect(response.text == "café")
    }

    @Test func sendsTheUserAgentAndDefaultHeadersButRequestHeadersWin() async throws {
        StubURLProtocol.register(host: "headers.test") { _ in .init() }
        let client = makeClient(
            userAgent: "TestAgent/1",
            headers: ["Referer": "https://headers.test/", "X-A": "default"]
        )
        _ = try await client.get("https://headers.test/", headers: ["X-A": "override"])

        let request = try #require(StubURLProtocol.requests(to: "headers.test").first)
        #expect(request.value(forHTTPHeaderField: "User-Agent") == "TestAgent/1")
        #expect(request.value(forHTTPHeaderField: "Referer") == "https://headers.test/")
        #expect(request.value(forHTTPHeaderField: "X-A") == "override")
    }

    @Test func defaultUserAgentIsUsedUnlessOverridden() {
        #expect(makeClient().defaultHeaders["User-Agent"] == HTTPClient.defaultUserAgent)
    }

    @Test func unsuccessfulStatusThrowsUnlessTold() async throws {
        StubURLProtocol.register(host: "status.test") { _ in .init(status: 503) }
        let client = makeClient()
        await #expect(throws: try HTTPError.status(503, url: #require(URL(string: "https://status.test/x")))) {
            try await client.get("https://status.test/x")
        }
        let response = try await client.get("https://status.test/x", ensureSuccess: false)
        #expect(response.statusCode == 503)
    }

    @Test func invalidURLStringThrows() async {
        await #expect(throws: HTTPError.invalidURL("not a url")) {
            try await makeClient().get("not a url")
        }
    }

    @Test func storesSetCookieAndSendsItBack() async throws {
        StubURLProtocol.register(host: "cookies.test") { request in
            request.url?.path == "/login"
                ? .init(headers: ["Set-Cookie": "session=abc; Path=/"])
                : .init()
        }
        let client = makeClient()
        _ = try await client.get("https://cookies.test/login")
        _ = try await client.get("https://cookies.test/next")

        let requests = StubURLProtocol.requests(to: "cookies.test")
        #expect(requests[0].value(forHTTPHeaderField: "Cookie") == nil)
        #expect(requests[1].value(forHTTPHeaderField: "Cookie") == "session=abc")
        #expect(try client.cookies(for: #require(URL(string: "https://cookies.test/"))) == ["session": "abc"])
    }

    @Test func keepsCookiesSetOnARedirect() async throws {
        StubURLProtocol.register(host: "redirect.test") { request in
            if request.url?.path == "/start" {
                return .init(
                    status: 302,
                    headers: ["Set-Cookie": "cf_clearance=ok; Path=/"],
                    redirect: URL(string: "https://redirect.test/end")!
                )
            }
            return .init(body: Data("landed".utf8))
        }
        let client = makeClient()
        let response = try await client.get("https://redirect.test/start")

        #expect(response.text == "landed")
        #expect(response.url?.path == "/end")
        let landed = try #require(StubURLProtocol.requests(to: "redirect.test").last)
        #expect(landed.value(forHTTPHeaderField: "Cookie") == "cf_clearance=ok")
    }

    @Test func cookieRulesApplyToTheDomainAndSubdomainsAndWin() async throws {
        StubURLProtocol.register(host: "www.rule.test") { _ in .init() }
        StubURLProtocol.register(host: "other.test") { _ in .init() }
        let client = makeClient(cookies: [CookieRule(domain: "rule.test", ["isAdult": "1"])])

        _ = try await client.get("https://www.rule.test/", headers: ["Cookie": "a=1; isAdult=0"])
        _ = try await client.get("https://other.test/")

        let ruled = try #require(StubURLProtocol.requests(to: "www.rule.test").first)
        #expect(ruled.value(forHTTPHeaderField: "Cookie") == "isAdult=1; a=1")
        // Stored too, for the domain and its subdomains, so a WebView can pick it up later.
        #expect(try client.cookies(for: #require(URL(string: "https://rule.test/"))) == ["isAdult": "1"])
        #expect(try client.cookies(for: #require(URL(string: "https://img.rule.test/"))) == ["isAdult": "1"])
        let other = try #require(StubURLProtocol.requests(to: "other.test").first)
        #expect(other.value(forHTTPHeaderField: "Cookie") == nil)
    }

    @Test func cookieRulesAreReadOnEveryRequest() async throws {
        StubURLProtocol.register(host: "dynamic.test") { _ in .init() }
        let counter = Counter()
        let client = makeClient(cookies: [CookieRule(domain: "dynamic.test") { ["n": "\(counter.next())"] }])

        _ = try await client.get("https://dynamic.test/")
        _ = try await client.get("https://dynamic.test/")

        let cookies = StubURLProtocol.requests(to: "dynamic.test").map { $0.value(forHTTPHeaderField: "Cookie") }
        #expect(cookies.count == 2)
        #expect(cookies[0] != cookies[1])
        // What was stored is what was sent.
        let stored = try client.cookies(for: #require(URL(string: "https://dynamic.test/")))
        #expect(stored["n"].map { "n=\($0)" } == cookies[1])
    }

    @Test func postFormEncodesFieldsInOrder() async throws {
        StubURLProtocol.register(host: "form.test") { _ in .init() }
        _ = try await makeClient().postForm(
            #require(URL(string: "https://form.test/search")),
            fields: ["q": "one piece & co", "page": "2", "sym": "a+b/c"]
        )
        let request = try #require(StubURLProtocol.requests(to: "form.test").first)
        #expect(request.httpMethod == "POST")
        #expect(request.value(forHTTPHeaderField: "Content-Type") == "application/x-www-form-urlencoded")
        #expect(request.httpBody
            .flatMap { String(bytes: $0, encoding: .utf8) } == "q=one+piece+%26+co&page=2&sym=a%2Bb%2Fc")
    }

    @Test func decodesJSON() async throws {
        struct Payload: Decodable, Equatable { let title: String }
        StubURLProtocol.register(host: "json.test") { _ in .init(body: Data(#"{"title":"Berserk"}"#.utf8)) }
        let payload = try await makeClient().get("https://json.test/").json(Payload.self)
        #expect(payload == Payload(title: "Berserk"))
    }

    @Test func documentResolvesRelativeLinksAgainstTheFinalURL() async throws {
        StubURLProtocol.register(host: "html.test") { _ in
            .init(body: Data(#"<a href="/manga/1">One</a><a href="ch/2">Two</a>"#.utf8))
        }
        let document = try await makeClient().get("https://html.test/list/").document()
        let links = try document.select("a").array().map { try $0.absUrl("href") }
        #expect(links == ["https://html.test/manga/1", "https://html.test/list/ch/2"])
    }

    @Test func rateLimitedRequestsAreSpacedOut() async throws {
        StubURLProtocol.register(host: "limited.test") { _ in .init() }
        let client = makeClient(rateLimits: [.host("limited.test", permits: 1, period: .milliseconds(150))])

        let start = ContinuousClock.now
        for _ in 0 ..< 3 {
            _ = try await client.get("https://limited.test/")
        }
        // Three requests with one permit per 150 ms: the 2nd waits until 150 ms, the 3rd until 300 ms.
        // Only a lower bound is checked, so a slow machine cannot make this flaky.
        #expect(ContinuousClock.now - start >= .milliseconds(300))
    }

    @Test func formEncodingMatchesOkHttp() {
        #expect(HTTPClient.formEncode("a b") == "a+b")
        #expect(HTTPClient.formEncode("ä") == "%C3%A4")
        #expect(HTTPClient.formEncode("-._*~") == "-._*%7E")
    }
}

/// Thread-safe counter for cookie providers, which are `@Sendable`.
final class Counter: Sendable {
    private let state = NSLock()
    private nonisolated(unsafe) var value = 0

    func next() -> Int {
        state.withLock {
            value += 1
            return value
        }
    }
}

/// Hands out a clearance cookie, like a browser that passed the check.
final class FakeSolver: ChallengeSolver, @unchecked Sendable {
    private let lock = NSLock()
    private var calls = 0
    let succeed: Bool

    init(succeed: Bool) {
        self.succeed = succeed
    }

    var callCount: Int {
        lock.withLock { calls }
    }

    func solve(url: URL, userAgent _: String, cookieStorage: HTTPCookieStorage) async -> Bool {
        lock.withLock { calls += 1 }
        guard succeed, let host = url.host else { return false }
        let cookie = HTTPCookie(properties: [.domain: host, .path: "/", .name: "cf_clearance", .value: "ok"])!
        cookieStorage.setCookie(cookie)
        return true
    }
}

struct ChallengeTests {
    func client(_ solver: FakeSolver?) -> HTTPClient {
        HTTPClient(
            session: StubURLProtocol.session(),
            cookieStorage: StubURLProtocol.cookieStorage(),
            challengeSolver: solver
        )
    }

    /// Answers with a Cloudflare challenge until the request carries a clearance cookie.
    func registerProtected(host: String) {
        StubURLProtocol.register(host: host) { request in
            if request.value(forHTTPHeaderField: "Cookie")?.contains("cf_clearance=ok") == true {
                return .init(body: Data("content".utf8))
            }
            return .init(status: 503, headers: ["Server": "cloudflare"], body: Data("Just a moment...".utf8))
        }
    }

    @Test func detectsCloudflareLikeJ2K() throws {
        let url = try #require(URL(string: "https://x.test/"))
        func response(_ status: Int, _ server: String?) -> HTTPURLResponse {
            HTTPURLResponse(
                url: url,
                statusCode: status,
                httpVersion: nil,
                headerFields: server.map { ["Server": $0] }
            )!
        }
        #expect(CloudflareChallenge.isChallenge(response(503, "cloudflare")))
        #expect(CloudflareChallenge.isChallenge(response(403, "cloudflare-nginx")))
        #expect(!CloudflareChallenge.isChallenge(response(404, "cloudflare")))
        #expect(!CloudflareChallenge.isChallenge(response(503, "nginx")))
        let block = Data("<title>Attention Required! | Cloudflare</title><h1>Sorry, you have been blocked</h1>".utf8)
        #expect(CloudflareChallenge.isChallenge(response(403, "cloudflare")))
        #expect(!CloudflareChallenge.isChallenge(response(403, "cloudflare"), body: block))
        #expect(CloudflareChallenge.isChallenge(
            response(403, "cloudflare"),
            body: Data("<title>Just a moment...</title>".utf8)
        ))
    }

    @Test func solvesOnceThenRetries() async throws {
        registerProtected(host: "cf-solve.test")
        let solver = FakeSolver(succeed: true)
        let response = try await client(solver).get("https://cf-solve.test/page")
        #expect(response.text == "content")
        #expect(solver.callCount == 1)
    }

    @Test func failsClearlyWhenTheCheckCannotBePassed() async throws {
        registerProtected(host: "cf-fail.test")
        let url = try #require(URL(string: "https://cf-fail.test/page"))
        await #expect(throws: HTTPError.challenge(url: url)) {
            try await client(FakeSolver(succeed: false)).get(url)
        }
        await #expect(throws: HTTPError.challenge(url: url)) {
            try await client(nil).get(url)
        }
    }
}

struct ChallengeWithoutSolverTests {
    /// A clearance cookie the site no longer accepts is kept (it was earned in the WebView and a
    /// stray challenged request must not delete it), and the error says what was sent.
    @Test func keepsTheClearanceAndExplainsTheFailure() async throws {
        StubURLProtocol.register(host: "cf-kept.test") { _ in
            .init(status: 403, headers: ["Server": "cloudflare"], body: Data("Just a moment...".utf8))
        }
        let storage = StubURLProtocol.cookieStorage()
        let url = try #require(URL(string: "https://cf-kept.test/page"))
        try storage.setCookie(#require(HTTPCookie(properties: [
            .domain: "cf-kept.test", .path: "/", .name: "cf_clearance", .value: "earned",
        ])))
        let client = HTTPClient(session: StubURLProtocol.session(), cookieStorage: storage)
        await #expect(throws: HTTPError.challenge(url: url)) {
            try await client.get(url)
        }
        #expect(client.cookies(for: url)["cf_clearance"] == "earned")
        #expect(HTTPError.challenge(url: url).localizedDescription.contains("clearance cookie sent"))
    }
}

struct BrowserUserAgentTests {
    @Test func looksUpTheHostThenItsParentDomains() {
        let agents = WebViewUserAgents()
        agents.set("Browser/1", forHost: "www.site.test")
        #expect(agents.userAgent(forHost: "site.test") == "Browser/1")
        #expect(agents.userAgent(forHost: "api.site.test") == "Browser/1")
        #expect(agents.userAgent(forHost: "other.test") == nil)
    }

    @Test func persistsInDefaults() throws {
        let defaults = try #require(UserDefaults(suiteName: "tests.\(UUID().uuidString)"))
        WebViewUserAgents(defaults: defaults).set("Browser/2", forHost: "kept.test")
        #expect(WebViewUserAgents(defaults: defaults).userAgent(forHost: "kept.test") == "Browser/2")
    }

    @Test func theBrowsersUserAgentReplacesTheDefaultForItsSite() async throws {
        StubURLProtocol.register(host: "ua-browser.test") { _ in .init() }
        StubURLProtocol.register(host: "ua-other.test") { _ in .init() }
        let agents = WebViewUserAgents()
        agents.set("Browser/3", forHost: "ua-browser.test")
        let client = HTTPClient(
            session: StubURLProtocol.session(),
            cookieStorage: StubURLProtocol.cookieStorage(),
            userAgent: "Default/1",
            browserUserAgents: agents
        )
        _ = try await client.get("https://ua-browser.test/")
        _ = try await client.get("https://ua-other.test/")
        _ = try await client.get("https://ua-browser.test/", headers: ["User-Agent": "Explicit/1"])

        let browser = StubURLProtocol.requests(to: "ua-browser.test")
        #expect(browser.first?.value(forHTTPHeaderField: "User-Agent") == "Browser/3")
        #expect(browser.last?.value(forHTTPHeaderField: "User-Agent") == "Explicit/1")
        #expect(StubURLProtocol.requests(to: "ua-other.test").first?.value(forHTTPHeaderField: "User-Agent")
            == "Default/1")
    }

    @Test func recognisesTheCfMitigatedHeader() throws {
        let url = try #require(URL(string: "https://x.test/"))
        let response = try #require(HTTPURLResponse(
            url: url,
            statusCode: 403,
            httpVersion: nil,
            headerFields: ["cf-mitigated": "challenge", "Server": "nginx"]
        ))
        #expect(CloudflareChallenge.isChallenge(response))
    }
}
