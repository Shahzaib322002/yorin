import Foundation
import SourceRuntime
import Testing
import TestSupport
@testable import NovelRuntime

private let publicGuard = NetworkGuard { host in host.hasPrefix("private") ? ["10.0.0.5"] : ["93.184.216.34"] }

/// Answers each direct request from a script and records what it saw.
private final class FakeDirect: NovelHTTPTransport, @unchecked Sendable {
    private let lock = NSLock()
    private var queue: [NovelHTTPResponse]
    private(set) var urls: [String] = []

    init(_ responses: [NovelHTTPResponse]) {
        queue = responses
    }

    func send(_ request: NovelHTTPRequest) async throws -> NovelHTTPResponse {
        lock.withLock {
            urls.append(request.url)
            return queue.isEmpty ? NovelHTTPResponse(status: 200, url: request.url) : queue.removeFirst()
        }
    }
}

private final class FakeBrowser: NovelBrowserFetching, @unchecked Sendable {
    private let lock = NSLock()
    private var script: [Result<NovelHTTPResponse, NovelBrowserError>]
    // swiftlint:disable:next large_tuple
    private(set) var calls: [(request: NovelBrowserRequest, parkedAt: URL, userAgent: String?)] = []
    private var running = 0
    private(set) var maxRunning = 0
    var delay: Duration = .zero

    init(_ script: [Result<NovelHTTPResponse, NovelBrowserError>]) {
        self.script = script
    }

    func fetch(_ request: NovelBrowserRequest, host _: String, parkedAt: URL, userAgent: String?) async throws
        -> NovelHTTPResponse {
        let next = lock.withLock {
            calls.append((request, parkedAt, userAgent))
            running += 1
            maxRunning = max(maxRunning, running)
            return script.isEmpty ? .success(NovelHTTPResponse(status: 200, url: request.url.absoluteString)) :
                script.removeFirst()
        }
        defer { lock.withLock { running -= 1 } }
        if delay > .zero {
            try await Task.sleep(for: delay)
        }
        return try next.get()
    }
}

private final class FakeSettler: NovelBrowserSettling, @unchecked Sendable {
    let passes: Bool
    private let lock = NSLock()
    private(set) var urls: [URL] = []

    init(passes: Bool) {
        self.passes = passes
    }

    func settle(url: URL, host _: String, userAgent _: String?, timeout _: Duration) async -> Bool {
        lock.withLock { urls.append(url) }
        return passes
    }
}

private func check(_ url: String) -> NovelHTTPResponse {
    NovelHTTPResponse(
        status: 403,
        url: url,
        headers: ["content-type": "text/html"],
        body: Data("<html><title>Just a moment...</title></html>".utf8)
    )
}

private func page(_ url: String, _ text: String = "<p>ok</p>") -> NovelHTTPResponse {
    NovelHTTPResponse(status: 200, url: url, body: Data(text.utf8))
}

private func transport(
    direct: FakeDirect,
    browser: FakeBrowser,
    hosts: NovelBrowserHosts,
    excluded: @escaping @Sendable (String) -> Bool = { _ in false },
    settler: FakeSettler? = nil,
    timeout: Duration = .seconds(60)
) -> NovelBrowserTransport {
    NovelBrowserTransport(
        direct: direct,
        support: NovelBrowserSupport(
            hosts: hosts,
            fetcher: browser,
            settler: settler,
            excluded: excluded,
            networkGuard: publicGuard,
            userAgents: nil
        ),
        pluginID: "example",
        timeout: timeout
    )
}

struct NovelBrowserRoutingTests {
    @Test func aHostThatIsOffGoesDirect() async throws {
        let direct = FakeDirect([page("https://novels.example/a")])
        let browser = FakeBrowser([])
        let hosts = NovelBrowserHosts()
        let response = try await transport(direct: direct, browser: browser, hosts: hosts)
            .send(NovelHTTPRequest(url: "https://novels.example/a"))
        #expect(response.status == 200)
        #expect(direct.urls == ["https://novels.example/a"])
        #expect(browser.calls.isEmpty)
        #expect(hosts.usedHosts(plugin: "example") == ["novels.example"])
    }

    @Test func aHostThatIsOnGoesThroughTheBrowserOnly() async throws {
        let direct = FakeDirect([])
        let browser = FakeBrowser([.success(page("https://novels.example/a", "hi"))])
        let hosts = NovelBrowserHosts()
        hosts.setOn(true, host: "Novels.Example")
        let response = try await transport(direct: direct, browser: browser, hosts: hosts)
            .send(NovelHTTPRequest(url: "https://novels.example/a", headers: ["cookie": "x=1", "x-a": "1"]))
        #expect((String(bytes: response.body, encoding: .utf8) ?? "") == "hi")
        #expect(direct.urls.isEmpty)
        #expect(browser.calls.first?.request.headers == ["x-a": "1"])
        #expect(browser.calls.first?.parkedAt.absoluteString == "https://novels.example/")
    }

