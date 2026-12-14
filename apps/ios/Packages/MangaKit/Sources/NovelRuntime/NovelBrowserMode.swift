import Foundation
import SourceRuntime

// Browser mode (docs/NOVELS_PLAN.md, "Browser mode"): for hosts whose check is tied to the browser, a plugin's
// requests run as `fetch` inside a hidden web view. Everything that is a decision or a data format lives here and is
// tested; the web view itself (App/Novels/WebViewNovelBrowser.swift) only runs the script and returns its answer.

/// One request for the browser: what the page's `fetch` needs.
public struct NovelBrowserRequest: Sendable, Equatable {
    public var url: URL
    public var method: String
    /// Only headers a page may set (`BrowserRoute.browserHeaders`); Cookie, Host and Content-Length stay the browser's.
    public var headers: [String: String]
    public var bodyBase64: String?
    /// Sent as the page's referrer, only when it is on the page's origin.
    public var referrer: String?
    public var timeout: Duration
    public var maxBytes: Int

    public init(
        url: URL,
        method: String = "GET",
        headers: [String: String] = [:],
        bodyBase64: String? = nil,
        referrer: String? = nil,
        timeout: Duration = NovelBrowserMode.requestTimeout,
        maxBytes: Int = NovelBrowserMode.maxResponseBytes
    ) {
        self.url = url
        self.method = method
        self.headers = headers
        self.bodyBase64 = bodyBase64
        self.referrer = referrer
        self.timeout = timeout
        self.maxBytes = maxBytes
    }
}

public enum NovelBrowserError: Error, Equatable, Sendable, LocalizedError {
    /// The hidden page itself is behind the check (its clearance is gone): the user passes it again.
    case check(url: URL)
    case tooLarge
    case timedOut
    case failed(String)

    public var errorDescription: String? {
        switch self {
        case let .check(url): "\(url.host ?? "The site") is showing a browser check."
        case .tooLarge: "The response is larger than 20 MB, which browser mode does not carry."
        case .timedOut: "The browser did not answer in time."
        case let .failed(reason): "The browser request failed: \(reason)"
        }
    }
}

/// Runs one request inside the hidden page of its host. The app implements it with WebKit.
public protocol NovelBrowserFetching: Sendable {
    /// `parkedAt` is the address the host's page waits on (the one that showed the check, else the host's origin).
    /// Throws `NovelBrowserError`.
    func fetch(_ request: NovelBrowserRequest, host: String, parkedAt: URL, userAgent: String?) async throws
        -> NovelHTTPResponse
}

/// Downloads a book file with the browser's own download API, with its cookies and User-Agent, to `destination`.
public protocol NovelBrowserDownloading: Sendable {
    /// Returns the final address and the last status. `check` runs on every redirect hop's address and throws to
    /// refuse it. Writes at most `maxBytes` (more throws `NovelBookFileError.tooLarge`).
    func download( // swiftlint:disable:this function_parameter_count
        _ request: URLRequest,
        host: String,
        userAgent: String?,
        destination: URL,
        maxBytes: Int64,
        check: @escaping @Sendable (URL) async throws -> Void,
        progress: @escaping @Sendable (NovelBookFileProgress) -> Void
    ) async throws -> NovelBrowserDownloadResult

    /// Loads `request`'s address like a browser tab and lets its scripts, meta refreshes and redirects run (a check or
    /// a waiting page that counts down), up to `timeout`. The first answer that is a file (an attachment or a type the
    /// view cannot show) is downloaded by the web view itself, with its cookies and User-Agent, to `destination`.
    /// Throws `NovelBookFileError.webPage` when the page never hands over a file.
    func downloadThroughPage( // swiftlint:disable:this function_parameter_count
        _ request: URLRequest,
        host: String,
        userAgent: String?,
        destination: URL,
        maxBytes: Int64,
        timeout: Duration,
        check: @escaping @Sendable (URL) async throws -> Void,
        progress: @escaping @Sendable (NovelBookFileProgress) -> Void
    ) async throws -> NovelBrowserDownloadResult

