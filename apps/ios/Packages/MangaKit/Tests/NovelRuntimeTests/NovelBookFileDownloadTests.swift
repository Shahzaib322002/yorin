import Foundation
import NovelCore
import SourceRuntime
import Testing
import TestSupport
@testable import NovelRuntime

private let publicGuard = NetworkGuard { _ in ["93.184.216.34"] }

private func makeDirectory() -> URL {
    FileManager.default.temporaryDirectory.appendingPathComponent("novel-bookfile-tests-\(UUID().uuidString)")
}

private func downloader(
    directory: URL,
    cookies: HTTPCookieStorage = StubURLProtocol.cookieStorage(),
    maxBytes: Int64 = NovelBookFileDownloader.maxBytes
) -> NovelBookFileDownloader {
    NovelBookFileDownloader(
        networkGuard: publicGuard,
        cookieStorage: cookies,
        userAgents: nil,
        directory: directory,
        maxBytes: maxBytes,
        configuration: {
            let configuration = NovelBookFileDownloader.defaultConfiguration()
            configuration.protocolClasses = [StubURLProtocol.self]
            return configuration
        }
    )
}

private func leftovers(_ directory: URL) -> [String] {
    (try? FileManager.default.contentsOfDirectory(atPath: directory.path)) ?? []
}

