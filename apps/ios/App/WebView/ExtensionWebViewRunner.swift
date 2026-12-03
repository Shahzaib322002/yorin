import SourceRuntime
import UIKit
import WebKit

/// Runs pages in a hidden (or, for captchas, visible) WKWebView for extensions, sharing cookies
/// with their HTTP client. Mirrors keiyoushi's `runWebView` as far as WKWebView allows: an
/// injected script can hand data back (`__tachiyomi.post`) and end the run (`__tachiyomi.done`),
/// and a poll script can end it with a result. There is no per-request interception.
///
/// A hidden run never shows a page: it sits outside the screen, and if the site answers with a
/// Cloudflare check the run stops with `HTTPError.challenge`, which the app shows as the
/// source's error with an "Open in WebView" button, so the user passes the check knowingly.
final class ExtensionWebViewRunner: WebViewRunner, @unchecked Sendable {
    func run(_ request: WebViewRequest) async throws -> WebViewResult {
        try await Run.start(request)
    }

    @MainActor
    private final class Run: NSObject, WKScriptMessageHandler, WKNavigationDelegate {
        private let request: WebViewRequest
        private let webView: WKWebView
        private var payloads: [String] = []
        private var finished = false
        private var continuation: CheckedContinuation<WebViewResult, Error>?
        private var loaded = false
        private var challenge: URL?

        static let bridge = """
        window.__tachiyomi = {
          post: function (text) {
            window.webkit.messageHandlers.tachiyomi.postMessage({ type: 'post', value: String(text) });
          },
          done: function () { window.webkit.messageHandlers.tachiyomi.postMessage({ type: 'done' }); }
        };
        """

        private init(request: WebViewRequest) {
            self.request = request
            let configuration = WKWebViewConfiguration()
            configuration.websiteDataStore = .default()
            let controller = WKUserContentController()
            controller.addUserScript(WKUserScript(
                source: Self.bridge,
                injectionTime: .atDocumentStart,
                forMainFrameOnly: false
            ))
            if let script = request.script {
                controller.addUserScript(WKUserScript(
                    source: script,
                    injectionTime: .atDocumentStart,
                    forMainFrameOnly: false
                ))
            }
            configuration.userContentController = controller
            webView = WKWebView(frame: UIScreen.main.bounds, configuration: configuration)
            super.init()
            controller.add(self, name: "tachiyomi")
            let host = URL(string: request.url)?.host ?? ""
            webView.customUserAgent = request.userAgent
                ?? WebViewUserAgents.shared.userAgent(forHost: host)
                ?? HTTPClient.defaultUserAgent
            webView.navigationDelegate = self
        }

        static func start(_ request: WebViewRequest) async throws -> WebViewResult {
            guard let url = URL(string: request.url) else { throw HTTPError.invalidURL(request.url) }
            let run = Run(request: request)
            await CookieSync.toWebView(for: url)
            return try await withCheckedThrowingContinuation { continuation in
                run.continuation = continuation
                run.present()
                var urlRequest = URLRequest(url: url)
                for (name, value) in request.headers ?? [:] {
                    urlRequest.setValue(value, forHTTPHeaderField: name)
                }
                run.webView.load(urlRequest)
                Task { @MainActor in
                    try? await Task.sleep(for: .milliseconds(request.timeoutMs))
                    await run.finish(result: nil, timedOut: true)
                }
                if request.pollScript != nil {
                    Task { @MainActor in await run.poll() }
                }
            }
        }

        /// Hidden runs sit in the window (scripts run more reliably there) but outside the screen
        /// and nearly transparent, so nothing ever flashes; visible runs show the page full screen
        /// so the user can solve a captcha.
        private func present() {
            let window = UIApplication.shared.connectedScenes.compactMap { ($0 as? UIWindowScene)?.keyWindow }.first
            let bounds = window?.bounds ?? UIScreen.main.bounds
            if request.visible == true {
                webView.frame = bounds
                webView.alpha = 1
                webView.isUserInteractionEnabled = true
            } else {
                webView.frame = bounds.offsetBy(dx: bounds.width * 2, dy: 0)
                webView.alpha = 0.01
                webView.isUserInteractionEnabled = false
                webView.accessibilityElementsHidden = true
            }
            window?.addSubview(webView)
        }

        private func poll() async {
            guard let pollScript = request.pollScript else { return }
            while !finished {
                try? await Task.sleep(for: .milliseconds(500))
                guard loaded, !finished else { continue }
                if let value = try? await webView.evaluateJavaScript(pollScript) as? String, !value.isEmpty {
                    await finish(result: value, timedOut: false)
                }
            }
        }

        private func finish(result: String?, timedOut: Bool) async {
            guard !finished else { return }
            finished = true
            let html = await (try? webView.evaluateJavaScript("document.documentElement.outerHTML") as? String) ?? ""
            let url = webView.url?.absoluteString ?? request.url
            webView.stopLoading()
            webView.configuration.userContentController.removeScriptMessageHandler(forName: "tachiyomi")
            webView.removeFromSuperview()
            await CookieSync.fromWebView(host: URL(string: request.url)?.host)
            if let challenge, request.visible != true {
                continuation?.resume(throwing: HTTPError.challenge(url: challenge))
                continuation = nil
                return
            }
            continuation?.resume(returning: WebViewResult(
                payloads: payloads,
                result: result,
                html: html,
                url: url,
                timedOut: timedOut
            ))
            continuation = nil
        }

        func userContentController(_: WKUserContentController, didReceive message: WKScriptMessage) {
            guard let body = message.body as? [String: Any], let type = body["type"] as? String else { return }
            if type == "post", let value = body["value"] as? String {
                payloads.append(value)
            } else if type == "done" {
                Task { await finish(result: nil, timedOut: false) }
            }
        }

        func webView(_: WKWebView, didFinish _: WKNavigation!) {
            loaded = true
        }

        /// A hidden run that lands on a Cloudflare check stops instead of working on it.
        func webView(
            _: WKWebView,
            decidePolicyFor navigationResponse: WKNavigationResponse
        ) async -> WKNavigationResponsePolicy {
            guard request.visible != true, navigationResponse.isForMainFrame,
                  let response = navigationResponse.response as? HTTPURLResponse,
                  CloudflareChallenge.isChallenge(response)
            else { return .allow }
            challenge = response.url ?? URL(string: request.url)
            Task { await finish(result: nil, timedOut: false) }
            return .cancel
        }
    }
}
