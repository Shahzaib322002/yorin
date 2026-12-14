import NovelRuntime
import SourceRuntime
import SwiftUI
import WebKit

/// Copies cookies between WKWebView's store and the `HTTPCookieStorage` sources use, so a check
/// passed in a WebView counts for the extension's requests too (and the other way round).
@MainActor
enum CookieSync {
    static func toWebView(for url: URL, from storage: HTTPCookieStorage = .shared) async {
        let store = WKWebsiteDataStore.default().httpCookieStore
        for cookie in storage.cookies(for: url) ?? [] {
            await store.setCookie(cookie)
        }
    }

    /// Copies the WebView's cookies and returns the domains of the clearance cookies copied.
    @discardableResult
    static func fromWebView(host: String?, into storage: HTTPCookieStorage = .shared) async -> [String] {
        let cookies = await WKWebsiteDataStore.default().httpCookieStore.allCookies()
        return copy(cookies.filter { cookie in host.map { matches(cookie.domain, host: $0) } ?? true }, into: storage)
    }

    /// Copies `cookies` into `storage` and returns the domains of the clearance cookies among them.
    static func copy(_ cookies: [HTTPCookie], into storage: HTTPCookieStorage) -> [String] {
        // The sources' client sends cookies itself from this store; make sure nothing filters them.
        storage.cookieAcceptPolicy = .always
        // A cookie copied with WebKit's storage partition is kept but never sent, and it hides a
        // plain copy of the same cookie set later; such copies (from earlier versions of the app)
        // are useless to the sources, so they go first.
        for stale in storage.cookies ?? [] where isPartitioned(stale) {
            storage.deleteCookie(stale)
        }
        var clearanceDomains: [String] = []
        for cookie in cookies {
            let copy = plain(cookie) ?? cookie
            for old in storage.cookies ?? []
                where old.name == cookie.name && old.domain == cookie.domain && old.path == cookie.path {
                storage.deleteCookie(old)
            }
            // Set for the cookie's own site as the main document, so no third-party rule applies.
            if let site = siteURL(for: cookie) {
                storage.setCookies([copy], for: site, mainDocumentURL: site)
            } else {
                storage.setCookie(copy)
            }
            if cookie.name == CloudflareChallenge.clearanceCookie {
                clearanceDomains.append(cookie.domain)
            }
        }
        return clearanceDomains
    }

    /// Names of `cookies` that `storage` does not hand out for their site (what a source's request
    /// would be missing).
    static func missing(_ cookies: [HTTPCookie], in storage: HTTPCookieStorage) -> [String] {
        cookies.filter { cookie in
            guard let site = siteURL(for: cookie) else { return true }
            return !(storage.cookies(for: site) ?? []).contains { $0.name == cookie.name && $0.value == cookie.value }
        }
        .map(\.name)
    }

    /// Whether WebKit keeps the cookie in a storage partition (CHIPS `Partitioned`, or the
    /// `StoragePartition` property WebKit reports), which only that partition's pages see.
    static func isPartitioned(_ cookie: HTTPCookie) -> Bool {
        (cookie.properties ?? [:]).keys.contains { $0.rawValue.lowercased().contains("partition") }
    }

    /// `https://<domain><path>`: a page the cookie applies to.
    private static func siteURL(for cookie: HTTPCookie) -> URL? {
        let bare = cookie.domain.hasPrefix(".") ? String(cookie.domain.dropFirst()) : cookie.domain
        let path = cookie.path.hasPrefix("/") ? cookie.path : "/"
        return bare.isEmpty ? nil : URL(string: "https://\(bare)\(path)")
    }

    /// The cookie with only the attributes `HTTPCookieStorage` needs to send it: no storage
    /// partition (from `Partitioned` or WebKit's own), which would keep it from being sent with
    /// ordinary requests, and no `SameSite=None`, which the old Foundation API does not expect.
    static func plain(_ cookie: HTTPCookie) -> HTTPCookie? {
        var properties: [HTTPCookiePropertyKey: Any] = [
            .name: cookie.name,
            .value: cookie.value,
            .domain: cookie.domain,
            .path: cookie.path.isEmpty ? "/" : cookie.path,
        ]
        if cookie.isSecure {
            properties[.secure] = "TRUE"
        }
        if let expires = cookie.expiresDate {
            properties[.expires] = expires
        } else {
            properties[.discard] = "TRUE"
        }
        if let sameSite = cookie.sameSitePolicy, sameSite == .sameSiteLax || sameSite == .sameSiteStrict {
            properties[.sameSitePolicy] = sameSite.rawValue
        }
        return HTTPCookie(properties: properties)
    }