    /// Like `downloadThroughPage`, but the web view only finds the file: at the first answer that is a file it
    /// cancels that load and returns its address, the cookies the web view holds for it and its User-Agent. The
    /// caller downloads the file natively from there. nil when this downloader cannot (the caller falls back to
    /// `downloadThroughPage`). `progress` gets `.waiting(seconds:)` about once a second. Throws
    /// `NovelBookFileError.webPage` when no file shows up in `timeout`.
    func findGrant( // swiftlint:disable:this function_parameter_count
        _ request: URLRequest,
        host: String,
        userAgent: String?,
        timeout: Duration,
        check: @escaping @Sendable (URL) async throws -> Void,
        progress: @escaping @Sendable (NovelBookFileProgress) -> Void
    ) async throws -> NovelBrowserGrant?
}

/// What the web view learned at a file answer: where the file is and how the web view asked for it.
public struct NovelBrowserGrant: Sendable, Equatable {
    public var url: URL
    public var userAgent: String?
    /// A ready `Cookie` header value of the cookies the web view holds for `url`; nil when it holds none.
    public var cookieHeader: String?
    public var status: Int

    public init(url: URL, userAgent: String?, cookieHeader: String?, status: Int = 200) {
        self.url = url
        self.userAgent = userAgent
        self.cookieHeader = cookieHeader
        self.status = status
    }
}

public extension NovelBrowserDownloading {
    func findGrant( // swiftlint:disable:this function_parameter_count
        _: URLRequest,
        host _: String,
        userAgent _: String?,
        timeout _: Duration,
        check _: @escaping @Sendable (URL) async throws -> Void,
        progress _: @escaping @Sendable (NovelBookFileProgress) -> Void
    ) async throws -> NovelBrowserGrant? {
        nil
    }

    func downloadThroughPage( // swiftlint:disable:this function_parameter_count
        _: URLRequest,
        host: String,
        userAgent _: String?,
        destination _: URL,
        maxBytes _: Int64,
        timeout _: Duration,
        check _: @escaping @Sendable (URL) async throws -> Void,
        progress _: @escaping @Sendable (NovelBookFileProgress) -> Void
    ) async throws -> NovelBrowserDownloadResult {
        throw NovelBookFileError.webPage(host: host, status: 200)
    }
}

/// Whether a navigation answer is a file for the web view to download rather than a page to show.
public enum NovelBrowserFileResponse {
    public static func isFile(contentDisposition: String?, canShowMIMEType: Bool, mimeType: String?) -> Bool {
        if contentDisposition?.lowercased().contains("attachment") == true {
            return true
        }
        let mime = mimeType?.lowercased() ?? ""
        if ["application/epub+zip", "application/pdf", "application/x-mobipocket-ebook"].contains(mime) {
            return true
        }
        return !canShowMIMEType
    }
}

public struct NovelBrowserDownloadResult: Sendable, Equatable {
    public var status: Int
    public var finalURL: URL
    /// The response said it was a browser check (a header), whatever the body is.
    public var isCheckHeader: Bool

    public init(status: Int, finalURL: URL, isCheckHeader: Bool = false) {
        self.status = status
        self.finalURL = finalURL
        self.isCheckHeader = isCheckHeader
    }
}

/// Lets a check pass by itself: loads `url` in the hidden web view and waits up to `timeout` for a page that is no
/// longer a check (title and body, or a new cookie for the host). It never clicks, types or solves anything. On
/// success the browser's cookies are already in the app's store. The app implements it with WebKit.
public protocol NovelBrowserSettling: Sendable {
    func settle(url: URL, host: String, userAgent: String?, timeout: Duration) async -> Bool
    /// Like `settle`, for a book file's own address: the page may be a check or a waiting page that counts down and
    /// then hands over the file. Passes when the web view is handed the file (or a clearance cookie arrives); gives
    /// up per `NovelFileWait`, not when the page merely finishes loading.
    func settleFile(url: URL, host: String, userAgent: String?, timeout: Duration) async -> Bool
}

public extension NovelBrowserSettling {
    func settleFile(url: URL, host: String, userAgent: String?, timeout: Duration) async -> Bool {
        await settle(url: url, host: host, userAgent: userAgent, timeout: timeout)
    }
}

