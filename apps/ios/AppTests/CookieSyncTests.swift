import Foundation
import Testing
import WebKit
@testable import Tachiyomi

/// The hand-off of a Cloudflare-style cookie (`HttpOnly; Secure; SameSite=None; Partitioned`)
/// from WebKit to the sources' `HTTPCookieStorage`, with the cookie WebKit really hands out.
@MainActor
@Suite(.serialized)
struct CookieSyncTests {
    /// Loads a page that sets the cookie and returns WebKit's copy of it.
    func webKitCookie() async throws -> HTTPCookie {
        let server = try LocalHTTPServer { _ in
            .init(
                headers: [
                    "Content-Type": "text/html",
                    "Set-Cookie": "cf_clearance=sync1; Path=/; Max-Age=3600; HttpOnly; Secure; SameSite=None; "
                        + "Partitioned",
                ],
                body: Data("<html><body>ok</body></html>".utf8)
            )
        }
        try await server.start()
        defer { server.stop() }
        let store = WKWebsiteDataStore.nonPersistent()
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = store
        let webView = WKWebView(frame: .zero, configuration: configuration)
        let loaded = LoadWaiter()
        webView.navigationDelegate = loaded
        webView.load(URLRequest(url: server.url("/")))
        await loaded.wait()
        let cookies = await store.httpCookieStore.allCookies()
        return try #require(cookies.first { $0.name == "cf_clearance" })
    }

    func clean(_ storage: HTTPCookieStorage) {
        for cookie in storage.cookies ?? [] where cookie.domain == "localhost" {
            storage.deleteCookie(cookie)
        }
    }

    /// The cause of "WebView had: cf_clearance" with no clearance sent: WebKit's cookie carries a
    /// storage partition, and a copy that keeps it is stored but never handed out for the site,
    /// and hides a plain copy set after it.
    @Test func aPartitionedCopyIsNeverSentAndCopyRepairsIt() async throws {
        let cookie = try await webKitCookie()
        #expect(CookieSync.isPartitioned(cookie))
        let storage = HTTPCookieStorage.shared
        clean(storage)
        defer { clean(storage) }
        let site = try #require(URL(string: "https://localhost/"))

        storage.setCookie(cookie)
        #expect(storage.cookies?.contains { $0.name == "cf_clearance" } == true)
        #expect(storage.cookies(for: site)?.contains { $0.name == "cf_clearance" } != true)
        #expect(CookieSync.missing([cookie], in: storage) == ["cf_clearance"])

        let domains = CookieSync.copy([cookie], into: storage)
        #expect(domains == ["localhost"])
        #expect(CookieSync.missing([cookie], in: storage).isEmpty)
        #expect(storage.cookies?.contains(where: CookieSync.isPartitioned) != true)
        #expect(storage.cookies(for: site)?.first { $0.name == "cf_clearance" }?.value == "sync1")
    }
}

@MainActor
private final class LoadWaiter: NSObject, WKNavigationDelegate {
    private var continuation: CheckedContinuation<Void, Never>?
    private var done = false

    func wait() async {
        if done {
            return
        }
        await withCheckedContinuation { continuation = $0 }
    }

    private func finish() {
        done = true
        continuation?.resume()
        continuation = nil
    }

    func webView(_: WKWebView, didFinish _: WKNavigation!) {
        finish()
    }

    func webView(_: WKWebView, didFailProvisionalNavigation _: WKNavigation!, withError _: Error) {
        finish()
    }
}