    @Test func otherHostsStayDirectWhileOneIsOn() async throws {
        let direct = FakeDirect([page("https://cdn.example.org/x")])
        let browser = FakeBrowser([])
        let hosts = NovelBrowserHosts()
        hosts.setOn(true, host: "novels.example")
        _ = try await transport(direct: direct, browser: browser, hosts: hosts)
            .send(NovelHTTPRequest(url: "https://cdn.example.org/x"))
        #expect(browser.calls.isEmpty)
    }

    @Test func aBookServerIsNeverInBrowserMode() async throws {
        let direct = FakeDirect([page("https://books.example/opds")])
        let browser = FakeBrowser([])
        let hosts = NovelBrowserHosts()
        hosts.setOn(true, host: "books.example")
        _ = try await transport(direct: direct, browser: browser, hosts: hosts, excluded: { $0 == "books.example" })
            .send(NovelHTTPRequest(url: "https://books.example/opds"))
        #expect(browser.calls.isEmpty)
        #expect(direct.urls.count == 1)
    }

    @Test func aCheckRightAfterASolvedCheckEntersBrowserMode() async throws {
        let direct = FakeDirect([check("https://novels.example/a")])
        let browser = FakeBrowser([.success(page("https://novels.example/a", "real"))])
        let hosts = NovelBrowserHosts()
        hosts.noteSolved(host: "novels.example")
        let response = try await transport(direct: direct, browser: browser, hosts: hosts)
            .send(NovelHTTPRequest(url: "https://novels.example/a"))
        #expect((String(bytes: response.body, encoding: .utf8) ?? "") == "real")
        #expect(hosts.isOn("novels.example"))
        // The page parks where the check showed.
        #expect(browser.calls.first?.parkedAt.absoluteString == "https://novels.example/a")
    }

    private func plainCheckPage(_ url: String) -> NovelHTTPResponse {
        NovelHTTPResponse(
            status: 503,
            url: url,
            headers: ["Content-Type": "text/html; charset=utf-8"],
            body: Data("<html><body>Please wait while we check your connection.</body></html>".utf8)
        )
    }

    @Test func aNativeCheckPageThatIsNotCloudflareEntersBrowserModeRightAfterASolvedWindow() async throws {
        let direct = FakeDirect([plainCheckPage("https://novels.example/a")])
        let browser = FakeBrowser([.success(page("https://novels.example/a", "real"))])
        let hosts = NovelBrowserHosts()
        hosts.noteSolved(host: "novels.example")
        let response = try await transport(direct: direct, browser: browser, hosts: hosts)
            .send(NovelHTTPRequest(url: "https://novels.example/a"))
        #expect((String(bytes: response.body, encoding: .utf8) ?? "") == "real")
        #expect(hosts.isOn("novels.example"))
        #expect(browser.calls.count == 1)
    }

    @Test func aNativeCheckPageNobodySolvedIsLeftToThePlugin() async throws {
        let direct = FakeDirect([plainCheckPage("https://novels.example/a")])
        let browser = FakeBrowser([])
        let hosts = NovelBrowserHosts()
        let response = try await transport(direct: direct, browser: browser, hosts: hosts)
            .send(NovelHTTPRequest(url: "https://novels.example/a"))
        #expect(response.status == 503)
        #expect(!hosts.isOn("novels.example"))
        #expect(browser.calls.isEmpty)
    }

