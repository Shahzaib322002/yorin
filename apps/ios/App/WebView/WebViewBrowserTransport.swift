import SourceRuntime
import UIKit
import WebKit

/// `BrowserTransport` with WebKit: requests go out as `fetch` from a hidden WKWebView on the
/// site's origin, sharing the in-app browser's cookie store (the default data store) and
/// User-Agent, so the clearance the user earned in the WebView applies as it does there.
///
/// One hidden page per origin and User-Agent, kept for a few minutes after its last request; at
/// most four requests in flight per page. The page is the origin's `robots.txt`: a tiny
/// document that runs none of the site's own scripts but gives `fetch` the site's origin.
final class WebViewBrowserTransport: BrowserTransport, @unchecked Sendable {
    static let shared = WebViewBrowserTransport()

    private let dataStore: @MainActor () -> WKWebsiteDataStore
    private let pagePath: String

    /// - Parameters:
    ///   - dataStore: the cookie store to use; tests pass a non-persistent one.
    ///   - pagePath: the document loaded on each origin.
    init(
        dataStore: @escaping @MainActor () -> WKWebsiteDataStore = { .default() },
        pagePath: String = "robots.txt"
    ) {
        self.dataStore = dataStore
        self.pagePath = pagePath
    }

    func send(_ request: BrowserRequest) async throws -> BrowserResponse {
        var lastError = BrowserTransportError.failed("no page to send the request from")
        for origin in request.origins {
            do {
                return try await fetch(request, from: origin)
            } catch let error as BrowserTransportError {
                // A challenge or a timeout is final; a failed fetch (CORS) may work from the next origin.
                if case .failed = error {
                    lastError = error
                    continue
                }
                throw error
            }
        }
        throw lastError
    }

    @MainActor
    private func fetch(_ request: BrowserRequest, from origin: URL) async throws -> BrowserResponse {
        let page = try await pool.page(
            origin: origin,
            userAgent: request.userAgent,
            path: pagePath,
            dataStore: dataStore
        )
        return try await page.fetch(request)
    }

    private let pool = BrowserPagePool()

    /// Closes every hidden page (tests, or after the user cleared cookies).
    @MainActor
    func reset() {
        pool.closeAll()
    }
}

/// The hidden pages, by origin and User-Agent.
@MainActor
private final class BrowserPagePool {
    private var pages: [String: BrowserPage] = [:]
    /// How long a page stays open after its last request.
    private let idleLifetime: Duration = .seconds(180)

    nonisolated init() {}

    func page(
        origin: URL,
        userAgent: String?,
        path: String,
        dataStore: @MainActor () -> WKWebsiteDataStore
    ) async throws -> BrowserPage {
        let key = "\(origin.absoluteString)|\(userAgent ?? "")"
        let page: BrowserPage
        if let existing = pages[key], !existing.isBroken {
            page = existing
        } else {
            page = BrowserPage(
                url: origin.appendingPathComponent(path),
                userAgent: userAgent,
                dataStore: dataStore()
            ) { [weak self] in self?.close(key) }
            pages[key] = page
        }
        page.keepAlive(for: idleLifetime)
        do {
            try await page.ready()
        } catch {
            close(key)
            throw error
        }
        return page
    }

    func close(_ key: String) {
        pages.removeValue(forKey: key)?.close()
    }

    func closeAll() {
        for key in pages.keys {
            close(key)
        }
    }
}

/// A hidden WKWebView showing one document on an origin, which `fetch`es for the sources.
@MainActor
private final class BrowserPage: NSObject, WKNavigationDelegate {
    let webView: WKWebView
    private let url: URL
    private var state: State = .loading
    private var waiters: [CheckedContinuation<Void, Error>] = []
    private let gate = AsyncGate(limit: 4)
    private var idleTask: Task<Void, Never>?
    private let onIdle: @MainActor () -> Void

    private enum State {
        case loading
        case ready
        case failed(BrowserTransportError)
    }

    var isBroken: Bool {
        if case .failed = state {
            return true
        }
        return false
    }

