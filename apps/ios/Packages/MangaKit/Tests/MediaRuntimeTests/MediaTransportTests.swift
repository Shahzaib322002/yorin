import Foundation
import SourceRuntime
import Testing
import TestSupport
@testable import MediaRuntime

struct MediaNetworkGuardTests {
    private let publicGuard = MediaNetworkGuard { _ in ["93.184.216.34"] }

    @Test(arguments: [
        "http://127.0.0.1/", "http://10.1.2.3/x", "http://172.20.0.1/", "http://192.168.1.1/",
        "http://169.254.169.254/",
        "http://100.64.0.1/", "http://0.0.0.0/", "http://[::1]/", "http://[fe80::1]/", "http://[fd00::1]/",
        "http://[::ffff:127.0.0.1]/", "http://localhost:8080/", "http://printer.local/", "http://box.lan/",
        "ftp://media.test/", "file:///etc/hosts",
    ])
    func refusesLocalTargets(_ text: String) async throws {
        let url = try #require(URL(string: text))
        await #expect(throws: MediaNetworkGuard.Refused.self) { try await publicGuard.check(url) }
    }

    @Test func checksResolvedAddresses() async throws {
        let rebinding = MediaNetworkGuard { _ in ["93.184.216.34", "192.168.0.10"] }
        await #expect(throws: MediaNetworkGuard.Refused.self) {
            try await rebinding.check(#require(URL(string: "https://evil.test/")))
        }
        try await publicGuard.check(#require(URL(string: "https://example.com/search")))
        try await publicGuard.check(#require(URL(string: "https://8.8.8.8/")))
    }

    @Test func classifiesAddresses() {
        for blocked in ["127.0.0.1", "::", "::1", "fc00::1", "fe80::1%en0", "ff02::1", "224.0.0.1", "::ffff:10.0.0.1"] {
            #expect(MediaNetworkGuard.isBlockedAddress(blocked), "\(blocked)")
        }
        for open in ["8.8.8.8", "172.32.0.1", "100.128.0.1", "2606:4700::1111", "::ffff:8.8.8.8"] {
            #expect(!MediaNetworkGuard.isBlockedAddress(open), "\(open)")
        }
    }
}

struct URLSessionMediaTransportTests {
    private func transport(
        cookies: HTTPCookieStorage = StubURLProtocol.cookieStorage(),
        userAgents: WebViewUserAgents? = nil,
        maxBodyBytes: Int = URLSessionMediaTransport.maxBodyBytes
    ) -> URLSessionMediaTransport {
        URLSessionMediaTransport(
            session: StubURLProtocol.session(),
            cookieStorage: cookies,
            networkGuard: MediaNetworkGuard { _ in ["93.184.216.34"] },
            userAgents: userAgents,
            maxBodyBytes: maxBodyBytes
        )
    }

    @Test func responsesCarryLowercaseHeadersAndSetCookies() async throws {
        StubURLProtocol.register(host: "cookies.media.test") { _ in
            .init(status: 404, headers: [
                "Content-Type": "text/plain",
                "X-Custom": "yes",
                "Set-Cookie": "a=1; Path=/, b=2; Path=/; Expires=Thu, 01 Jan 2099 00:00:00 GMT",
            ], body: Data("missing".utf8))
        }
        let cookies = StubURLProtocol.cookieStorage()
        let client = transport(cookies: cookies)
        let first = try await client.send(MediaHTTPRequest(url: "https://cookies.media.test/a"))
        #expect(first.status == 404)
        #expect(first.headers["x-custom"] == "yes")
        #expect(first.headers["content-type"] == "text/plain")
        #expect(first.headers["set-cookie"] == nil)
        #expect(first.setCookie == ["a=1; Path=/", "b=2; Path=/; Expires=Thu, 01 Jan 2099 00:00:00 GMT"])
        _ = try await client.send(MediaHTTPRequest(url: "https://cookies.media.test/b"))
        let sent = try #require(StubURLProtocol.requests(to: "cookies.media.test").last)
        let cookieHeader = sent.value(forHTTPHeaderField: "Cookie") ?? ""
        #expect(cookieHeader.contains("a=1") && cookieHeader.contains("b=2"))
    }

    @Test func userAgentDefaultsAndWebViewOverride() async throws {
        StubURLProtocol.register(host: "ua.media.test") { _ in .init() }
        StubURLProtocol.register(host: "ua2.media.test") { _ in .init() }
        let agents = WebViewUserAgents()
        agents.set("WebView UA", forHost: "ua2.media.test")
        let client = transport(userAgents: agents)
        _ = try await client.send(MediaHTTPRequest(url: "https://ua.media.test/"))
        _ = try await client.send(MediaHTTPRequest(url: "https://ua.media.test/", headers: ["user-agent": "Source UA"]))
        _ = try await client.send(MediaHTTPRequest(
            url: "https://ua2.media.test/",
            headers: ["User-Agent": "Source UA"]
        ))
        let plain = StubURLProtocol.requests(to: "ua.media.test")
        #expect(plain.first?.value(forHTTPHeaderField: "User-Agent") == HTTPClient.defaultUserAgent)
        #expect(plain.last?.value(forHTTPHeaderField: "User-Agent") == "Source UA")
        #expect(StubURLProtocol.requests(to: "ua2.media.test").first?
            .value(forHTTPHeaderField: "User-Agent") == "WebView UA")
    }

    @Test func refusesPrivateTargetsWithoutSending() async throws {
        await #expect(throws: MediaNetworkGuard.Refused.self) {
            _ = try await transport().send(MediaHTTPRequest(url: "http://192.168.1.1/admin"))
        }
    }

    @Test func capsTheBody() async throws {
        StubURLProtocol.register(host: "big.media.test") { _ in .init(body: Data(repeating: 1, count: 64)) }
        await #expect(throws: MediaTransportError.self) {
            _ = try await transport(maxBodyBytes: 16).send(MediaHTTPRequest(url: "https://big.media.test/"))
        }
    }

    // `followRedirects: false` is not covered here: StubURLProtocol never finishes a redirect the
    // delegate declines (the real loader returns the 3xx), so only followed hops are tested.
    @Test func followedRedirectsAreGuarded() async throws {
        StubURLProtocol.register(host: "redirect.media.test") { request in
            switch request.url?.path {
            case "/start": .init(status: 302, redirect: URL(string: "https://redirect.media.test/end")!)
            case "/inside": .init(status: 302, redirect: URL(string: "http://10.0.0.1/admin")!)
            default: .init(body: Data("landed".utf8))
            }
        }
        let client = transport()
        let followed = try await client.send(MediaHTTPRequest(url: "https://redirect.media.test/start"))
        #expect(followed.status == 200)
        #expect(followed.url == "https://redirect.media.test/end")
        await #expect(throws: (any Error).self) {
            _ = try await MediaJSContext.withTimeout(ms: 500) {
                try await client.send(MediaHTTPRequest(url: "https://redirect.media.test/inside"))
            }
        }
        #expect(!StubURLProtocol.requests(to: "10.0.0.1").contains { _ in true })
    }
}