    @Test func aSolvedWindowDoesNotTurnAJsonErrorIntoACheck() async throws {
        let json = NovelHTTPResponse(
            status: 503,
            url: "https://novels.example/api",
            headers: ["content-type": "application/json"],
            body: Data(#"{"error":"busy"}"#.utf8)
        )
        let hosts = NovelBrowserHosts()
        hosts.noteSolved(host: "novels.example")
        let response = try await transport(direct: FakeDirect([json]), browser: FakeBrowser([]), hosts: hosts)
            .send(NovelHTTPRequest(url: "https://novels.example/api"))
        #expect(response.status == 503)
        #expect(!hosts.isOn("novels.example"))
        #expect(hosts.hasSolved(host: "novels.example"))
    }

    @Test func aCheckWithoutASolvedCheckStaysAChallenge() async throws {
        let direct = FakeDirect([check("https://novels.example/a")])
        let browser = FakeBrowser([])
        let hosts = NovelBrowserHosts()
        let response = try await transport(direct: direct, browser: browser, hosts: hosts)
            .send(NovelHTTPRequest(url: "https://novels.example/a"))
        #expect(response.status == 403)
        #expect(!hosts.isOn("novels.example"))
        #expect(browser.calls.isEmpty)
    }

    @Test func aCheckThatPassesByItselfIsRetriedUnseen() async throws {
        let direct = FakeDirect([check("https://novels.example/a"), page("https://novels.example/a", "real")])
        let settler = FakeSettler(passes: true)
        let hosts = NovelBrowserHosts()
        let response = try await transport(direct: direct, browser: FakeBrowser([]), hosts: hosts, settler: settler)
            .send(NovelHTTPRequest(url: "https://novels.example/a"))
        #expect((String(bytes: response.body, encoding: .utf8) ?? "") == "real")
        #expect(settler.urls.map(\.absoluteString) == ["https://novels.example/a"])
        #expect(!hosts.isOn("novels.example"))
    }

    @Test func aCheckThatPassesButStillBlocksTheAppEntersBrowserMode() async throws {
        let direct = FakeDirect([check("https://novels.example/a"), check("https://novels.example/a")])
        let browser = FakeBrowser([.success(page("https://novels.example/a", "real"))])
        let hosts = NovelBrowserHosts()
        let response = try await transport(
            direct: direct, browser: browser, hosts: hosts, settler: FakeSettler(passes: true)
        ).send(NovelHTTPRequest(url: "https://novels.example/a"))
        #expect((String(bytes: response.body, encoding: .utf8) ?? "") == "real")
        #expect(hosts.isOn("novels.example"))
    }

    @Test func aCheckThatDoesNotPassShowsTheWindowAndWaitsBeforeTryingAgain() async throws {
        let direct = FakeDirect([check("https://novels.example/a"), check("https://novels.example/a")])
        let settler = FakeSettler(passes: false)
        let hosts = NovelBrowserHosts()
        let sender = transport(direct: direct, browser: FakeBrowser([]), hosts: hosts, settler: settler)
        #expect(try await sender.send(NovelHTTPRequest(url: "https://novels.example/a")).status == 403)
        #expect(try await sender.send(NovelHTTPRequest(url: "https://novels.example/a")).status == 403)
        #expect(settler.urls.count == 1)
    }

    @Test func theBrowserShowingTheCheckGetsOneUnseenTryToo() async throws {
        let shown = try #require(URL(string: "https://novels.example/library"))
        let browser = FakeBrowser([.failure(.check(url: shown)), .success(page("https://novels.example/a", "real"))])
        let hosts = NovelBrowserHosts()
        hosts.setOn(true, host: "novels.example")
        let response = try await transport(
            direct: FakeDirect([]), browser: browser, hosts: hosts, settler: FakeSettler(passes: true)
        ).send(NovelHTTPRequest(url: "https://novels.example/a"))
        #expect((String(bytes: response.body, encoding: .utf8) ?? "") == "real")
        #expect(browser.calls.count == 2)
    }

    @Test func aSolvedCheckIsUsedUpAndExpires() {
        let hosts = NovelBrowserHosts()
        let start = Date(timeIntervalSince1970: 1000)
        hosts.noteSolved(host: "a.example", now: start)
        #expect(hosts.takeSolved(host: "a.example", now: start + 60))
        #expect(!hosts.takeSolved(host: "a.example", now: start + 61))
        hosts.noteSolved(host: "a.example", now: start)
        #expect(!hosts.takeSolved(host: "a.example", now: start + NovelBrowserMode.solvedWindow + 1))
    }

    @Test func theBrowserShowingTheCheckBecomesAChallengeAtThatAddress() async throws {
        let direct = FakeDirect([])
        let shown = try #require(URL(string: "https://novels.example/library"))
        let browser = FakeBrowser([.failure(.check(url: shown))])
        let hosts = NovelBrowserHosts()
        hosts.setOn(true, host: "novels.example")
        let response = try await transport(direct: direct, browser: browser, hosts: hosts)
            .send(NovelHTTPRequest(url: "https://novels.example/a"))
        #expect(response.status == 403)
        #expect(response.url == shown.absoluteString)
        #expect(NovelBrowserTransport.isCheck(response))
        #expect(hosts.checkURL(host: "novels.example") == shown)
    }

    @Test func aPrivateAddressOrRedirectIsRefused() async {
        let hosts = NovelBrowserHosts()
        hosts.setOn(true, host: "private.example")
        hosts.setOn(true, host: "novels.example")
        let direct = FakeDirect([])
        await #expect(throws: NovelBrowserError.self) {
            try await transport(direct: direct, browser: FakeBrowser([]), hosts: hosts)
                .send(NovelHTTPRequest(url: "https://private.example/a"))
        }
        let ends = FakeBrowser([.success(page("http://private.example/inside"))])
        await #expect(throws: NovelBrowserError.self) {
            try await transport(direct: direct, browser: ends, hosts: hosts)
                .send(NovelHTTPRequest(url: "https://novels.example/a"))
        }
    }

    @Test func requestsToOneHostRunOneAtATime() async throws {
        let browser = FakeBrowser([])
        browser.delay = .milliseconds(30)
        let hosts = NovelBrowserHosts()
        hosts.setOn(true, host: "novels.example")
        let sender = transport(direct: FakeDirect([]), browser: browser, hosts: hosts)
        try await withThrowingTaskGroup(of: Void.self) { group in
            for index in 0 ..< 4 {
                group.addTask { _ = try await sender.send(NovelHTTPRequest(url: "https://novels.example/\(index)")) }
            }
            try await group.waitForAll()
        }
        #expect(browser.calls.count == 4)
        #expect(browser.maxRunning == 1)
    }

    @Test func aSlowPageTimesOut() async {
        let browser = FakeBrowser([])
        browser.delay = .seconds(5)
        let hosts = NovelBrowserHosts()
        hosts.setOn(true, host: "novels.example")
        await #expect(throws: NovelBrowserError.timedOut) {
            try await transport(direct: FakeDirect([]), browser: browser, hosts: hosts, timeout: .milliseconds(20))
                .send(NovelHTTPRequest(url: "https://novels.example/a"))
        }
    }

    @Test func hostsSurviveARelaunchAndAreForgottenWithThePlugin() throws {
        let suite = "novel-browser-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let hosts = NovelBrowserHosts(defaults: defaults)
        hosts.noteUsed(host: "novels.example", plugin: "example")
        hosts.setOn(true, host: "novels.example")
        let again = NovelBrowserHosts(defaults: defaults)
        #expect(again.isOn("novels.example"))
        #expect(again.usedHosts(plugin: "example") == ["novels.example"])
        again.clear(plugin: "example")
        #expect(!NovelBrowserHosts(defaults: defaults).isOn("novels.example"))
    }
}