/// When to stop waiting for a book file behind a waiting page (Android: `grant`). A finished page that stays the same
/// for `stillLimit` with no check markers is a plain page, not a file; a changing page (a countdown) keeps waiting.
public struct NovelFileWait: Sendable {
    public static let total: Duration = .seconds(45)
    public static let stillLimit: Duration = .seconds(15)

    private var lastText: String?
    private var stillSince: ContinuousClock.Instant

    public init(start: ContinuousClock.Instant = .now) {
        stillSince = start
    }

    /// Feed each poll. True when the wait should end without a file.
    public mutating func shouldGiveUp(text: String, finished: Bool, now: ContinuousClock.Instant = .now) -> Bool {
        if text != lastText {
            lastText = text
            stillSince = now
            return false
        }
        return finished && now - stillSince >= Self.stillLimit && !NovelBrowserMode.hasCheckMarkers(text)
    }
}

public enum NovelBrowserMode {
    /// How long a check gets to pass by itself before the visible window is shown.
    public static let settleTimeout: Duration = .seconds(15)
    /// After a check did not pass by itself, the host is not tried again for this long (the user sees the window).
    public static let settleCooldown: TimeInterval = 120
    public static let requestTimeout: Duration = .seconds(60)
    public static let maxResponseBytes = 20 * 1024 * 1024
    public static let idleLifetime: Duration = .seconds(300)
    /// How long a solved check counts as "just solved" for entering browser mode.
    public static let solvedWindow: TimeInterval = 30 * 60

    /// The page's `fetch` for a plugin's request: forbidden headers dropped, the referrer kept, the body as base64.
    public static func request(
        for request: NovelHTTPRequest,
        timeout: Duration = requestTimeout,
        maxBytes: Int = maxResponseBytes
    ) -> NovelBrowserRequest? {
        guard let url = URL(string: request.url) else { return nil }
        let method = request.method.uppercased()
        let hasBody = method != "GET" && method != "HEAD"
        let referrer = request.headers.first { $0.key.lowercased() == "referer" }?.value
        return NovelBrowserRequest(
            url: url,
            method: method,
            headers: BrowserRoute.browserHeaders(request.headers),
            bodyBase64: hasBody ? request.body?.base64EncodedString() : nil,
            referrer: referrer,
            timeout: timeout,
            maxBytes: maxBytes
        )
    }

    /// Whether a response is a browser check (Cloudflare, DDoS-Guard and look-alikes): the same signs the runtime
    /// looks for, so a check in the browser's answer is reported like one from the direct client.
    public static func looksLikeCheck(status: Int, headers: [String: String], body: Data) -> Bool {
        if headers["cf-mitigated"]?.lowercased() == "challenge" {
            return true
        }
        // A hard block ("Sorry, you have been blocked") also says "attention required", but nothing passes it.
        if CloudflareChallenge.isBlockPage(headers: headers, body: body) {
            return false
        }
        guard [403, 429, 503].contains(status) || status == 200 else { return false }
        let head = (String(bytes: body.prefix(8192), encoding: .utf8) ?? "").lowercased()
        let marks = ["just a moment", "cf-chl", "challenge-platform", "ddos-guard", "enable javascript and cookies"]
        if [403, 429, 503].contains(status) {
            return marks.contains { head.contains($0) } || head.contains("attention required")
        }
        // A 200 with the interstitial's own title.
        return head.contains("<title>just a moment") || head.contains("<title>ddos-guard")
    }

    /// Check wording in a page's visible text (the title is not needed): a waiting page with these is not "plain".
    public static func hasCheckMarkers(_ text: String) -> Bool {
        pageIsCheck(title: "", text: text) || text.lowercased().contains("just a moment")
    }