    /// Whether a cookie domain (".example.com" or "example.com") applies to `host`.
    nonisolated static func matches(_ domain: String, host: String) -> Bool {
        let bare = domain.hasPrefix(".") ? String(domain.dropFirst()) : domain
        return host == bare || host.hasSuffix(".\(bare)")
    }
}

/// J2K's in-app browser (`WebViewActivity`): a site in a visible WebView with back, forward,
/// reload, share and open in Safari. When a source hits a Cloudflare check, this is where the
/// user passes it: on close, the WebView's cookies (`cf_clearance`) and its User-Agent are
/// handed to the sources' HTTP client, and only then does `onClose` run (a retry).
struct WebViewScreen: View {
    let url: URL
    /// Runs after cookies and the User-Agent were handed over.
    var onClose: (@MainActor () async -> Void)?
    /// Shown for a Cloudflare check: watches for the clearance cookie and calls this once the
    /// check is passed (the sheet closes itself, as J2K's WebView does).
    var onCheckPassed: (@MainActor () -> Void)?

    @State private var model = WebViewModel()
    @Environment(\.openURL) private var openURL

    var body: some View {
        WebViewRepresentable(url: url, model: model)
            .ignoresSafeArea(edges: .bottom)
            .navigationTitle(model.title.isEmpty ? (url.host ?? "") : model.title)
            .navigationBarTitleDisplayMode(.inline)
            .overlay(alignment: .top) {
                if model.progress < 1 {
                    ProgressView(value: model.progress).progressViewStyle(.linear)
                }
            }
            .overlay(alignment: .bottom) {
                if onCheckPassed != nil {
                    CheckStatusBanner(passed: model.clearancePassed)
                        .padding(.bottom, 12)
                        .animation(.snappy, value: model.clearancePassed)
                }
            }
            .task {
                guard let onCheckPassed, let host = url.host else { return }
                await model.watchClearance(host: host)
                // Poll as well as observe: the cookie store's change notices can lag.
                while !Task.isCancelled, !model.clearancePassed {
                    await model.checkClearance()
                    if model.clearancePassed {
                        break
                    }
                    try? await Task.sleep(for: .milliseconds(700))
                }
                guard model.clearancePassed else { return }
                try? await Task.sleep(for: .milliseconds(900))
                onCheckPassed()
            }
            .toolbar {
                ToolbarItemGroup(placement: .bottomBar) {
                    Button { model.webView?.goBack() } label: { Image(systemName: "chevron.backward") }
                        .disabled(!model.canGoBack)
                        .accessibilityLabel("Back")
                    Button { model.webView?.goForward() } label: { Image(systemName: "chevron.forward") }
                        .disabled(!model.canGoForward)
                        .accessibilityLabel("Forward")
                    Spacer()
                    Button { model.webView?.reload() } label: { Image(systemName: "arrow.clockwise") }
                        .accessibilityLabel("Reload")
                    ShareLink(item: model.currentURL ?? url)
                    Button { openURL(model.currentURL ?? url) } label: { Image(systemName: "safari") }
                        .accessibilityLabel("Open in Safari")
                }
            }
            .toolbar(.hidden, for: .tabBar)
            .onDisappear {
                let hosts = [url.host, model.currentURL?.host].compactMap(\.self)
                let userAgent = model.userAgent
                model.stopWatching()
                Task {
                    await WebViewHandOff.toSources(hosts: hosts, userAgent: userAgent)
                    await onClose?()
                }
            }
    }
}