struct NovelBrowserDataTests {
    @Test func theRequestKeepsOnlyWhatAPageMaySend() throws {
        let request = NovelHTTPRequest(
            url: "https://novels.example/api",
            method: "post",
            headers: [
                "Cookie": "a=1",
                "Host": "x",
                "content-length": "3",
                "user-agent": "u",
                "x-a": "1",
                "referer": "https://novels.example/",
                "sec-fetch-mode": "cors",
            ],
            body: Data("abc".utf8)
        )
        let browser = try #require(NovelBrowserMode.request(for: request))
        #expect(browser.headers == ["x-a": "1"])
        #expect(browser.method == "POST")
        #expect(browser.bodyBase64 == "YWJj")
        #expect(browser.referrer == "https://novels.example/")
        #expect(browser.maxBytes == 20 * 1024 * 1024)
    }

    @Test func aGetHasNoBody() throws {
        let request = NovelHTTPRequest(url: "https://novels.example/", body: Data("x".utf8))
        #expect(try #require(NovelBrowserMode.request(for: request)).bodyBase64 == nil)
    }

    @Test func decodesTheScriptsAnswer() throws {
        let value: [String: Any] = [
            "ok": true, "status": 200, "url": "https://novels.example/a",
            "headers": ["Content-Type": "text/html"], "bodyBase64": Data("hello".utf8).base64EncodedString(),
        ]
        let response = try NovelBrowserMode.decode(value)
        #expect(response.status == 200)
        #expect(response.headers == ["content-type": "text/html"])
        #expect((String(bytes: response.body, encoding: .utf8) ?? "") == "hello")
    }

    @Test func rejectsABodyOverTheCap() {
        let value: [String: Any] = [
            "ok": true, "status": 200, "url": "u", "headers": [String: String](),
            "bodyBase64": Data(count: 100).base64EncodedString(),
        ]
        #expect(throws: NovelBrowserError.tooLarge) { try NovelBrowserMode.decode(value, maxBytes: 50) }
        #expect(throws: Never.self) { try NovelBrowserMode.decode(value, maxBytes: 100) }
    }