    /// Whether a loaded page is still a check, from its title and the start of its text. The settle wait watches this.
    public static func pageIsCheck(title: String, text: String) -> Bool {
        let title = title.lowercased()
        let titles = [
            "just a moment",
            "attention required",
            "ddos-guard",
            "checking your browser",
            "one moment",
            "un instant",
            "bot verification",
            "you are being redirected",
            "security check",
        ]
        if titles.contains(where: { title.contains($0) }) {
            return true
        }
        let head = String(text.prefix(2000)).lowercased()
        let marks = [
            "checking your browser",
            "verify you are human",
            "enable javascript and cookies",
            "ddos-guard",
            "performing a security check",
            "needs to review the security of your connection",
        ]
        return marks.contains { head.contains($0) }
    }

    /// Cookies a check hands out when it passes (not the analytics-style ones sites set on any visit).
    public static func isClearanceCookie(_ name: String) -> Bool {
        let name = name.lowercased()
        return name == "cf_clearance" || name.hasPrefix("__ddg") || name.hasPrefix("ddg")
    }

    /// The answer a plugin gets when the browser shows the check: the runtime names it a challenge at `url`.
    public static func checkResponse(url: URL) -> NovelHTTPResponse {
        NovelHTTPResponse(
            status: 403,
            url: url.absoluteString,
            headers: ["content-type": "text/html"],
            body: Data("<title>Just a moment...</title>".utf8)
        )
    }

    /// Whether the browser holds a cookie the app had not seen (name and value): the user passed a check.
    public static func hasNewCookie(browser: [(name: String, value: String)], known: [(name: String, value: String)])
        -> Bool {
        let seen = Set(known.map { "\($0.name)=\($0.value)" })
        return browser.contains { !seen.contains("\($0.name)=\($0.value)") }
    }

    /// Reads the page script's answer: `{ok, status, url, headers, bodyBase64}` or `{ok: false, error}`.
    public static func decode( // swiftlint:disable:this cyclomatic_complexity
        _ value: Any?,
        maxBytes: Int = maxResponseBytes
    ) throws -> NovelHTTPResponse {
        guard let object = value as? [String: Any] else { throw NovelBrowserError.failed("no answer from the page") }
        guard object["ok"] as? Bool == true else {
            switch object["error"] as? String {
            case "timeout": throw NovelBrowserError.timedOut
            case "tooLarge": throw NovelBrowserError.tooLarge
            case let reason?: throw NovelBrowserError.failed(reason)
            case nil: throw NovelBrowserError.failed("unknown error")
            }
        }
        guard let status = (object["status"] as? NSNumber)?.intValue, status > 0,
              let encoded = object["bodyBase64"] as? String
        else { throw NovelBrowserError.failed("unreadable answer from the page") }
        // Reject before decoding: base64 is 4 characters per 3 bytes.
        if encoded.utf8.count / 4 * 3 > maxBytes + 3 {
            throw NovelBrowserError.tooLarge
        }
        guard let body = Data(base64Encoded: encoded) else {
            throw NovelBrowserError.failed("unreadable answer from the page")
        }
        if body.count > maxBytes {
            throw NovelBrowserError.tooLarge
        }
        var headers: [String: String] = [:]
        for (name, header) in object["headers"] as? [String: Any] ?? [:] {
            if let text = header as? String {
                headers[name.lowercased()] = text
            }
        }
        return NovelHTTPResponse(
            status: status,
            url: object["url"] as? String ?? "",
            headers: headers,
            body: body
        )
    }
}

/// Per-device browser-mode state (not in backup or sync): which hosts are on, which hosts each plugin asked, where a
/// check was shown, and which hosts the user just passed a check for.
///
/// `@unchecked` because `UserDefaults` is not marked `Sendable`; it is thread-safe, and the state is behind a lock.
public final class NovelBrowserHosts: @unchecked Sendable {
    public static let shared = NovelBrowserHosts(defaults: .standard)

    private static let enabledKey = "novel_browser_hosts"
    private static let usedKey = "novel_browser_used_hosts"
    private static let usedLimit = 8

    private let defaults: UserDefaults?
    private let lock = NSLock()
    private var enabled: Set<String>
    private var used: [String: [String]]
    private var checks: [String: URL] = [:]
    private var solved: [String: Date] = [:]
    private var settleFailed: [String: Date] = [:]