/// What the in-app browser hands to the sources when it closes.
@MainActor
enum WebViewHandOff {
    /// Copies the WebView's cookies into the sources' store and records its User-Agent for the
    /// sites it showed, so their requests look like the browser that passed the check.
    static func toSources(
        hosts: [String],
        userAgent: String?,
        storage: HTTPCookieStorage = .shared,
        userAgents: WebViewUserAgents = .shared
    ) async {
        let all = await WKWebsiteDataStore.default().httpCookieStore.allCookies()
        // A cookie the app did not have yet: the user passed a check (browser mode counts on it).
        for host in Set(hosts) {
            let known = (storage.cookies ?? []).filter { CookieSync.matches($0.domain, host: host) }
                .map { (name: $0.name, value: $0.value) }
            let browser = all.filter { CookieSync.matches($0.domain, host: host) }
                .map { (name: $0.name, value: $0.value) }
            if NovelBrowserMode.hasNewCookie(browser: browser, known: known) {
                NovelBrowserHosts.shared.noteSolved(host: host)
            }
        }
        let clearanceDomains = CookieSync.copy(all, into: storage)
        for host in Set(hosts) {
            let cookies = all.filter { CookieSync.matches($0.domain, host: host) }
            ChallengeNotes.shared.recordBrowserCookies(
                .init(
                    names: Array(Set(cookies.map(\.name))).sorted(),
                    partitioned: Array(Set(cookies.filter(CookieSync.isPartitioned).map(\.name))).sorted(),
                    notCopied: Array(Set(CookieSync.missing(cookies, in: storage))).sorted()
                ),
                host: host
            )
        }
        guard let userAgent, !userAgent.isEmpty else { return }
        // The clearance covers its cookie's domain and subdomains (an API host such as
        // api.example.com), so the User-Agent has to as well.
        let domains = clearanceDomains.map { $0.hasPrefix(".") ? String($0.dropFirst()) : $0 }
        for host in Set(hosts + domains) {
            userAgents.set(userAgent, forHost: host)
        }
    }
}

/// A page to show in the in-app browser from a sheet.
struct WebPage: Identifiable, Hashable {
    let url: URL

    var id: String {
        url.absoluteString
    }

    /// The site to open when `error` is a Cloudflare check: the root of the host that showed it
    /// (the failing request is often an API address, which is no page to look at).
    static func challenge(in error: Error) -> WebPage? {
        guard case let HTTPError.challenge(url) = error,
              let scheme = url.scheme, let host = url.host,
              let root = URL(string: "\(scheme)://\(host)/") else { return nil }
        return WebPage(url: root)
    }
}

extension View {
    /// Shows `page` full screen in the in-app browser, with a Done button; when it closes,
    /// cookies and the User-Agent go to the sources and then `onClose` runs (a retry).
    func webViewSheet(page: Binding<WebPage?>, onClose: @escaping @MainActor () async -> Void) -> some View {
        fullScreenCover(item: page) { page in
            WebViewSheet(url: page.url, onClose: onClose)
        }
    }
}

private struct WebViewSheet: View {
    let url: URL
    let onClose: @MainActor () async -> Void

    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            WebViewScreen(url: url, onClose: onClose, onCheckPassed: {
                // A site that asks again right after a passed check would open and close this page in a loop
                // (the screen blinking black): the second time it stays open until Done.
                if ChallengeLoopGuard.shared.mayAutoClose(host: url.host ?? "", now: .now) {
                    dismiss()
                }
            })
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
    }
}

@MainActor
@Observable
final class WebViewModel {
    var title = ""
    var progress = 0.0
    var canGoBack = false
    var canGoForward = false
    var currentURL: URL?
    /// The WebView's own User-Agent, read from the page once it loads.
    @ObservationIgnored var userAgent: String?
    @ObservationIgnored weak var webView: WKWebView?
    @ObservationIgnored var observations: [NSKeyValueObservation] = []
    /// Whether the site's Cloudflare clearance cookie is in the browser's store.
    var clearancePassed = false
    @ObservationIgnored private var clearanceHost: String?
    @ObservationIgnored private var cookieObserver: ClearanceObserver?

    /// Clearance values already stored when the check opened. An old, expired `cf_clearance`
    /// must not count as passing: only a value the site sets during this visit does.
    @ObservationIgnored private var staleClearances: Set<String> = []

    func watchClearance(host: String) async {
        let existing = await WKWebsiteDataStore.default().httpCookieStore.allCookies()
        staleClearances = ClearanceCheck.values(in: existing, host: host)
        clearanceHost = host
        let observer = ClearanceObserver { [weak self] in Task { await self?.checkClearance() } }
        cookieObserver = observer
        WKWebsiteDataStore.default().httpCookieStore.add(observer)
    }

    func stopWatching() {
        if let cookieObserver {
            WKWebsiteDataStore.default().httpCookieStore.remove(cookieObserver)
        }
        cookieObserver = nil
    }