    @Test func readsTheScriptsFailures() {
        #expect(throws: NovelBrowserError.timedOut) { try NovelBrowserMode.decode(["ok": false, "error": "timeout"]) }
        #expect(throws: NovelBrowserError.tooLarge) { try NovelBrowserMode.decode(["ok": false, "error": "tooLarge"]) }
        #expect(throws: NovelBrowserError.failed("boom")) {
            try NovelBrowserMode.decode(["ok": false, "error": "boom"])
        }
        #expect(throws: NovelBrowserError.self) { try NovelBrowserMode.decode(nil) }
        #expect(throws: NovelBrowserError.self) {
            try NovelBrowserMode.decode(["ok": true, "status": 0, "bodyBase64": ""])
        }
    }

    @Test func recognisesChecks() {
        let page = Data("<html><title>Just a moment...</title></html>".utf8)
        #expect(NovelBrowserMode.looksLikeCheck(status: 403, headers: [:], body: page))
        #expect(NovelBrowserMode.looksLikeCheck(status: 200, headers: [:], body: page))
        #expect(NovelBrowserMode.looksLikeCheck(status: 403, headers: ["cf-mitigated": "challenge"], body: Data()))
        #expect(NovelBrowserMode.looksLikeCheck(status: 403, headers: [:], body: Data("DDoS-Guard".utf8)))
        #expect(!NovelBrowserMode.looksLikeCheck(status: 200, headers: [:], body: Data("<p>A moment in time</p>".utf8)))
        #expect(!NovelBrowserMode.looksLikeCheck(status: 404, headers: [:], body: page))
    }

    /// Cloudflare's refusal page (error 1020), as served for a host like `books.example.org`: a 403 from a Cloudflare
    /// server titled "Attention Required", but with no check script. No check passes it.
    private static let blockPage = Data("""
    <!DOCTYPE html><html lang="en-US"><head><title>Attention Required! | Cloudflare</title></head>
    <body><div id="cf-wrapper"><div id="cf-error-details" class="cf-error-details-wrapper">
    <h1 data-translate="block_headline">Sorry, you have been blocked</h1>
    <h2>You are unable to access books.example.org</h2>
    <p>Cloudflare Ray ID: 0000000000000000 | Your IP: 192.0.2.1</p></div></div></body></html>
    """.utf8)

    @Test func aBlockPageIsNotACheck() {
        #expect(CloudflareChallenge.isBlockPage(headers: ["server": "cloudflare"], body: Self.blockPage))
        #expect(!NovelBrowserMode.looksLikeCheck(status: 403, headers: ["server": "cloudflare"], body: Self.blockPage))
        #expect(!NovelBrowserMode.isCheckPage(status: 403, headers: ["server": "cloudflare"], body: Self.blockPage))
        // A real check is never a block, with or without the header.
        let check = Data(
            "<html><title>Just a moment...</title><script src=\"/cdn-cgi/challenge-platform/h/b\"></script></html>"
                .utf8
        )
        #expect(!CloudflareChallenge.isBlockPage(headers: [:], body: check))
        #expect(!CloudflareChallenge.isBlockPage(headers: ["cf-mitigated": "challenge"], body: Self.blockPage))
        #expect(NovelBrowserMode.looksLikeCheck(status: 403, headers: ["server": "cloudflare"], body: check))
    }

    /// `contracts/fixtures/novels/cloudflare/check-cases.json`: a check, a hard block or neither, for every classifier
    /// on this side (the manga client's, the browser mode's and the after-check one).
    @Test func cloudflareCheckCases() throws {
        let fixture = try NovelFixtures.json("cloudflare/check-cases.json")
        let url = try #require(URL(string: fixture["url"] as? String ?? ""))
        let cases = try #require(fixture["cases"] as? [[String: Any]])
        #expect(cases.count >= 8)
        for item in cases {
            let name = item["name"] as? String ?? ""
            let status = item["status"] as? Int ?? 0
            let headers = item["headers"] as? [String: String] ?? [:]
            let body = Data((item["body"] as? String ?? "").utf8)
            let expected = item["expected"] as? String ?? ""
            let response = try #require(HTTPURLResponse(
                url: url,
                statusCode: status,
                httpVersion: nil,
                headerFields: headers
            ))
            let challenge = expected == "challenge"
            #expect(CloudflareChallenge.isBlockPage(headers: headers, body: body) == (expected == "blocked"), "\(name)")
            #expect(CloudflareChallenge.isChallenge(response, body: body) == challenge, "\(name)")
            #expect(
                NovelBrowserMode.looksLikeCheck(status: status, headers: headers, body: body) == challenge,
                "\(name)"
            )
            #expect(NovelBrowserMode.isCheckPage(status: status, headers: headers, body: body) == challenge, "\(name)")
        }
    }

    @Test func theRuntimesBlockedKindIsTyped() {
        #expect(NovelRuntimeError(
            kind: "blocked",
            message: "The site refused the request.",
            url: "https://books.example.org/x"
        )
            == .blocked("The site refused the request.", url: "https://books.example.org/x"))
        #expect(NovelRuntimeError(kind: "http", message: "m", url: "https://books.example.org/x") == .http("m"))
    }

    @Test func readsAPageAsCheckOrNot() {
        #expect(NovelBrowserMode.pageIsCheck(title: "Just a moment...", text: ""))
        #expect(NovelBrowserMode.pageIsCheck(title: "novels.example", text: "Checking your browser before accessing"))
        #expect(!NovelBrowserMode.pageIsCheck(title: "A Short Tale", text: "Chapter 1"))
        #expect(NovelBrowserMode.isClearanceCookie("cf_clearance"))
        #expect(NovelBrowserMode.isClearanceCookie("__ddg2_"))
        #expect(!NovelBrowserMode.isClearanceCookie("__cf_bm"))
    }

    @Test func aNewCookieIsOneTheAppDidNotHave() {
        let known = [(name: "a", value: "1")]
        #expect(!NovelBrowserMode.hasNewCookie(browser: [(name: "a", value: "1")], known: known))
        #expect(NovelBrowserMode.hasNewCookie(browser: [(name: "a", value: "2")], known: known))
        #expect(NovelBrowserMode.hasNewCookie(browser: [(name: "b", value: "1")], known: known))
        #expect(!NovelBrowserMode.hasNewCookie(browser: [], known: known))
    }

    @Test func aNonSuccessIsToldApart() {
        #expect(NovelBookFileDownloader.failure(status: 403, isCheckHeader: true, head: Data()) == .challenge)
        #expect(NovelBookFileDownloader.failure(status: 503, isCheckHeader: false, head: Data("Just a moment".utf8))
            == .challenge)
        #expect(NovelBookFileDownloader.failure(status: 404, isCheckHeader: false, head: Data()) == .http(status: 404))
        // A waiting page without any check marker is still a check (desktop `judge_native`).
        let waiting = Data("<!doctype html><title>Please wait</title>".utf8)
        #expect(NovelBookFileDownloader.failure(status: 503, isCheckHeader: false, head: waiting) == .challenge)
        #expect(NovelBookFileDownloader.failure(
            status: 503, isCheckHeader: false, head: Data("busy".utf8), headers: ["Content-Type": "text/html"]
        ) == .challenge)
        #expect(NovelBookFileDownloader.failure(status: 404, isCheckHeader: false, head: waiting) == .http(status: 404))
    }
}