    /// - Parameter defaults: where the state is saved; nil keeps it in memory (tests).
    public init(defaults: UserDefaults? = nil) {
        self.defaults = defaults
        enabled = Set(defaults?.stringArray(forKey: Self.enabledKey) ?? [])
        used = defaults?.dictionary(forKey: Self.usedKey) as? [String: [String]] ?? [:]
    }

    private static func normalized(_ host: String) -> String {
        host.lowercased()
    }

    public func isOn(_ host: String) -> Bool {
        lock.withLock { enabled.contains(Self.normalized(host)) }
    }

    public func setOn(_ on: Bool, host: String) {
        let host = Self.normalized(host)
        guard !host.isEmpty else { return }
        let snapshot: [String]? = lock.withLock {
            let changed = on ? enabled.insert(host).inserted : enabled.remove(host) != nil
            return changed ? enabled.sorted() : nil
        }
        if let snapshot {
            defaults?.set(snapshot, forKey: Self.enabledKey)
        }
    }

    /// Hosts a plugin requested (most recent first, at most 8): the list its Settings offers a switch for.
    public func noteUsed(host: String, plugin: String) {
        let host = Self.normalized(host)
        guard !host.isEmpty else { return }
        let snapshot: [String: [String]]? = lock.withLock {
            var list = used[plugin] ?? []
            guard list.first != host else { return nil }
            list.removeAll { $0 == host }
            list.insert(host, at: 0)
            used[plugin] = Array(list.prefix(Self.usedLimit))
            return used
        }
        if let snapshot {
            defaults?.set(snapshot, forKey: Self.usedKey)
        }
    }

    public func usedHosts(plugin: String) -> [String] {
        lock.withLock { used[plugin] ?? [] }
    }

    /// Forgets the plugin's hosts and turns browser mode off for them (the plugin was removed).
    public func clear(plugin: String) {
        let hosts = lock.withLock { used[plugin] ?? [] }
        for host in hosts {
            setOn(false, host: host)
        }
        let snapshot: [String: [String]] = lock.withLock {
            used[plugin] = nil
            return used
        }
        defaults?.set(snapshot, forKey: Self.usedKey)
    }

    /// The address that showed the check, where the host's page parks.
    public func noteCheck(host: String, url: URL) {
        lock.withLock { checks[Self.normalized(host)] = url }
    }

    public func checkURL(host: String) -> URL? {
        lock.withLock { checks[Self.normalized(host)] }
    }

    /// A check on `host` did not pass by itself.
    public func noteSettleFailed(host: String, now: Date = Date()) {
        lock.withLock { settleFailed[Self.normalized(host)] = now }
    }

    /// Whether letting a check pass by itself is worth a try now (not just after one failed).
    public func mayTrySettling(host: String, now: Date = Date()) -> Bool {
        lock.withLock {
            guard let at = settleFailed[Self.normalized(host)] else { return true }
            return now.timeIntervalSince(at) > NovelBrowserMode.settleCooldown
        }
    }

    /// The user closed the check window with a new cookie for `host`.
    public func noteSolved(host: String, now: Date = Date()) {
        lock.withLock { solved[Self.normalized(host)] = now }
    }

    /// Whether a check was just solved for `host`, without using it up.
    public func hasSolved(host: String, now: Date = Date()) -> Bool {
        lock.withLock {
            guard let at = solved[Self.normalized(host)] else { return false }
            return now.timeIntervalSince(at) <= NovelBrowserMode.solvedWindow
        }
    }

    /// Whether a check was just solved for `host`; reading it uses it up, so one solved check enters browser mode
    /// once, and a later check that shows again is a plain challenge.
    public func takeSolved(host: String, now: Date = Date()) -> Bool {
        lock.withLock {
            guard let at = solved.removeValue(forKey: Self.normalized(host)) else { return false }
            return now.timeIntervalSince(at) <= NovelBrowserMode.solvedWindow
        }
    }
}

