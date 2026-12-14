import NovelRuntime
import SourceRuntime
import UIKit
import WebKit

/// Browser mode with WebKit (docs/NOVELS_PLAN.md, "Browser mode"). Thin on purpose: the decisions, the limits and the
/// answer's format are in `NovelRuntime/NovelBrowserMode.swift`. One hidden web view per host on the default data store
/// (the check window's cookies), closed after five idle minutes. Nothing here clicks, types or solves a check.
final class WebViewNovelBrowser: NovelBrowserFetching, NovelBrowserSettling, NovelBrowserDownloading,
    @unchecked Sendable {
    static let shared = WebViewNovelBrowser()

    private let pool = NovelBrowserPagePool()

    // MARK: Requests

    func fetch(_ request: NovelBrowserRequest, host: String, parkedAt: URL, userAgent: String?) async throws
        -> NovelHTTPResponse {
        try await pool.fetch(request, host: host, parkedAt: parkedAt, userAgent: userAgent)
    }

    // MARK: Checks that pass by themselves

    func settle(url: URL, host: String, userAgent: String?, timeout: Duration) async -> Bool {
        await pool.settle(url: url, host: host, userAgent: userAgent, timeout: timeout)
    }

    func settleFile(url: URL, host: String, userAgent: String?, timeout: Duration) async -> Bool {
        await pool.settle(url: url, host: host, userAgent: userAgent, timeout: timeout, expectsFile: true)
    }

    // MARK: Book files

    // swiftlint:disable:next function_parameter_count
    func downloadThroughPage(
        _ request: URLRequest,
        host: String,
        userAgent: String?,
        destination: URL,
        maxBytes: Int64,
        timeout: Duration,
        check: @escaping @Sendable (URL) async throws -> Void,
        progress: @escaping @Sendable (NovelBookFileProgress) -> Void
    ) async throws -> NovelBrowserDownloadResult {
        let job = NovelPageDownloadJob(
            request: request, host: host, userAgent: userAgent, destination: destination, maxBytes: maxBytes,
            timeout: timeout, check: check, progress: progress
        )
        return try await withTaskCancellationHandler {
            try await job.run()
        } onCancel: {
            Task { @MainActor in job.cancel() }
        }
    }

    // swiftlint:disable:next function_parameter_count
    func findGrant(
        _ request: URLRequest,
        host: String,
        userAgent: String?,
        timeout: Duration,
        check: @escaping @Sendable (URL) async throws -> Void,
        progress: @escaping @Sendable (NovelBookFileProgress) -> Void
    ) async throws -> NovelBrowserGrant? {
        let job = NovelPageDownloadJob(
            request: request, host: host, userAgent: userAgent,
            destination: FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).grant"),
            maxBytes: 0, timeout: timeout, check: check, progress: progress
        )
        return try await withTaskCancellationHandler {
            try await job.runGrant()
        } onCancel: {
            Task { @MainActor in job.cancel() }
        }
    }

    // swiftlint:disable:next function_parameter_count
    func download(
        _ request: URLRequest,
        host: String,
        userAgent: String?,
        destination: URL,
        maxBytes: Int64,
        check: @escaping @Sendable (URL) async throws -> Void,
        progress: @escaping @Sendable (NovelBookFileProgress) -> Void
    ) async throws -> NovelBrowserDownloadResult {
        let job = NovelBrowserDownloadJob(
            request: request,
            userAgent: userAgent,
            destination: destination,
            maxBytes: maxBytes,
            check: check,
            progress: progress
        )
        return try await withTaskCancellationHandler {
            try await job.run()
        } onCancel: {
            Task { @MainActor in job.cancel() }
        }
    }
}

// MARK: - Pages

/// The hidden pages by host.
@MainActor
private final class NovelBrowserPagePool {
    private var pages: [String: NovelBrowserPage] = [:]

    nonisolated init() {}