/// Writes a fixed file, as the web view's download would.
private struct FakeDownloader: NovelBrowserDownloading {
    var content: Data
    var result: NovelBrowserDownloadResult
    var refuseHop: URL?
    /// What a page that counts down and then hands over a file gives; nil keeps the protocol's default (no file).
    var pageContent: Data?

    // swiftlint:disable:next function_parameter_count
    func downloadThroughPage(
        _: URLRequest,
        host: String,
        userAgent _: String?,
        destination: URL,
        maxBytes _: Int64,
        timeout _: Duration,
        check _: @escaping @Sendable (URL) async throws -> Void,
        progress _: @escaping @Sendable (NovelBookFileProgress) -> Void
    ) async throws -> NovelBrowserDownloadResult {
        guard let pageContent else { throw NovelBookFileError.webPage(host: host, status: 200) }
        try pageContent.write(to: destination)
        return result
    }

    // swiftlint:disable:next function_parameter_count
    func download(
        _ request: URLRequest,
        host _: String,
        userAgent _: String?,
        destination: URL,
        maxBytes _: Int64,
        check: @escaping @Sendable (URL) async throws -> Void,
        progress _: @escaping @Sendable (NovelBookFileProgress) -> Void
    ) async throws -> NovelBrowserDownloadResult {
        if let refuseHop {
            try await check(refuseHop)
        }
        #expect(request.value(forHTTPHeaderField: "Cookie") == nil)
        try content.write(to: destination)
        return result
    }
}