/// Runs the operations of one host one at a time, in the order they ask.
public actor NovelHostGate {
    private var busy: Set<String> = []
    private var waiting: [String: [CheckedContinuation<Void, Never>]] = [:]

    public init() {}

    public func run<T: Sendable>(host: String, _ operation: @Sendable () async throws -> T) async rethrows -> T {
        await enter(host)
        defer { leave(host) }
        return try await operation()
    }

    private func enter(_ host: String) async {
        if busy.insert(host).inserted {
            return
        }
        await withCheckedContinuation { waiting[host, default: []].append($0) }
    }

    private func leave(_ host: String) {
        if var queue = waiting[host], !queue.isEmpty {
            let next = queue.removeFirst()
            waiting[host] = queue.isEmpty ? nil : queue
            next.resume()
        } else {
            busy.remove(host)
        }
    }
}

/// What the manager gives each plugin's transport: the browser side of browser mode.
public struct NovelBrowserSupport: Sendable {
    public var hosts: NovelBrowserHosts
    public var fetcher: any NovelBrowserFetching
    public var downloader: (any NovelBrowserDownloading)?
    /// Lets a check pass by itself before the visible window is shown; nil skips the attempt.
    public var settler: (any NovelBrowserSettling)?
    /// Hosts that never go through the browser (the user's own book servers).
    public var excluded: @Sendable (String) -> Bool
    public var networkGuard: NetworkGuard
    public var userAgents: WebViewUserAgents?
    public var gate = NovelHostGate()

    public init(
        hosts: NovelBrowserHosts = .shared,
        fetcher: any NovelBrowserFetching,
        downloader: (any NovelBrowserDownloading)? = nil,
        settler: (any NovelBrowserSettling)? = nil,
        excluded: @escaping @Sendable (String) -> Bool = { _ in false },
        networkGuard: NetworkGuard = NetworkGuard(),
        userAgents: WebViewUserAgents? = .shared
    ) {
        self.hosts = hosts
        self.fetcher = fetcher
        self.downloader = downloader
        self.settler = settler
        self.excluded = excluded
        self.networkGuard = networkGuard
        self.userAgents = userAgents
    }

    /// Lets the check at `url` pass by itself. False when it did not (or there is no web view, or one just failed).
    public func settleCheck(at url: URL, host: String, forFile: Bool = false) async -> Bool {
        guard let settler, !excluded(host), hosts.mayTrySettling(host: host) else { return false }
        let agent = userAgents?.userAgent(forHost: host)
        let passed = if forFile {
            await settler.settleFile(url: url, host: host, userAgent: agent, timeout: NovelFileWait.total)
        } else {
            await settler.settle(url: url, host: host, userAgent: agent, timeout: NovelBrowserMode.settleTimeout)
        }
        if !passed {
            hosts.noteSettleFailed(host: host)
        }
        return passed
    }

    /// Whether a request to `host` goes through the browser: it is on, and not a book server.
    public func routes(_ host: String) -> Bool {
        hosts.isOn(host) && !excluded(host)
    }
}

/// A plugin's transport with browser mode: direct requests as before; a host that is on goes through its hidden page;
/// a host that shows the check right after the user solved one enters browser mode and the request is repeated there.
public struct NovelBrowserTransport: NovelHTTPTransport {
    private let direct: any NovelHTTPTransport
    private let support: NovelBrowserSupport
    private let pluginID: String
    private let timeout: Duration

    public init(
        direct: any NovelHTTPTransport,
        support: NovelBrowserSupport,
        pluginID: String,
        timeout: Duration = NovelBrowserMode.requestTimeout
    ) {
        self.direct = direct
        self.support = support
        self.pluginID = pluginID
        self.timeout = timeout
    }

