import NovelRuntime
import SourceRuntime
import UIKit
import WebKit

/// A book file behind a waiting or check page: the web view loads the address like a tab and the page's own script (a
/// countdown, a meta refresh, a redirect) runs. Nothing clicks or types. Two ways out at the first file answer:
/// - `runGrant`: the load is cancelled and the job returns the file's address, the web view's cookies for it and its
///   User-Agent (Android's "grant"); the caller downloads natively.
/// - `run`: the web view downloads the file itself to a file the caller names (the fallback).
@MainActor
final class NovelPageDownloadJob: NSObject, WKNavigationDelegate, WKUIDelegate, WKDownloadDelegate {
    private let request: URLRequest
    private let host: String
    private let userAgent: String?
    private let destination: URL
    private let maxBytes: Int64
    private let timeout: Duration
    private let check: @Sendable (URL) async throws -> Void
    private let progress: @Sendable (NovelBookFileProgress) -> Void
    private var webView: WKWebView?
    private var download: WKDownload?
    private var continuation: CheckedContinuation<NovelBrowserDownloadResult, Error>?
    private var status = 200
    private var finalURL: URL?
    private var isCheckHeader = false
    private var failure: Error?
    private var observation: NSKeyValueObservation?
    private var timer: Task<Void, Never>?
    private var cancelled = false
    private var ownWindow: UIWindow?
    private var started = false
    private var lastStatus = 200
    private var grantContinuation: CheckedContinuation<NovelBrowserGrant?, Error>?
    private var grant: NovelBrowserGrant?
    private var grantMode = false
    private var poller: Task<Void, Never>?
    private var fileWait = NovelFileWait()
    private var waitStart = ContinuousClock.now
    /// The site's front page is loaded first, as Android's web view does (it parks on the site before the file): a
    /// site whose waiting page needs the session or check cookie from a visit then shows the countdown, not a
    /// "start from the site" page that never changes.
    private var parking: WKNavigation?
    private var parkTimer: Task<Void, Never>?