struct NovelBrowserBookFileTests {
    private func downloader(_ fake: FakeDownloader, directory: URL, on: Bool = true) -> NovelBookFileDownloader {
        let hosts = NovelBrowserHosts()
        hosts.setOn(on, host: "dl.novels.example")
        return NovelBookFileDownloader(
            networkGuard: publicGuard,
            userAgents: nil,
            directory: directory,
            browser: NovelBrowserSupport(
                hosts: hosts,
                fetcher: FakeBrowser([]),
                downloader: fake,
                networkGuard: publicGuard,
                userAgents: nil
            )
        )
    }

    private func directory() -> URL {
        FileManager.default.temporaryDirectory.appendingPathComponent("novel-browser-dl-\(UUID().uuidString)")
    }

    private let file = NovelBookFile(url: "https://dl.novels.example/a.epub", format: "epub")

    @Test func aBrowserHostDownloadsToATemporaryFileAndIsChecked() async throws {
        let epub = try NovelFixtures.data("bookfiles/valid.epub")
        let folder = directory()
        defer { try? FileManager.default.removeItem(at: folder) }
        let result = try NovelBrowserDownloadResult(status: 200, finalURL: #require(URL(string: file.url)))
        let temporary = try await downloader(FakeDownloader(content: epub, result: result), directory: folder)
            .download(file, site: "https://novels.example")
        #expect(try Data(contentsOf: temporary.url) == epub)
        #expect(temporary.format == .epub)
    }

    @Test func aWaitingPageThatLaterHandsOverTheFileIsLoadedInTheWebView() async throws {
        let epub = try NovelFixtures.data("bookfiles/valid.epub")
        let folder = directory()
        defer { try? FileManager.default.removeItem(at: folder) }
        let final = try #require(URL(string: "https://dl.novels.example/files/a.epub?token=1"))
        let fake = FakeDownloader(
            content: Data("<!doctype html><title>Please wait</title>".utf8),
            result: NovelBrowserDownloadResult(status: 200, finalURL: final),
            pageContent: epub
        )
        let book = try await downloader(fake, directory: folder).download(file, site: "https://novels.example")
        #expect(try Data(contentsOf: book.url) == epub)
        #expect(book.format == .epub)
    }

    @Test func fileAnswersAreToldFromPages() {
        #expect(NovelBrowserFileResponse.isFile(
            contentDisposition: "Attachment; filename=\"a.epub\"", canShowMIMEType: true, mimeType: "text/html"
        ))
        #expect(NovelBrowserFileResponse.isFile(contentDisposition: nil, canShowMIMEType: false, mimeType: "x/y"))
        #expect(NovelBrowserFileResponse.isFile(
            contentDisposition: nil, canShowMIMEType: true, mimeType: "application/epub+zip"
        ))
        #expect(!NovelBrowserFileResponse.isFile(contentDisposition: nil, canShowMIMEType: true, mimeType: "text/html"))
    }

    @Test func aWebPageInsteadOfTheBookLeavesNothingBehind() async throws {
        let folder = directory()
        defer { try? FileManager.default.removeItem(at: folder) }
        let result = try NovelBrowserDownloadResult(status: 200, finalURL: #require(URL(string: file.url)))
        await #expect(throws: NovelBookFileError.webPage(host: "dl.novels.example", status: 200)) {
            try await downloader(
                FakeDownloader(content: Data("<html>nope</html>".utf8), result: result),
                directory: folder
            )
            .download(file, site: "")
        }
        #expect(((try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []).isEmpty)
    }

    @Test func aRefusalWithoutACheckPageRetriesThroughTheBrowserDownload() async throws {
        // The native request is a stub 403 without a check page; the web view's download then gets the file.
        let epub = try NovelFixtures.data("bookfiles/valid.epub")
        let folder = directory()
        defer { try? FileManager.default.removeItem(at: folder) }
        StubURLProtocol.register(host: "refuse1.novels.example") { _ in StubURLProtocol.Reply(
            status: 403,
            body: Data("no".utf8)
        ) }
        let hosts = NovelBrowserHosts()
        let result = try NovelBrowserDownloadResult(
            status: 200,
            finalURL: #require(URL(string: "https://refuse1.novels.example/a.epub"))
        )
        let loader = NovelBookFileDownloader(
            networkGuard: publicGuard,
            cookieStorage: StubURLProtocol.cookieStorage(),
            userAgents: nil,
            directory: folder,
            browser: NovelBrowserSupport(
                hosts: hosts,
                fetcher: FakeBrowser([]),
                downloader: FakeDownloader(content: epub, result: result),
                networkGuard: publicGuard,
                userAgents: nil
            ),
            configuration: {
                let configuration = NovelBookFileDownloader.defaultConfiguration()
                configuration.protocolClasses = [StubURLProtocol.self]
                return configuration
            }
        )
        let file = NovelBookFile(url: "https://refuse1.novels.example/a.epub", format: "epub")
        let temporary = try await loader.download(file, site: "")
        #expect(try Data(contentsOf: temporary.url) == epub)
        #expect(temporary.format == .epub)
        #expect(!hosts.isOn("refuse1.novels.example"))
        #expect(NovelBookFileDownloader.refusesTheApp(401) && !NovelBookFileDownloader.refusesTheApp(404))
    }

    @Test func aCheckPageIsAChallengeAndAFinalPrivateAddressIsRefused() async throws {
        let folder = directory()
        defer { try? FileManager.default.removeItem(at: folder) }
        let shown = try NovelBrowserDownloadResult(
            status: 403,
            finalURL: #require(URL(string: file.url)),
            isCheckHeader: true
        )
        await #expect(throws: NovelBookFileError.challenge) {
            try await downloader(FakeDownloader(content: Data("x".utf8), result: shown), directory: folder)
                .download(file, site: "")
        }
        let inside = try NovelBrowserDownloadResult(
            status: 200,
            finalURL: #require(URL(string: "http://private.example/x"))
        )
        await #expect(throws: NovelBookFileError.self) {
            try await downloader(FakeDownloader(content: Data("x".utf8), result: inside), directory: folder)
                .download(file, site: "")
        }
        await #expect(throws: NovelBookFileError.self) {
            try await downloader(
                FakeDownloader(
                    content: Data("x".utf8),
                    result: shown,
                    refuseHop: URL(string: "http://private.example/")
                ),
                directory: folder
            ).download(file, site: "")
        }
        #expect(((try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []).isEmpty)
    }
}