struct NovelBookFileDownloadTests {
    @Test func downloadsAndChecksTheSignature() async throws {
        let epub = try NovelFixtures.data("bookfiles/valid.epub")
        let cookies = StubURLProtocol.cookieStorage()
        for host in ["dl1.novels.example", "files1.example.org"] {
            let cookie = try #require(HTTPCookie(properties: [
                .domain: ".novels.example", .path: "/", .name: "cf_clearance", .value: "ok",
                .originURL: "https://\(host)",
            ]))
            cookies.setCookie(cookie)
        }
        StubURLProtocol.register(host: "dl1.novels.example") { _ in StubURLProtocol.Reply(body: epub) }
        StubURLProtocol.register(host: "files1.example.org") { _ in StubURLProtocol.Reply(body: epub) }
        let directory = makeDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let loader = downloader(directory: directory, cookies: cookies)

        let own = NovelBookFile(
            url: "https://dl1.novels.example/a.epub",
            format: "epub",
            headers: ["x-token": "t-1"]
        )
        let file = try await loader.download(own, site: "https://novels.example")
        #expect(try Data(contentsOf: file.url) == epub)
        #expect(file.format == .epub)
        let sent = try #require(StubURLProtocol.requests(to: "dl1.novels.example").first)
        #expect(sent.value(forHTTPHeaderField: "Referer") == "https://novels.example/")
        #expect(sent.value(forHTTPHeaderField: "x-token") == "t-1")
        #expect(sent.value(forHTTPHeaderField: "Cookie")?.contains("cf_clearance=ok") == true)
        #expect(sent.value(forHTTPHeaderField: "User-Agent") == HTTPClient.defaultUserAgent)

        // Another host never gets the site's cookies, and the entry's own Referer stays.
        let other = NovelBookFile(
            url: "https://files1.example.org/a.epub",
            format: "epub",
            headers: ["referer": "https://elsewhere.example/"]
        )
        _ = try await loader.download(other, site: "https://novels.example")
        let foreign = try #require(StubURLProtocol.requests(to: "files1.example.org").first)
        #expect(foreign.value(forHTTPHeaderField: "Cookie") == nil)
        #expect(foreign.value(forHTTPHeaderField: "Referer") == "https://elsewhere.example/")
    }

    @Test func theRefererFollowsTheEffectiveSiteOfTheResolvedFile() async throws {
        let epub = try NovelFixtures.data("bookfiles/valid.epub")
        StubURLProtocol.register(host: "site1.example.org") { _ in StubURLProtocol.Reply(body: epub) }
        let directory = makeDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let candidate = NovelBookFile(url: "/get/1", format: "epub")
        _ = try await downloader(directory: directory).download(
            candidate,
            site: "https://placeholder.invalid",
            resolve: { _ in NovelBookFile(url: "https://site1.example.org/get/1", format: "epub") },
            effectiveSite: { file in
                NovelEffectiveSite.site(declared: "https://placeholder.invalid", known: [file.url], usedHosts: [])
            }
        )
        let sent = try #require(StubURLProtocol.requests(to: "site1.example.org").first)
        #expect(sent.value(forHTTPHeaderField: "Referer") == "https://site1.example.org/")
    }

    @Test func refusesLocalAddressesOnTheUrl() async throws {
        let directory = makeDirectory()
        let loader = downloader(directory: directory)
        for url in [
            "http://127.0.0.1/a.epub",
            "https://192.168.1.2/a.epub",
            "http://foo.local/a.epub",
            "ftp://files.example.org/a.epub",
        ] {
            await #expect(throws: NovelBookFileError.self, "\(url)") {
                try await loader.download(NovelBookFile(url: url, format: "epub"), site: "https://novels.example")
            }
        }
        #expect(leftovers(directory).isEmpty)
    }

    @Test func refusesARedirectHopToTheLocalNetwork() async throws {
        StubURLProtocol.register(host: "hop1.example.org") { _ in
            StubURLProtocol.Reply(status: 302, headers: ["Location": "http://192.168.1.2/secret.epub"])
        }
        let directory = makeDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        await #expect(throws: NovelBookFileError.self) {
            try await downloader(directory: directory).download(
                NovelBookFile(url: "https://hop1.example.org/a.epub", format: "epub"),
                site: "https://novels.example"
            )
        }
        #expect(leftovers(directory).isEmpty)
    }

    @Test func stopsAfterFiveRedirects() async throws {
        StubURLProtocol.register(host: "loop1.example.org") { request in
            let next = (Int(request.url?.lastPathComponent ?? "0") ?? 0) + 1
            return StubURLProtocol.Reply(status: 302, headers: ["Location": "https://loop1.example.org/\(next)"])
        }
        let directory = makeDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        await #expect(throws: NovelBookFileError.refused("too many redirects")) {
            try await downloader(directory: directory).download(
                NovelBookFile(url: "https://loop1.example.org/0", format: "epub"),
                site: "https://novels.example"
            )
        }
        #expect(StubURLProtocol.requests(to: "loop1.example.org").count == 6)
        #expect(leftovers(directory).isEmpty)
    }

    @Test func dropsAuthorizationOnAnotherOrigin() async throws {
        let epub = try NovelFixtures.data("bookfiles/valid.epub")
        StubURLProtocol.register(host: "auth1.example.org") { request in
            request.url?.path == "/same"
                ? StubURLProtocol.Reply(body: epub)
                : StubURLProtocol.Reply(status: 302, headers: ["Location": "https://auth1.example.org/same"])
        }
        StubURLProtocol.register(host: "auth2.example.org") { _ in
            StubURLProtocol.Reply(status: 302, headers: ["Location": "https://auth1.example.org/same"])
        }
        let directory = makeDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let loader = downloader(directory: directory)
        let headers = ["authorization": "Bearer abc"]
        // Same origin keeps it; a hop that crossed origins drops it.
        _ = try await loader.download(
            NovelBookFile(url: "https://auth1.example.org/start", format: "epub", headers: headers),
            site: "https://novels.example"
        )
        _ = try await loader.download(
            NovelBookFile(url: "https://auth2.example.org/start", format: "epub", headers: headers),
            site: "https://novels.example"
        )
        let landed = StubURLProtocol.requests(to: "auth1.example.org")
        #expect(landed.count == 3)
        #expect(landed[1].value(forHTTPHeaderField: "Authorization") == "Bearer abc")
        #expect(landed[2].value(forHTTPHeaderField: "Authorization") == nil)
    }

    @Test func rejectsTooLargeNonFilesAndErrors() async throws {
        StubURLProtocol.register(host: "big1.example.org") { _ in
            StubURLProtocol.Reply(headers: ["Content-Length": "5000"], body: Data(repeating: 0x50, count: 5000))
        }
        StubURLProtocol.register(host: "html1.example.org") { _ in
            StubURLProtocol.Reply(body: Data("<html>Not found, sorry</html>".utf8))
        }
        StubURLProtocol.register(host: "gone1.example.org") { _ in StubURLProtocol.Reply(status: 404) }
        StubURLProtocol.register(host: "check1.example.org") { _ in
            StubURLProtocol.Reply(status: 403, body: Data("<title>Just a moment...</title>".utf8))
        }
        let directory = makeDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let site = "https://novels.example"
        await #expect(throws: NovelBookFileError.tooLarge) {
            try await downloader(directory: directory, maxBytes: 1000).download(
                NovelBookFile(url: "https://big1.example.org/a.epub", format: "epub"), site: site
            )
        }
        await #expect(throws: NovelBookFileError.webPage(host: "html1.example.org", status: 200)) {
            try await downloader(directory: directory).download(
                NovelBookFile(url: "https://html1.example.org/a.epub", format: "epub"), site: site
            )
        }
        await #expect(throws: NovelBookFileError.http(status: 404)) {
            try await downloader(directory: directory).download(
                NovelBookFile(url: "https://gone1.example.org/a.pdf", format: "pdf"), site: site
            )
        }
        await #expect(throws: NovelBookFileError.challenge) {
            try await downloader(directory: directory).download(
                NovelBookFile(url: "https://check1.example.org/a.pdf", format: "pdf"), site: site
            )
        }
        #expect(leftovers(directory).isEmpty)
    }

    @Test func cancelLeavesNothingBehind() async throws {
        StubURLProtocol.register(host: "slow1.example.org") { _ in
            Thread.sleep(forTimeInterval: 1)
            return StubURLProtocol.Reply(body: Data(repeating: 1, count: 10))
        }
        let directory = makeDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let loader = downloader(directory: directory)
        let task = Task {
            try await loader.download(
                NovelBookFile(url: "https://slow1.example.org/a.pdf", format: "pdf"),
                site: "https://novels.example"
            )
        }
        try await Task.sleep(for: .milliseconds(200))
        task.cancel()
        await #expect(throws: NovelBookFileError.cancelled) { try await task.value }
        #expect(leftovers(directory).isEmpty)
    }

    @Test func staleFilesAreRemoved() throws {
        let directory = makeDirectory()
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try Data([1]).write(to: directory.appendingPathComponent("old.part"))
        NovelBookFileDownloader.removeStaleFiles(in: directory)
        #expect(leftovers(directory).isEmpty)
    }
}