    func fetch(_ request: NovelBrowserRequest, host: String, parkedAt: URL, userAgent: String?) async throws
        -> NovelHTTPResponse {
        let page = pages[host].flatMap { $0.isUsable ? $0 : nil } ?? open(
            host: host,
            at: parkedAt,
            userAgent: userAgent
        )
        page.keepAlive()
        try await page.ready()
        defer { page.keepAlive() }
        return try await page.fetch(request)
    }

    private func open(host: String, at url: URL, userAgent: String?) -> NovelBrowserPage {
        pages[host]?.close()
        let page = NovelBrowserPage(url: url, userAgent: userAgent) { [weak self] in self?.pages[host] = nil }
        pages[host] = page
        return page
    }

    /// Loads `url` in a throwaway page and waits for it to stop being a check (or a new clearance cookie). On a pass
    /// the browser's cookies and User-Agent go to the app's client, and the host's parked page starts over.
    func settle(
        url: URL,
        host: String,
        userAgent: String?,
        timeout: Duration,
        expectsFile: Bool = false
    ) async -> Bool {
        let store = WKWebsiteDataStore.default().httpCookieStore
        let before = await store.allCookies().filter { CookieSync.matches($0.domain, host: host) }
            .map { (name: $0.name, value: $0.value) }
        let page = NovelBrowserPage(url: url, userAgent: userAgent, onIdle: {})
        defer { page.close() }
        let deadline = ContinuousClock.now + timeout
        var loadedOnce = false
        var fileWait = NovelFileWait()
        while ContinuousClock.now < deadline, !Task.isCancelled {
            try? await Task.sleep(for: .milliseconds(500))
            // A file wait keeps going: a check page that settles as failed may still count down to the file.
            if page.failedToLoad, !expectsFile {
                return false
            }
            let cookies = await store.allCookies().filter { CookieSync.matches($0.domain, host: host) }
                .filter { NovelBrowserMode.isClearanceCookie($0.name) }
                .map { (name: $0.name, value: $0.value) }
            let cleared = NovelBrowserMode.hasNewCookie(browser: cookies, known: before)
            loadedOnce = loadedOnce || page.hasLoaded || (expectsFile && page.failedToLoad)
            var passed = cleared
            if expectsFile {
                // The page may count down and then hand over the file: only that (or a clearance cookie) passes.
                passed = passed || page.fileHandedOver
                if !passed {
                    let text = await page.visibleText()
                    if fileWait.shouldGiveUp(text: text, finished: loadedOnce) {
                        return false
                    }
                }
            } else if !passed, loadedOnce {
                passed = await !page.looksLikeCheck()
            }
            guard passed else { continue }
            let agent = await page.userAgentString()
            await WebViewHandOff.toSources(hosts: [host], userAgent: agent)
            // Passing by itself is not the user's solved check: it must not enter browser mode later.
            _ = NovelBrowserHosts.shared.takeSolved(host: host)
            pages[host]?.close()
            pages[host] = nil
            return true
        }
        return false
    }
}

/// One hidden WKWebView on a host's address.
@MainActor
private final class NovelBrowserPage: NSObject, WKNavigationDelegate {
    private let webView: WKWebView
    private let url: URL
    private let onIdle: @MainActor () -> Void
    private var state: State = .loading
    private var waiters: [CheckedContinuation<Void, Error>] = []
    private var idle: Task<Void, Never>?
    /// The page led to a file download (the web view was handed the file); set by `decidePolicyFor`.
    private(set) var fileHandedOver = false

    private enum State {
        case loading
        case ready
        case failed(NovelBrowserError)
        case closed
    }