    init(url: URL, userAgent: String?, dataStore: WKWebsiteDataStore, onIdle: @escaping @MainActor () -> Void) {
        self.url = url
        self.onIdle = onIdle
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = dataStore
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

    /// In the window (WebKit throttles pages outside one) but off screen and nearly transparent,
    /// like the extensions' hidden runs.
    private static func hide(_ webView: WKWebView) {
        let window = UIApplication.shared.connectedScenes.compactMap { ($0 as? UIWindowScene)?.keyWindow }.first
        let bounds = window?.bounds ?? webView.frame
        webView.frame = bounds.offsetBy(dx: bounds.width * 2, dy: 0)
        webView.alpha = 0.01
        webView.isUserInteractionEnabled = false
        webView.accessibilityElementsHidden = true
        window?.addSubview(webView)
    }

    func ready() async throws {
        switch state {
        case .ready: return
        case let .failed(error): throw error
        case .loading:
            try await withCheckedThrowingContinuation { waiters.append($0) }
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

    func keepAlive(for lifetime: Duration) {
        idleTask?.cancel()
        idleTask = Task { [weak self] in
            try? await Task.sleep(for: lifetime)
            guard !Task.isCancelled, let self, !gate.isBusy else { return }
            onIdle()
        }
    }

    func close() {
        idleTask?.cancel()
        settle(.failed(.failed("closed")))
        webView.stopLoading()
        webView.removeFromSuperview()
    }

    // MARK: Fetching

    func fetch(_ request: BrowserRequest) async throws -> BrowserResponse {
        await gate.enter()
        defer {
            gate.leave()
            keepAlive(for: .seconds(180))
        }
        let arguments = BrowserFetchScript.arguments(for: request, pageURL: url)
        return try await call(arguments: arguments, request: request, timeout: request.timeout + .seconds(5))
    }

    /// Runs the fetch script, giving up after `timeout` even if the page never answers.
    private func call(
        arguments: [String: Any],
        request: BrowserRequest,
        timeout: Duration
    ) async throws -> BrowserResponse {
        let once = OnceContinuation()
        return try await withCheckedThrowingContinuation { continuation in
            once.continuation = continuation
            webView.callAsyncJavaScript(
                BrowserFetchScript.source,
                arguments: arguments,
                in: nil,
                in: .defaultClient
            ) { result in
                once.resume(Result {
                    switch result {
                    case let .success(value): try BrowserFetchScript.response(from: value, request: request)
                    case let .failure(error): throw BrowserTransportError.failed(error.localizedDescription)
                    }
                })
            }
            Task {
                try? await Task.sleep(for: timeout)
                once.resume(.failure(BrowserTransportError.timedOut))
            }
        }
    }

    // MARK: Navigation

    func webView(_: WKWebView, didFinish _: WKNavigation!) {
        settle(.ready)
    }

    func webView(_: WKWebView, didFail _: WKNavigation!, withError _: Error) {
        // The document committed, so the origin is there to fetch from.
        settle(.ready)
    }

    func webView(_: WKWebView, didFailProvisionalNavigation _: WKNavigation!, withError error: Error) {
        settle(.failed(.failed(error.localizedDescription)))
    }

    /// The page itself behind the check means the browser's clearance is gone.
    func webView(
        _: WKWebView,
        decidePolicyFor navigationResponse: WKNavigationResponse
    ) async -> WKNavigationResponsePolicy {
        if navigationResponse.isForMainFrame,
           let response = navigationResponse.response as? HTTPURLResponse,
           CloudflareChallenge.isChallenge(response) {
            settle(.failed(.challenge(url: response.url ?? url)))
            return .cancel
        }
        return .allow
    }
}

/// Resumes a continuation once, whichever of the answer and the timeout comes first.
@MainActor
private final class OnceContinuation {
    var continuation: CheckedContinuation<BrowserResponse, Error>?

    func resume(_ result: Result<BrowserResponse, Error>) {
        continuation?.resume(with: result)
        continuation = nil
    }
}

/// At most `limit` holders at a time; the rest wait in order.
@MainActor
private final class AsyncGate {
    private let limit: Int
    private var holders = 0
    private var waiting: [CheckedContinuation<Void, Never>] = []

    init(limit: Int) {
        self.limit = limit
    }

    var isBusy: Bool {
        holders > 0
    }

    func enter() async {
        if holders < limit {
            holders += 1
            return
        }
        await withCheckedContinuation { waiting.append($0) }
    }

    func leave() {
        if waiting.isEmpty {
            holders -= 1
        } else {
            // The slot passes straight to the next waiter.
            waiting.removeFirst().resume()
        }
    }
}