private let localURLs = [
    "http://127.0.0.1/x",
    "https://192.168.1.2/x",
    "http://foo.local/x",
    "http://[::1]/x",
    "http://100.64.0.1/x",
    "http://[::ffff:10.0.0.1]/x",
    "file:///etc/hosts",
]

struct NovelPluginNetworkGuardTests {
    private func transport() -> HTTPClientNovelTransport {
        HTTPClientNovelTransport(client: HTTPClient(
            session: StubURLProtocol.session(),
            cookieStorage: StubURLProtocol.cookieStorage(),
            networkGuard: publicGuard
        ))
    }

    @Test(arguments: localURLs)
    func aPluginRequestToTheLocalNetworkIsRefused(_ url: String) async {
        await #expect(throws: NetworkGuard.Refused.self, "\(url)") {
            try await transport().send(NovelHTTPRequest(url: url))
        }
    }

    @Test func aRedirectHopToTheLocalNetworkIsRefused() async {
        StubURLProtocol.register(host: "plug1.example.org") { _ in
            StubURLProtocol.Reply(status: 302, redirect: URL(string: "http://127.0.0.1:8080/admin"))
        }
        await #expect(throws: NetworkGuard.Refused.self) {
            try await transport().send(NovelHTTPRequest(url: "https://plug1.example.org/novel"))
        }
    }

    @Test func aPublicRequestStillWorks() async throws {
        StubURLProtocol.register(host: "plug2.example.org") { _ in StubURLProtocol.Reply(body: Data("ok".utf8)) }
        let response = try await transport().send(NovelHTTPRequest(url: "https://plug2.example.org/novel"))
        #expect(response.status == 200)
    }
}

/// Everything one fake server saw, in order.
private final class ServerLog: @unchecked Sendable {
    struct Seen {
        var url: String
        var headers: [String: String]
    }

    private let lock = NSLock()
    private var seen: [Seen] = []
    private var responses: [[String: Any]] = []

    func begin(_ responses: [[String: Any]]) {
        lock.withLock {
            self.responses = responses
            seen = []
        }
    }

    var requests: [Seen] {
        lock.withLock { seen }
    }

    func answer(_ request: URLRequest) -> StubURLProtocol.Reply {
        let url = request.url?.absoluteString ?? ""
        let headers = request.allHTTPHeaderFields ?? [:]
        let match = lock.withLock { () -> [String: Any]? in
            seen.append(Seen(url: url, headers: headers))
            return responses.first { $0["url"] as? String == url }
        }
        guard let match else { return StubURLProtocol.Reply(status: 599) }
        let replyHeaders = match["headers"] as? [String: String] ?? [:]
        var body = Data((match["body"] as? String ?? "").utf8)
        if let file = match["bodyFile"] as? String, let data = try? NovelFixtures.data("bookfiles/\(file)") {
            body = data
        }
        let status = match["status"] as? Int ?? 200
        return StubURLProtocol.Reply(status: status, headers: replyHeaders, body: body)
    }
}