    /// Looks for the clearance cookie and copies it to the sources the moment it appears.
    func checkClearance() async {
        guard let host = clearanceHost, !clearancePassed else { return }
        let cookies = await WKWebsiteDataStore.default().httpCookieStore.allCookies()
        guard ClearanceCheck.hasNewClearance(in: cookies, host: host, stale: staleClearances) else { return }
        await CookieSync.fromWebView(host: nil)
        clearancePassed = true
    }
}

/// The Cloudflare page closes itself once the check passes, but only once per host a minute: when the source is
/// still blocked right after (its requests rejected again), closing would reopen the page at once, over and over.
@MainActor
final class ChallengeLoopGuard {
    static let shared = ChallengeLoopGuard()
    static let window: TimeInterval = 60

    private var lastAutoClose: [String: Date] = [:]

    func mayAutoClose(host: String, now: Date) -> Bool {
        if let last = lastAutoClose[host], now.timeIntervalSince(last) < Self.window {
            return false
        }
        lastAutoClose[host] = now
        return true
    }
}

/// Whether the browser holds a clearance it did not have when the check opened.
enum ClearanceCheck {
    static func values(in cookies: [HTTPCookie], host: String) -> Set<String> {
        Set(cookies.filter {
            $0.name == CloudflareChallenge.clearanceCookie && CookieSync.matches($0.domain, host: host)
        }.map(\.value))
    }

    static func hasNewClearance(in cookies: [HTTPCookie], host: String, stale: Set<String>) -> Bool {
        !values(in: cookies, host: host).subtracting(stale).isEmpty
    }
}

/// Tells the model when the browser's cookies change.
private final class ClearanceObserver: NSObject, WKHTTPCookieStoreObserver {
    let changed: @MainActor () -> Void

    init(changed: @escaping @MainActor () -> Void) {
        self.changed = changed
    }

    func cookiesDidChange(in _: WKHTTPCookieStore) {
        Task { @MainActor in changed() }
    }
}

/// "Waiting for the check" until the clearance cookie arrives, then "Check passed".
private struct CheckStatusBanner: View {
    let passed: Bool

    var body: some View {
        HStack(spacing: 8) {
            if passed {
                Image(systemName: "checkmark.seal.fill").foregroundStyle(.green)
                Text("Check passed")
            } else {
                ProgressView().controlSize(.small)
                Text("Complete the check on the page")
            }
        }
        .font(.footnote.weight(.semibold))
        .padding(.horizontal, 14)
        .padding(.vertical, 9)
        .background(.regularMaterial, in: Capsule())
        .shadow(color: .black.opacity(0.15), radius: 6, y: 2)
        .accessibilityElement(children: .combine)
    }
}

private struct WebViewRepresentable: UIViewRepresentable {
    let url: URL
    let model: WebViewModel

    func makeCoordinator() -> Coordinator {
        Coordinator(model: model)
    }

    func makeUIView(context: Context) -> WKWebView {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .default()
        let webView = WKWebView(frame: .zero, configuration: configuration)
        // The WebView keeps its own User-Agent; the sources adopt it after a check is passed here.
        webView.allowsBackForwardNavigationGestures = true
        webView.navigationDelegate = context.coordinator
        model.webView = webView
        model.observations = [
            webView.observe(\.title) { view, _ in MainActor.assumeIsolated { model.title = view.title ?? "" } },
            webView.observe(\.estimatedProgress) { view, _ in
                MainActor.assumeIsolated { model.progress = view.estimatedProgress }
            },
            webView.observe(\.canGoBack) { view, _ in MainActor.assumeIsolated { model.canGoBack = view.canGoBack } },
            webView.observe(\.canGoForward) { view, _ in
                MainActor.assumeIsolated { model.canGoForward = view.canGoForward }
            },
            webView.observe(\.url) { view, _ in MainActor.assumeIsolated { model.currentURL = view.url } },
        ]
        Task {
            await CookieSync.toWebView(for: url)
            webView.load(URLRequest(url: url))
        }
        return webView
    }

    func updateUIView(_: WKWebView, context _: Context) {}

    @MainActor
    final class Coordinator: NSObject, WKNavigationDelegate {
        let model: WebViewModel

        init(model: WebViewModel) {
            self.model = model
        }

        func webView(_ webView: WKWebView, didCommit _: WKNavigation!) {
            guard model.userAgent == nil else { return }
            Task {
                model.userAgent = try? await webView.evaluateJavaScript("navigator.userAgent") as? String
            }
        }
    }
}
