import Foundation
import NovelCore
import NovelRuntime
import Testing
import WebKit
@testable import Tachiyomi

/// Needs the local waiting-page server (`NOVEL_WAIT_SERVER`, default http://127.0.0.1:8765); skipped without it.
@MainActor
struct NovelPageDownloadTests {
    @Test func aWaitingPageThatSetsACookieAndRedirectsToAnAttachmentIsDownloadedByTheWebView() async throws {
        let configured = ProcessInfo.processInfo.environment["NOVEL_WAIT_SERVER"]
        let base = configured ?? "http://127.0.0.1:8765"
        let url = try #require(URL(string: base + "/get/book"))
        guard await (try? URLSession.shared.data(from: url)) != nil else {
            #expect(configured == nil, "NOVEL_WAIT_SERVER is set but the server is not answering")
            return
        }
        let destination = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).part")
        defer { try? FileManager.default.removeItem(at: destination) }
        let result = try await WebViewNovelBrowser.shared.downloadThroughPage(
            URLRequest(url: url),
            host: "127.0.0.1",
            userAgent: nil,
            destination: destination,
            maxBytes: 10_000_000,
            timeout: .seconds(30),
            check: { _ in },
            progress: { _ in }
        )
        #expect(result.finalURL.path == "/files/book.epub")
        #expect(result.status == 200)
        #expect(BookFileDetector.detect(fileAt: destination) == .success(.epub))
    }

    /// The waiting page is only watched: the web view finds the file's address, the cookie and the User-Agent, and
    /// the bytes then come through the native session (the server logs a complete answer with no `Sec-Fetch-Mode`,
    /// which only the web view sends) with the grant's cookie, the site's Referer and the web view's User-Agent.
    @Test func aWaitingPageIsWatchedAndTheBookComesThroughTheNativeSessionWithTheGrant() async throws {
        try await runNative(path: "/get/book", minimumWait: 2)
    }

    @Test func aTenSecondCountdownIsWaitedOutWithAWaitingStateThenDownloadedNatively() async throws {
        try await runNative(path: "/get/slow", minimumWait: 8)
    }

    @Test func aWaitingPageThatKeepsItsConnectionOpenDoesNotHoldTheDownload() async throws {
        try await runNative(path: "/get/hold", minimumWait: 2)
    }

    /// The waiting page only counts down after a visit to the site (a session cookie from the front page): the web
    /// view opens the front page first, as Android's does.
    @Test func aSiteThatNeedsAVisitFirstStillHandsOverTheFile() async throws {
        let store = WKWebsiteDataStore.default()
        let records = await store.dataRecords(ofTypes: [WKWebsiteDataTypeCookies])
        await store.removeData(ofTypes: [WKWebsiteDataTypeCookies], for: records.filter { $0.displayName.contains("127.0.0.1") })
        for cookie in await store.httpCookieStore.allCookies() where cookie.domain.contains("127.0.0.1") {
            await store.httpCookieStore.deleteCookie(cookie)
        }
        try await runNative(path: "/get/needpark", minimumWait: 2)
    }

    @Test func theFrontPageIsTheAddressWithOnlyItsOrigin() {
        #expect(NovelPageDownloadJob.frontPage(of: URL(string: "https://a.example:8443/get/x?id=1#f"))?.absoluteString == "https://a.example:8443/")
        #expect(NovelPageDownloadJob.frontPage(of: URL(string: "https://a.example/")) == nil)
        #expect(NovelPageDownloadJob.frontPage(of: URL(string: "https://a.example/?go=1"))?.absoluteString == "https://a.example/")
    }

    @Test func aFileHandedOverInAHiddenFrameIsFound() async throws {
        try await runNative(path: "/get/iframe", minimumWait: 2)
    }

    @Test func aFileOpenedInANewWindowIsFound() async throws {
        try await runNative(path: "/get/popup", minimumWait: 2)
    }

    @Test func theGrantFinderReturnsTheFilesAddressCookieAndUserAgentWithoutDownloading() async throws {
        guard let base = await reachableServer() else { return }
        let url = try #require(URL(string: base + "/get/book"))
        let grant = try await WebViewNovelBrowser.shared.findGrant(
            URLRequest(url: url), host: "127.0.0.1", userAgent: "YorinGrantTest/1", timeout: .seconds(30),
            check: { _ in }, progress: { _ in }
        )
        let found = try #require(grant)
        #expect(found.url.path == "/files/book.epub")
        #expect(found.cookieHeader?.contains("grant=ok") == true)
        #expect(found.userAgent == "YorinGrantTest/1")
    }

    @Test func aPageThatNeverHandsOverAFileEndsWithAWebPageErrorNotAHang() async throws {
        guard let base = await reachableServer() else { return }
        let url = try #require(URL(string: base + "/nothing"))
        await #expect(throws: NovelBookFileError.self) {
            _ = try await WebViewNovelBrowser.shared.findGrant(
                URLRequest(url: url), host: "127.0.0.1", userAgent: nil, timeout: .seconds(4),
                check: { _ in }, progress: { _ in }
            )
        }
    }

    // MARK: Helpers

    private func reachableServer() async -> String? {
        let configured = ProcessInfo.processInfo.environment["NOVEL_WAIT_SERVER"]
        let base = configured ?? "http://127.0.0.1:8765"
        guard let url = URL(string: base + "/log"), await (try? URLSession.shared.data(from: url)) != nil else {
            #expect(configured == nil, "NOVEL_WAIT_SERVER is set but the server is not answering")
            return nil
        }
        return base
    }

    private struct Sent: Decodable {
        var path: String
        var bytes: Int
        var cookie: String?
        var ua: String?
        var referer: String?
        var secFetchMode: String?
    }

    private func runNative(path: String, minimumWait: Int) async throws {
        guard let base = await reachableServer() else { return }
        _ = try await URLSession.shared.data(from: #require(URL(string: base + "/log?clear")))
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let support = NovelBrowserSupport(
            fetcher: WebViewNovelBrowser.shared, downloader: WebViewNovelBrowser.shared, userAgents: nil
        )
        let downloader = NovelBookFileDownloader(
            cookieStorage: HTTPCookieStorage(), userAgents: nil, directory: directory, browser: support,
            urlCheck: { _ in }
        )
        let events = Events()
        let started = ContinuousClock.now
        let book = try await downloader.download(
            NovelBookFile(url: base + path), site: base,
            progress: { events.add($0) }
        )
        let elapsed = ContinuousClock.now - started
        #expect(book.format == .epub)
        #expect(elapsed >= .seconds(minimumWait))
        let size = try #require(FileManager.default.attributesOfItem(atPath: book.url.path)[.size] as? Int64)
        #expect(size > 2_000_000)
        let all = events.all
        let lastWaiting = try #require(all.lastIndex { $0.waitingSeconds != nil })
        #expect(all[lastWaiting].waitingSeconds ?? 0 >= minimumWait - 1)
        // The byte count restarts after the waiting: nothing before the real file download exceeds what it sent.
        #expect(all.suffix(from: lastWaiting + 1).allSatisfy { $0.waitingSeconds == nil })
        #expect(all.last?.bytes == size)
        let (data, _) = try await URLSession.shared.data(from: #require(URL(string: base + "/log")))
        let sent = try JSONDecoder().decode([Sent].self, from: data)
        let native = sent.filter { $0.path.hasPrefix("/files/book.epub") && $0.secFetchMode == nil }
        #expect(native.count == 1)
        #expect(native.first?.cookie?.contains("grant=ok") == true)
        #expect(native.first?.bytes == Int(size))
        #expect(native.first?.referer == base + "/")
        print("NATIVE-PROOF \(path) waited=\(elapsed) log=\(native)")
    }
}

private final class Events: @unchecked Sendable {
    private let lock = NSLock()
    private var list: [NovelBookFileProgress] = []
    func add(_ value: NovelBookFileProgress) {
        lock.withLock { list.append(value) }
    }

    var all: [NovelBookFileProgress] {
        lock.withLock { list }
    }
}