    init(url: URL, userAgent: String?, onIdle: @escaping @MainActor () -> Void) {
        self.url = url
        self.onIdle = onIdle
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .default()
        webView = WKWebView(frame: CGRect(x: 0, y: 0, width: 320, height: 480), configuration: configuration)
        super.init()
        webView.customUserAgent = userAgent
        webView.navigationDelegate = self
        Self.hide(webView)
        webView.load(URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 20))
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(25))
            self?.settle(.failed(.failed("the page did not load")))
        }
    }

    /// Kept in the window (WebKit throttles pages that are in none, which would stop a site's own check script) but
    /// parked far off screen, transparent, and out of touch and accessibility: it is never on screen.
    private static func hide(_ webView: WKWebView) {
        let window = UIApplication.shared.connectedScenes.compactMap { ($0 as? UIWindowScene)?.keyWindow }.first
        webView.frame = CGRect(x: 20000, y: 20000, width: 390, height: 800)
        webView.alpha = 0.01
        webView.isUserInteractionEnabled = false
        webView.accessibilityElementsHidden = true
        window?.addSubview(webView)
    }

    var isUsable: Bool {
        switch state {
        case .loading, .ready: true
        case .failed, .closed: false
        }
    }

    var failedToLoad: Bool {
        if case .failed = state {
            return true
        }
        return false
    }

    var hasLoaded: Bool {
        if case .ready = state {
            return true
        }
        return false
    }

    func ready() async throws {
        switch state {
        case .ready: return
        case let .failed(error): throw error
        case .closed: throw NovelBrowserError.failed("closed")
        case .loading: try await withCheckedThrowingContinuation { waiters.append($0) }
        }
    }

    private func settle(_ new: State) {
        guard case .loading = state else { return }
        state = new
        let waiting = waiters
        waiters = []
        for waiter in waiting {
            if case let .failed(error) = new {
                waiter.resume(throwing: error)
            } else {
                waiter.resume()
            }
        }
    }

    func keepAlive() {
        idle?.cancel()
        idle = Task { [weak self] in
            try? await Task.sleep(for: NovelBrowserMode.idleLifetime)
            guard !Task.isCancelled, let self else { return }
            onIdle()
            close()
        }
    }

    func close() {
        idle?.cancel()
        settle(.failed(.failed("closed")))
        state = .closed
        webView.stopLoading()
        webView.removeFromSuperview()
    }

    // MARK: Script

    /// The page's `fetch`; it never throws, a failure is `{ok: false, error}`. Reads at most `maxBytes`.
    private static let script = """
    const controller = new AbortController();
    const timer = setTimeout(() => controller.abort(), timeoutMs);
    try {
      const init = { method, headers, credentials: 'include', redirect: 'follow', cache: 'no-store',
                     signal: controller.signal };
      if (referrer) init.referrer = referrer;
      if (body !== null) init.body = Uint8Array.from(atob(body), (c) => c.charCodeAt(0));
      const response = await fetch(url, init);
      const reader = response.body ? response.body.getReader() : null;
      const chunks = [];
      let total = 0;
      while (reader) {
        const { done, value } = await reader.read();
        if (done) break;
        total += value.length;
        if (total > maxBytes) { controller.abort(); return { ok: false, error: 'tooLarge' }; }
        chunks.push(value);
      }
      const data = await new Promise((resolve, reject) => {
        const file = new FileReader();
        file.onload = () => resolve(String(file.result));
        file.onerror = () => reject(file.error);
        file.readAsDataURL(new Blob(chunks));
      });
      const responseHeaders = {};
      response.headers.forEach((value, name) => { responseHeaders[name] = value; });
      return { ok: true, status: response.status, url: response.url || url, headers: responseHeaders,
               bodyBase64: data.slice(data.indexOf(',') + 1) };
    } catch (error) {
      return { ok: false, error: error && error.name === 'AbortError' ? 'timeout' : String(error) };
    } finally {
      clearTimeout(timer);
    }
    """

    func fetch(_ request: NovelBrowserRequest) async throws -> NovelHTTPResponse {
        let seconds = Double(request.timeout.components.seconds)
        let arguments: [String: Any] = [
            "url": request.url.absoluteString,
            "method": request.method,
            "headers": request.headers,
            "body": request.bodyBase64 ?? NSNull(),
            "referrer": referrer(request.referrer) ?? "",
            "timeoutMs": Int(seconds * 1000),
            "maxBytes": request.maxBytes,
        ]
        do {
            let value = try await webView.callAsyncJavaScript(
                Self.script,
                arguments: arguments,
                in: nil,
                contentWorld: .defaultClient
            )
            return try NovelBrowserMode.decode(value, maxBytes: request.maxBytes)
        } catch let error as NovelBrowserError {
            throw error
        } catch {
            throw NovelBrowserError.failed(error.localizedDescription)
        }
    }

    /// A page can only claim a referrer on its own origin.
    private func referrer(_ referrer: String?) -> String? {
        guard let referrer, let target = URL(string: referrer),
              NovelBrowserMode.origin(of: target) == NovelBrowserMode.origin(of: url) else { return nil }
        return referrer
    }

    // MARK: Reading the page

    func looksLikeCheck() async -> Bool {
        let title = await (try? webView.evaluateJavaScript("document.title")) as? String ?? ""
        let text = await (try? webView
            .evaluateJavaScript("document.body ? document.body.innerText.slice(0, 2000) : ''"))
            as? String ?? ""
        return NovelBrowserMode.pageIsCheck(title: title, text: text)
    }

    func visibleText() async -> String {
        let text = await (try? webView
            .evaluateJavaScript("document.body ? document.body.innerText.slice(0, 2000) : ''")) as? String
        return text ?? ""
    }

    func userAgentString() async -> String? {
        try? await webView.evaluateJavaScript("navigator.userAgent") as? String
    }

    // MARK: Navigation

    func webView(_: WKWebView, didFinish _: WKNavigation!) {
        Task { [weak self] in
            guard let self else { return }
            // A 200 interstitial still has to pass; the fetch below would only get the check.
            if await looksLikeCheck() {
                // Keep waiting a moment: the site's own script may finish the check and reload.
                try? await Task.sleep(for: .seconds(3))
                if await looksLikeCheck() {
                    settle(.failed(.check(url: webView.url ?? url)))
                    return
                }
            }
            settle(.ready)
        }
    }

    func webView(_: WKWebView, didFail _: WKNavigation!, withError _: Error) {
        settle(.ready)
    }

    func webView(_: WKWebView, didFailProvisionalNavigation _: WKNavigation!, withError error: Error) {
        settle(.failed(.failed(error.localizedDescription)))
    }

    func webView(
        _: WKWebView,
        decidePolicyFor navigationResponse: WKNavigationResponse
    ) async -> WKNavigationResponsePolicy {
        // A refused hop never loads: the page is only ever on a public address.
        if navigationResponse.isForMainFrame, let target = navigationResponse.response.url,
           await (try? NetworkGuard().check(target)) == nil {
            settle(.failed(.failed("the address is not allowed")))
            return .cancel
        }
        // A file (an attachment or a type the web view cannot show) is a hand-over: the wait is over, nothing is saved.
        if navigationResponse.isForMainFrame, Self.isFile(navigationResponse) {
            fileHandedOver = true
            return .cancel
        }
        return .allow
    }

    private static func isFile(_ response: WKNavigationResponse) -> Bool {
        NovelBrowserFileResponse.isFile(
            contentDisposition: (response.response as? HTTPURLResponse)?
                .value(forHTTPHeaderField: "Content-Disposition"),
            canShowMIMEType: response.canShowMIMEType,
            mimeType: response.response.mimeType
        )
    }
}