    public func send(_ request: NovelHTTPRequest) async throws -> NovelHTTPResponse {
        guard let url = URL(string: request.url), let host = url.host(percentEncoded: false)?.lowercased() else {
            return try await direct.send(request)
        }
        support.hosts.noteUsed(host: host, plugin: pluginID)
        if support.routes(host) {
            return try await viaBrowser(request, url: url, host: host)
        }
        let response = try await direct.send(request)
        guard !support.excluded(host), isCheck(response, host: host) else { return response }
        let shown = URL(string: response.url) ?? url
        support.hosts.noteCheck(host: host, url: shown)
        // Most checks are a script that passes without a click when a browser runs it: let it, unseen.
        if await support.settleCheck(at: shown, host: host) {
            let again = try await direct.send(request)
            if !isCheck(again, host: host) {
                return again
            }
            // The cookie does not carry over to the app's client: this host needs the browser itself.
            support.hosts.setOn(true, host: host)
            return try await viaBrowser(request, url: url, host: host, mayRetry: false)
        }
        // The check shows again right after the user solved it: the cookie does not carry over, so this host
        // needs the browser itself.
        guard support.hosts.takeSolved(host: host) else { return response }
        support.hosts.setOn(true, host: host)
        return try await viaBrowser(request, url: url, host: host)
    }

    /// A check by the runtime's signs, or (right after the user passed a check for the host) any check page: a
    /// non-Cloudflare protection page that the cookie did not get past.
    private func isCheck(_ response: NovelHTTPResponse, host: String) -> Bool {
        Self.isCheck(response)
            || (support.hosts.hasSolved(host: host)
                && NovelBrowserMode.isCheckPage(
                    status: response.status,
                    headers: response.headers,
                    body: response.body
                ))
    }

    static func isCheck(_ response: NovelHTTPResponse) -> Bool {
        NovelBrowserMode.looksLikeCheck(status: response.status, headers: response.headers, body: response.body)
    }

    private func viaBrowser(
        _ request: NovelHTTPRequest,
        url: URL,
        host: String,
        mayRetry: Bool = true
    ) async throws -> NovelHTTPResponse {
        do {
            try await support.networkGuard.check(url)
        } catch {
            throw NovelBrowserError.failed((error as? LocalizedError)?.errorDescription ?? "\(error)")
        }
        guard let browserRequest = NovelBrowserMode.request(for: request, timeout: timeout) else {
            throw NovelBrowserError.failed("not a valid URL")
        }
        let parked = support.hosts.checkURL(host: host) ?? NovelBrowserMode.origin(of: url) ?? url
        let userAgent = support.userAgents?.userAgent(forHost: host)
        let fetcher = support.fetcher
        let timeout = timeout
        let response: NovelHTTPResponse
        do {
            response = try await support.gate.run(host: host) {
                try await Self.withTimeout(timeout + min(timeout / 10, .seconds(5))) {
                    try await fetcher.fetch(browserRequest, host: host, parkedAt: parked, userAgent: userAgent)
                }
            }
        } catch let NovelBrowserError.check(shown) {
            support.hosts.noteCheck(host: host, url: shown)
            if mayRetry, await support.settleCheck(at: shown, host: host) {
                return try await viaBrowser(request, url: url, host: host, mayRetry: false)
            }
            return NovelBrowserMode.checkResponse(url: shown)
        }
        // The page followed redirects itself, so the guard sees the address it ended on.
        if let final = URL(string: response.url), final != url {
            do {
                try await support.networkGuard.check(final)
            } catch {
                throw NovelBrowserError.failed((error as? LocalizedError)?.errorDescription ?? "\(error)")
            }
        }
        if Self.isCheck(response), let shown = URL(string: response.url) {
            support.hosts.noteCheck(host: host, url: shown)
            if mayRetry, await support.settleCheck(at: shown, host: host) {
                return try await viaBrowser(request, url: url, host: host, mayRetry: false)
            }
        }
        return response
    }

    /// `operation`, or `NovelBrowserError.timedOut` when it takes longer than `limit`.
    static func withTimeout<T: Sendable>(
        _ limit: Duration,
        _ operation: @escaping @Sendable () async throws -> T
    ) async throws -> T {
        try await withThrowingTaskGroup(of: T.self) { group in
            group.addTask { try await operation() }
            group.addTask {
                try await Task.sleep(for: limit)
                throw NovelBrowserError.timedOut
            }
            defer { group.cancelAll() }
            guard let first = try await group.next() else { throw NovelBrowserError.timedOut }
            return first
        }
    }
}

public extension NovelBrowserMode {
    /// `scheme://host[:port]/`.
    static func origin(of url: URL) -> URL? {
        BrowserRoute.origin(of: url)
    }
}