    nonisolated init(
        request: URLRequest,
        host: String,
        userAgent: String?,
        destination: URL,
        maxBytes: Int64,
        timeout: Duration,
        check: @escaping @Sendable (URL) async throws -> Void,
        progress: @escaping @Sendable (NovelBookFileProgress) -> Void
    ) {
        self.request = request
        self.host = host
        self.userAgent = userAgent
        self.destination = destination
        self.maxBytes = maxBytes
        self.timeout = timeout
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
                begin()
            }
        }
    }

    /// Waits for the file answer and returns where it is, with the web view's cookies and User-Agent for it.
    nonisolated func runGrant() async throws -> NovelBrowserGrant? {
        try await withCheckedThrowingContinuation { continuation in
            Task { @MainActor in
                if cancelled {
                    continuation.resume(throwing: NovelBookFileError.cancelled)
                    return
                }
                grantMode = true
                grantContinuation = continuation
                begin()
            }
        }
    }

    private func begin() {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .default()
        // Waiting pages often open the file from a timer, not a tap: allow it, as Android's web view does.
        configuration.preferences.javaScriptCanOpenWindowsAutomatically = true
        let webView = WKWebView(
            frame: CGRect(x: 0, y: 0, width: 390, height: 800),
            configuration: configuration
        )
        webView.customUserAgent = userAgent
        webView.navigationDelegate = self
        webView.uiDelegate = self
        webView.alpha = 0.01
        webView.isUserInteractionEnabled = false
        webView.accessibilityElementsHidden = true
        // In a window, or WebKit throttles the page's timers and the countdown never ends.
        attach(webView)
        self.webView = webView
        waitStart = .now
        fileWait = NovelFileWait(start: .now)
        if let front = Self.frontPage(of: request.url) {
            parking = webView.load(URLRequest(url: front))
            parkTimer = Task { [weak self] in
                try? await Task.sleep(for: .seconds(10))
                guard !Task.isCancelled else { return }
                self?.parked()
            }
        } else {
            webView.load(request)
        }
        timer = Task { [weak self, timeout] in
            try? await Task.sleep(for: timeout)
            guard !Task.isCancelled else { return }
            self?.timedOut()
        }
        poller = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(1))
                guard !Task.isCancelled, let self else { return }
                await poll()
            }
        }
    }

    /// The address's own scheme, host and port with the path `/`; nil when the address is already the front page.
    static func frontPage(of url: URL?) -> URL? {
        guard let url, var parts = URLComponents(url: url, resolvingAgainstBaseURL: false), parts.host != nil else {
            return nil
        }
        guard !(parts.path.isEmpty || parts.path == "/") || parts.query != nil else { return nil }
        parts.path = "/"
        parts.query = nil
        parts.fragment = nil
        parts.user = nil
        parts.password = nil
        return parts.url
    }

    /// The front page is done (or took too long, or failed): the file's address loads now, and the waiting is timed
    /// from here.
    private func parked() {
        guard parking != nil, let webView, failure == nil else { return }
        parking = nil
        parkTimer?.cancel()
        parkTimer = nil
        fileWait = NovelFileWait(start: .now)
        webView.load(request)
    }

    func webView(_: WKWebView, didFinish navigation: WKNavigation!) {
        if let parking, navigation == parking { parked() }
    }

    func webView(_: WKWebView, didFail navigation: WKNavigation!, withError _: Error) {
        if let parking, navigation == parking { parked() }
    }

    /// Once a second: tells the UI how long the page has been waited on, and gives up early on a page that stays the
    /// same (no countdown, no check markers) instead of waiting out the whole time.
    private func poll() async {
        guard let webView, !started, grant == nil, failure == nil else { return }
        let seconds = Int((ContinuousClock.now - waitStart).components.seconds)
        progress(.waiting(seconds: seconds))
        let text = await (try? webView.evaluateJavaScript("document.body ? document.body.innerText : ''")) as? String
        guard self.webView != nil, !started, grant == nil, failure == nil, parking == nil else { return }
        if fileWait.shouldGiveUp(text: text ?? "", finished: !webView.isLoading) {
            fail(NovelBookFileError.webPage(host: host, status: lastStatus))
        }
    }

    /// An on-screen (but transparent, untouchable) view in a real window: an off-screen or window-less view is
    /// throttled and the page's countdown never runs. Without any window (a test host) the job owns a tiny one.
    private func attach(_ webView: WKWebView) {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        let scene = scenes.first { $0.activationState == .foregroundActive } ?? scenes.first
        let window = scene?.keyWindow ?? scene?.windows.first
        if let window {
            window.addSubview(webView)
        } else if let scene {
            let own = UIWindow(windowScene: scene)
            own.frame = CGRect(x: 0, y: 0, width: 390, height: 800)
            own.windowLevel = .normal - 1
            own.isHidden = false
            own.addSubview(webView)
            ownWindow = own
        }
    }

    func cancel() {
        cancelled = true
        fail(NovelBookFileError.cancelled)
    }

    private func timedOut() {
        guard !started, grant == nil else { return }
        fail(NovelBookFileError.webPage(host: host, status: lastStatus))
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
        parkTimer?.cancel()
        parking = nil
        timer?.cancel()
        poller?.cancel()
        poller = nil
        observation = nil
        webView?.stopLoading()
        webView?.removeFromSuperview()
        webView = nil
        ownWindow?.isHidden = true
        ownWindow = nil
        if let grantContinuation {
            self.grantContinuation = nil
            if let failure {
                grantContinuation.resume(throwing: failure)
            } else {
                grantContinuation.resume(returning: grant)
            }
            return
        }
        guard let continuation else { return }
        self.continuation = nil
        if let failure {
            try? FileManager.default.removeItem(at: destination)
            continuation.resume(throwing: failure)
        } else if let finalURL {
            continuation.resume(returning: NovelBrowserDownloadResult(
                status: status, finalURL: finalURL, isCheckHeader: isCheckHeader
            ))
        } else {
            continuation.resume(throwing: NovelBookFileError.storage("The download did not finish."))
        }
    }

    // MARK: Navigation

    func webView(
        _: WKWebView,
        decidePolicyFor navigationAction: WKNavigationAction
    ) async -> WKNavigationActionPolicy {
        if let target = navigationAction.request.url, ["http", "https"].contains(target.scheme?.lowercased() ?? "") {
            do {
                try await check(target)
            } catch {
                fail(error)
                return .cancel
            }
        }
        guard navigationAction.shouldPerformDownload else { return .allow }
        if grantMode {
            if let target = navigationAction.request.url {
                await takeGrant(at: target, status: lastStatus)
            }
            return .cancel
        }
        return .download
    }

    func webView(
        _: WKWebView,
        decidePolicyFor navigationResponse: WKNavigationResponse
    ) async -> WKNavigationResponsePolicy {
        // A file can arrive in a frame too (a hidden iframe pointed at the file), as Android's download listener sees it.
        let file = NovelBrowserFileResponse.isFile(
            contentDisposition: (navigationResponse.response as? HTTPURLResponse)?
                .value(forHTTPHeaderField: "Content-Disposition"),
            canShowMIMEType: navigationResponse.canShowMIMEType,
            mimeType: navigationResponse.response.mimeType
        )
        guard navigationResponse.isForMainFrame || file else { return .allow }
        if let target = navigationResponse.response.url {
            do {
                try await check(target)
            } catch {
                fail(error)
                return .cancel
            }
        }
        if let http = navigationResponse.response as? HTTPURLResponse {
            lastStatus = http.statusCode
            // A file answer (an attachment, a type the view cannot show) is downloaded, whatever the status line.
            if CloudflareChallenge.isChallenge(http) {
                isCheckHeader = true
            }
        }
        guard file else { return .allow }
        if grantMode {
            if let target = navigationResponse.response.url {
                await takeGrant(at: target, status: lastStatus)
            }
            return .cancel
        }
        return .download
    }

    /// A page that opens the file in a new window (`target=_blank`, `window.open`) loads it here instead, as Android's
    /// web view does without multiple windows.
    func webView(
        _ webView: WKWebView,
        createWebViewWith _: WKWebViewConfiguration,
        for navigationAction: WKNavigationAction,
        windowFeatures _: WKWindowFeatures
    ) -> WKWebView? {
        if navigationAction.targetFrame == nil {
            webView.load(navigationAction.request)
        }
        return nil
    }

    /// The first file answer: its address, the web view's cookies that apply to it and its User-Agent. The load that
    /// would have fetched the file is cancelled by the caller of this, so no bytes come through the web view.
    private func takeGrant(at url: URL, status: Int) async {
        guard grant == nil, failure == nil, let webView else { return }
        let host = url.host(percentEncoded: false)?.lowercased() ?? ""
        let secure = url.scheme?.lowercased() == "https"
        let path = url.path.isEmpty ? "/" : url.path
        let cookies = await webView.configuration.websiteDataStore.httpCookieStore.allCookies().filter { cookie in
            CookieSync.matches(cookie.domain.lowercased(), host: host)
                && path.hasPrefix(cookie.path)
                && (secure || !cookie.isSecure)
                && (cookie.expiresDate.map { $0 > Date() } ?? true)
        }
        var agent = webView.customUserAgent
        if agent == nil || agent?.isEmpty == true {
            agent = try? await webView.evaluateJavaScript("navigator.userAgent") as? String
        }
        guard grant == nil, failure == nil else { return }
        let header = cookies.isEmpty ? nil : HTTPCookie.requestHeaderFields(with: cookies)["Cookie"]
        grant = NovelBrowserGrant(url: url, userAgent: agent, cookieHeader: header, status: status)
        finish()
    }

    func webView(_: WKWebView, navigationAction _: WKNavigationAction, didBecome download: WKDownload) {
        began(download)
    }

    func webView(_: WKWebView, navigationResponse _: WKNavigationResponse, didBecome download: WKDownload) {
        began(download)
    }

    func webView(_: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        // The front page not loading is no reason to stop: the file's address is tried anyway.
        if let parking, navigation == parking {
            parked()
            return
        }
        // A page that fails to load ends the wait only when no later navigation can still hand over the file.
        if (error as? URLError)?.code != .cancelled, !started, failure == nil, finalURL == nil, grant == nil {
            fail(NovelBookFileError.webPage(host: host, status: lastStatus))
        }
    }

    private func began(_ download: WKDownload) {
        started = true
        timer?.cancel()
        self.download = download
        download.delegate = self
        observation = download.progress.observe(\.completedUnitCount) { [weak self] progress, _ in
            let written = progress.completedUnitCount
            let total = progress.totalUnitCount
            Task { @MainActor in self?.written(written, total: total) }
        }
    }

    private func written(_ bytes: Int64, total: Int64) {
        if bytes > maxBytes || total > maxBytes {
            fail(NovelBookFileError.tooLarge)
            return
        }
        progress(NovelBookFileProgress(bytes: bytes, total: total > 0 ? total : nil))
    }

    // MARK: Download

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