// MARK: - Downloads

/// One book file with WKDownload (the web view's cookies and User-Agent), to a file the caller names.
@MainActor
private final class NovelBrowserDownloadJob: NSObject, WKDownloadDelegate {
    private let request: URLRequest
    private let userAgent: String?
    private let destination: URL
    private let maxBytes: Int64
    private let check: @Sendable (URL) async throws -> Void
    private let progress: @Sendable (NovelBookFileProgress) -> Void
    private var webView: WKWebView?
    private var download: WKDownload?
    private var continuation: CheckedContinuation<NovelBrowserDownloadResult, Error>?
    private var status = 0
    private var finalURL: URL?
    private var isCheckHeader = false
    private var failure: Error?
    private var observation: NSKeyValueObservation?
    private var cancelled = false

    nonisolated init(
        request: URLRequest,
        userAgent: String?,
        destination: URL,
        maxBytes: Int64,
        check: @escaping @Sendable (URL) async throws -> Void,
        progress: @escaping @Sendable (NovelBookFileProgress) -> Void
    ) {
        self.request = request
        self.userAgent = userAgent
        self.destination = destination
        self.maxBytes = maxBytes
        self.check = check
        self.progress = progress
    }

    nonisolated func run() async throws -> NovelBrowserDownloadResult {
        try await withCheckedThrowingContinuation { continuation in
            Task { @MainActor in
                if cancelled {
                    continuation.resume(throwing: NovelBookFileError.cancelled)
                    return
                }
                self.continuation = continuation
                let configuration = WKWebViewConfiguration()
                configuration.websiteDataStore = .default()
                let webView = WKWebView(frame: .zero, configuration: configuration)
                webView.customUserAgent = userAgent
                self.webView = webView
                webView.startDownload(using: request) { [self] download in
                    self.download = download
                    download.delegate = self
                    observation = download.progress.observe(\.completedUnitCount) { [weak self] progress, _ in
                        let written = progress.completedUnitCount
                        let total = progress.totalUnitCount
                        Task { @MainActor in self?.written(written, total: total) }
                    }
                }
            }
        }
    }