struct NovelBookFileDownloadCasesTests {
    @Test func replaysTheDownloadCases() async throws {
        let fixture = try NovelFixtures.json("bookfiles/download-cases.json")
        let cases = try #require(fixture["cases"] as? [[String: Any]])
        #expect(!cases.isEmpty)
        let log = ServerLog()
        for host in ["example.test", "files.example.test"] {
            StubURLProtocol.register(host: host) { log.answer($0) }
        }
        let directory = makeDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let loader = downloader(directory: directory)

        for item in cases {
            let name = item["name"] as? String ?? ""
            log.begin(item["responses"] as? [[String: Any]] ?? [])
            let file = NovelBookFile(
                url: item["start"] as? String ?? "",
                format: item["hint"] as? String,
                headers: item["headers"] as? [String: String]
            )
            let expected = item["expected"] as? String ?? ""
            do {
                let book = try await loader.download(file, site: "https://example.test")
                #expect(book.format.rawValue == expected, "\(name)")
            } catch let error as NovelBookFileError {
                #expect(expected == "reject:\(Self.reason(error))", "\(name): \(error)")
                if case let .webPage(host, status) = error, let final = item["final"] as? [String: Any] {
                    #expect(host == final["host"] as? String && status == final["status"] as? Int, "\(name)")
                }
            }
            let wanted = item["requests"] as? [[String: Any]] ?? []
            let sent = log.requests
            #expect(sent.map(\.url) == wanted.compactMap { $0["url"] as? String }, "\(name): requests")
            for (want, got) in zip(wanted, sent) {
                for (header, value) in want["headers"] as? [String: Any] ?? [:] {
                    let actual = got.headers.first { $0.key.lowercased() == header }?.value
                    #expect(actual == value as? String, "\(name): \(header)")
                }
            }
            if expected.hasPrefix("reject:") {
                #expect(leftovers(directory).isEmpty, "\(name): nothing is left behind")
            }
            try? FileManager.default.removeItem(at: directory)
        }
    }

    /// The contract's reason name of a refusal.
    private static func reason(_ error: NovelBookFileError) -> String {
        switch error {
        case .webPage: "html"
        case .challenge: "challenge"
        case .http: "http"
        case let .refused(text) where text.contains("too many redirects"): "too-many-redirects"
        case let .refused(text) where text.contains("only http"): "bad-scheme"
        case .refused: "private-address"
        case .tooLarge: "too-large"
        case .archive: "archive"
        case .unknownFormat: "unknown"
        case .cancelled, .storage: "other"
        }
    }

    @Test func resolveRunsFirstEveryTimeAndAChallengeIsThrown() async throws {
        let epub = try NovelFixtures.data("bookfiles/valid.epub")
        StubURLProtocol.register(host: "resolve1.example.org") { request in
            request.url?.query?.contains("token=two") == true || request.url?.query?.contains("token=one") == true
                ? StubURLProtocol.Reply(body: epub) : StubURLProtocol.Reply(status: 404)
        }
        let directory = makeDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let loader = downloader(directory: directory)
        let counter = Counter()
        let candidate = NovelBookFile(url: "https://resolve1.example.org/book/1", format: "pdf")
        let resolve: @Sendable (NovelBookFile) async throws -> NovelBookFile = { file in
            var next = file
            next.url = "https://resolve1.example.org/get?token=\(counter.next() == 1 ? "one" : "two")"
            return next
        }
        let first = try await loader.download(candidate, site: "", resolve: resolve)
        let second = try await loader.download(candidate, site: "", resolve: resolve)
        #expect(first.format == .epub && second.format == .epub, "the content wins over the hint")
        #expect(StubURLProtocol.requests(to: "resolve1.example.org").compactMap(\.url?.query) == [
            "token=one",
            "token=two",
        ])

        // A browser check while resolving goes to the normal check flow; the listed candidate is not downloaded.
        let direct = NovelBookFile(url: "https://resolve1.example.org/get?token=one")
        let before = StubURLProtocol.requests(to: "resolve1.example.org").count
        await #expect(throws: NovelRuntimeError.challenge("check", url: "https://novels.example/check")) {
            try await loader.download(direct, site: "") { _ in
                throw NovelRuntimeError.challenge("check", url: "https://novels.example/check")
            }
        }
        #expect(StubURLProtocol.requests(to: "resolve1.example.org").count == before)
        // Any other error stops the download.
        await #expect(throws: NovelRuntimeError.plugin("This source does not resolve book files.")) {
            try await loader.download(direct, site: "") { _ in
                throw NovelRuntimeError.plugin("This source does not resolve book files.")
            }
        }
    }
}

private final class Counter: @unchecked Sendable {
    private let lock = NSLock()
    private var value = 0

    func next() -> Int {
        lock.withLock {
            value += 1
            return value
        }
    }
}