@Suite("Waiting for a book file behind a page")
struct NovelFileWaitTests {
    @Test("a finished plain page that stays the same gives up after the still limit, not before")
    func plainPageGivesUp() {
        let start = ContinuousClock.now
        var wait = NovelFileWait(start: start)
        let r33435 = wait.shouldGiveUp(text: "Download soon", finished: true, now: start)
        #expect(!r33435)
        let r69053 = wait.shouldGiveUp(text: "Download soon", finished: true, now: start + .seconds(14))
        #expect(!r69053)
        let r61396 = wait.shouldGiveUp(text: "Download soon", finished: true, now: start + .seconds(15))
        #expect(r61396)
    }

    @Test("a countdown that changes keeps waiting")
    func countdownKeepsWaiting() {
        let start = ContinuousClock.now
        var wait = NovelFileWait(start: start)
        for second in 0 ..< 40 {
            let r65647 = wait.shouldGiveUp(text: "Wait \(40 - second)", finished: true, now: start + .seconds(second))
            #expect(!r65647)
        }
    }

    @Test("a page still loading, or showing check wording, does not give up")
    func checkOrLoading() {
        let start = ContinuousClock.now
        var loading = NovelFileWait(start: start)
        let r60101 = loading.shouldGiveUp(text: "x", finished: false, now: start)
        #expect(!r60101)
        let r72658 = loading.shouldGiveUp(text: "x", finished: false, now: start + .seconds(30))
        #expect(!r72658)
        var check = NovelFileWait(start: start)
        let text = "Checking your browser before accessing"
        let r73812 = check.shouldGiveUp(text: text, finished: true, now: start)
        #expect(!r73812)
        let r822 = check.shouldGiveUp(text: text, finished: true, now: start + .seconds(30))
        #expect(!r822)
    }
}

struct NovelBookPageCutoffTests {
    private func response(_ status: Int, type: String) -> HTTPURLResponse {
        HTTPURLResponse(
            url: URL(string: "https://files.example/get/book")!, statusCode: status, httpVersion: "HTTP/1.1",
            headerFields: ["Content-Type": type]
        )!
    }

    @Test func aWaitingPageIsCutOffOnItsHeaders() {
        let page = response(200, type: "text/html; charset=utf-8")
        #expect(DownloadSession.isWebPage(page))
        #expect(DownloadSession.pageFailure(page) == .webPage(host: "files.example", status: 200))
    }

    @Test func aCheckPageIsAChallenge() {
        #expect(DownloadSession.pageFailure(response(503, type: "text/html")) == .challenge)
        #expect(DownloadSession.pageFailure(response(404, type: "text/html")) == .http(status: 404))
    }

    @Test func aBookIsNotAPage() {
        #expect(!DownloadSession.isWebPage(response(200, type: "application/epub+zip")))
        #expect(!DownloadSession.isWebPage(response(302, type: "text/html")))
    }
}