    func cancel() {
        cancelled = true
        fail(NovelBookFileError.cancelled)
    }

    private func written(_ bytes: Int64, total: Int64) {
        if bytes > maxBytes || total > maxBytes {
            fail(NovelBookFileError.tooLarge)
            return
        }
        progress(NovelBookFileProgress(bytes: bytes, total: total > 0 ? total : nil))
    }

    private func fail(_ error: Error) {
        guard failure == nil else { return }
        failure = error
        if let download {
            download.cancel()
        } else {
            finish()
        }
    }

    private func finish() {
        observation = nil
        webView = nil
        guard let continuation else { return }
        self.continuation = nil
        if let failure {
            try? FileManager.default.removeItem(at: destination)
            continuation.resume(throwing: failure)
        } else if let finalURL {
            continuation.resume(returning: NovelBrowserDownloadResult(
                status: status,
                finalURL: finalURL,
                isCheckHeader: isCheckHeader
            ))
        } else {
            continuation.resume(throwing: NovelBookFileError.storage("The download did not finish."))
        }
    }

    func download(
        _: WKDownload,
        decideDestinationUsing response: URLResponse,
        suggestedFilename _: String
    ) async -> URL? {
        if let http = response as? HTTPURLResponse {
            status = http.statusCode
            isCheckHeader = CloudflareChallenge.isChallenge(http)
        } else {
            status = 200
        }
        finalURL = response.url
        return destination
    }

    func download(
        _: WKDownload,
        willPerformHTTPRedirection _: HTTPURLResponse,
        newRequest request: URLRequest
    ) async -> WKDownload.RedirectPolicy {
        guard let target = request.url else {
            fail(NovelBookFileError.refused("a redirect without an address"))
            return .cancel
        }
        do {
            try await check(target)
            return .allow
        } catch {
            fail(error)
            return .cancel
        }
    }

    func downloadDidFinish(_: WKDownload) {
        finish()
    }

    func download(_: WKDownload, didFailWithError error: Error, resumeData _: Data?) {
        if failure == nil {
            failure = error
        }
        finish()
    }
}
