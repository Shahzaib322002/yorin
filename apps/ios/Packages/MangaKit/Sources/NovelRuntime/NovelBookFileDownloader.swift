import Foundation
import NovelCore
import SourceRuntime

/// Why a book-file download failed (docs/NOVELS_PLAN.md, "Book files", behaviour 4).
public enum NovelBookFileError: Error, Sendable, Hashable, LocalizedError {
    /// The address, name or a redirect hop is not allowed (local network, wrong scheme, too many redirects).
    case refused(String)
    /// A non-2xx answer.
    case http(status: Int)
    /// A browser check page.
    case challenge
    case tooLarge
    /// The final answer is a web page (a sign-in, a check, a waiting page), not the book.
    case webPage(host: String, status: Int)
    /// A ZIP that is not a book.
    case archive
    /// Bytes that match no format.
    case unknownFormat
    case cancelled
    case storage(String)

    /// A check or a web page where the file should be: worth loading the address in the web view.
    var isPageInsteadOfFile: Bool {
        switch self {
        case .challenge, .webPage: true
        default: false
        }
    }

    public var errorDescription: String? {
        switch self {
        case let .refused(reason): "The file address is not allowed: \(reason)."
        case let .http(status): "The source answered \(status) for the file."
        case .challenge: "The source is showing a browser check. Open its site in WebView to pass it, then try again."
        case .tooLarge: "The file is larger than 500 MB."
        case let .webPage(host, status):
            "The site sent a web page instead of the book (\(host), HTTP \(status)). It may be a waiting page, a "
                + "sign-in or a check: open the novel's page in the browser and try again."
        case .archive: "The file is an archive that is not a book."
        case .unknownFormat: "Unknown file type."
        case .cancelled: "The download was cancelled."
        case let .storage(message): message
        }
    }
}

/// Bytes received so far and the total, when the server said.
public struct NovelBookFileProgress: Sendable, Hashable {
    public var bytes: Int64
    public var total: Int64?
    /// Set while the site's waiting page counts down and no file flows yet: whole seconds waited so far. The row shows
    /// "Waiting for the site…" instead of a byte count.
    public var waitingSeconds: Int?

    public init(bytes: Int64, total: Int64?, waitingSeconds: Int? = nil) {
        self.bytes = bytes
        self.total = total
        self.waitingSeconds = waitingSeconds
    }

    /// The state "waiting for the site": no bytes, the seconds so far.
    public static func waiting(seconds: Int) -> NovelBookFileProgress {
        NovelBookFileProgress(bytes: 0, total: nil, waitingSeconds: max(0, seconds))
    }

    public var fraction: Double? {
        guard let total, total > 0 else { return nil }
        return min(1, Double(bytes) / Double(total))
    }
}

/// A finished download: a verified temporary file and the format its content showed.
public struct NovelDownloadedBook: Sendable, Hashable {
    public var url: URL
    public var format: BookFileDetector.Format

    public init(url: URL, format: BookFileDetector.Format) {
        self.url = url
        self.format = format
    }
}

/// Downloads a plugin's book file natively, never through JavaScript: a `URLSession` download task to a temporary file,
/// with the entry's headers, the site's cookies (sent only to the site's host and its subdomains), a `Referer` of the
/// site, the network guard on the URL and on every redirect hop (followed by hand, at most 5), `authorization` dropped
/// on a hop to another origin, a 500 MiB cap and the format detection. When the plugin has `resolveBookFile`, it runs
/// first, every time. The result is a verified temporary file that the caller moves into place; every failure, a
/// cancel included, leaves no file behind.
public struct NovelBookFileDownloader: Sendable {
    public static let maxBytes: Int64 = 524_288_000
    public static let maxRedirects = 5

    private let networkGuard: NetworkGuard
    /// Runs on the start address and every hop; the network guard unless a test replaces it.
    private let urlCheck: @Sendable (URL) async throws -> Void
    private let cookieStorage: HTTPCookieStorage
    private let userAgents: WebViewUserAgents?
    private let directory: URL
    private let configuration: @Sendable () -> URLSessionConfiguration
    private let maxBytes: Int64
    private let browser: NovelBrowserSupport?

    public init(
        networkGuard: NetworkGuard = NetworkGuard(),
        cookieStorage: HTTPCookieStorage = .shared,
        userAgents: WebViewUserAgents? = .shared,
        directory: URL = NovelBookFileDownloader.defaultDirectory,
        maxBytes: Int64 = NovelBookFileDownloader.maxBytes,
        browser: NovelBrowserSupport? = nil,
        urlCheck: (@Sendable (URL) async throws -> Void)? = nil,
        configuration: @escaping @Sendable () -> URLSessionConfiguration = NovelBookFileDownloader.defaultConfiguration
    ) {
        self.browser = browser
        self.networkGuard = networkGuard
        self.urlCheck = urlCheck ?? { try await networkGuard.check($0) }
        self.cookieStorage = cookieStorage
        self.userAgents = userAgents
        self.directory = directory
        self.maxBytes = maxBytes
        self.configuration = configuration
    }

    /// `Caches/novel-bookfiles`: temporary files live here until they are moved or removed.
    public static let defaultDirectory: URL = (FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)
        .first ?? FileManager.default.temporaryDirectory).appendingPathComponent("novel-bookfiles", isDirectory: true)

    public static func defaultConfiguration() -> URLSessionConfiguration {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.httpShouldSetCookies = false
        configuration.httpCookieAcceptPolicy = .never
        configuration.urlCache = nil
        configuration.timeoutIntervalForRequest = 60
        return configuration
    }

    /// Removes temporary files a crash or an exit left behind. Call at launch, before any download starts.
    public static func removeStaleFiles(in directory: URL = NovelBookFileDownloader.defaultDirectory) {
        try? FileManager.default.removeItem(at: directory)
    }

    /// Downloads `candidate` for a plugin whose site is `site`. `resolve` (the plugin's `resolveBookFile`) runs first,
    /// every time and never cached; an error there, a browser check included, is thrown (the caller offers the check,
    /// the
    /// listed candidate is not a stand-in). Returns a temporary
    /// file whose content was detected; the caller owns it from then on.
    public func download(
        _ candidate: NovelBookFile,
        site declaredSite: String,
        resolve: (@Sendable (NovelBookFile) async throws -> NovelBookFile)? = nil,
        effectiveSite: (@Sendable (NovelBookFile) -> String)? = nil,
        progress: @escaping @Sendable (NovelBookFileProgress) -> Void = { _ in }
    ) async throws -> NovelDownloadedBook {
        var file = candidate
        if let resolve {
            file = try await resolve(candidate)
        }
        // The Referer and the cookie scope follow the site the file really belongs to (a placeholder site gives way).
        let site = effectiveSite?(file) ?? declaredSite
        do {
            return try await downloadOnce(file, site: site, progress: progress)
        } catch let first as NovelBookFileError where first.isPageInsteadOfFile {
            // A check, or a waiting page (200 or not) in place of the file: the web view loads the address, lets the
            // page count down and downloads whatever file it hands over (its cookies, its User-Agent, the final URL).
            guard let browser, let downloader = browser.downloader, let url = URL(string: file.url),
                  let host = url.host(percentEncoded: false), !browser.excluded(host) else { throw first }
            do {
                return try await downloadThroughGrant(
                    file, url: url, host: host, site: site, support: browser, downloader: downloader,
                    progress: progress
                )
            } catch where (error as? NovelBookFileError)?.isPageInsteadOfFile == true {
                // The page did not hand over a file by itself. A check may still pass by itself, and a check the user
                // just solved enters browser mode for this host.
                if case .challenge = first, await browser.settleCheck(at: url, host: host, forFile: true) {
                    return try await downloadOnce(file, site: site, progress: progress)
                }
                if case .challenge = first, browser.hosts.takeSolved(host: host) {
                    browser.hosts.setOn(true, host: host)
                    return try await downloadOnce(file, site: site, progress: progress, forceBrowser: true)
                }
                throw first
            }
        } catch let NovelBookFileError.http(status) where Self.refusesTheApp(status) {
            // 401/403/429 with no check page: the site may only serve its own browser. Once more through the web
            // view's download (its cookies and User-Agent), with the same cap, detection and import.
            guard let browser, browser.downloader != nil, let url = URL(string: file.url),
                  let host = url.host(percentEncoded: false), !browser.excluded(host) else {
                throw NovelBookFileError.http(status: status)
            }
            return try await downloadOnce(file, site: site, progress: progress, forceBrowser: true)
        }
    }

    /// Answers that may mean "not this client" rather than "no such file".
    static func refusesTheApp(_ status: Int) -> Bool {
        [401, 403, 429].contains(status)
    }

    private func downloadOnce(
        _ file: NovelBookFile,
        site: String,
        progress: @escaping @Sendable (NovelBookFileProgress) -> Void,
        forceBrowser: Bool = false
    ) async throws -> NovelDownloadedBook {
        guard let url = URL(string: file.url) else { throw NovelBookFileError.refused("not a valid URL") }
        try await check(url)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        if let browser, let browserDownloader = browser.downloader, let host = url.host(percentEncoded: false),
           forceBrowser || browser.routes(host) {
            return try await downloadInBrowser(
                file, url: url, host: host, site: site, support: browser, downloader: browserDownloader,
                progress: progress
            )
        }
        return try await nativeDownload(file, from: url, start: url, site: site, progress: progress, grant: nil)
    }

    /// The page's waiting is over and the web view was handed the file: download it natively from the address the web
    /// view was given, with the web view's cookies and User-Agent for it, through the same guard, cap and detection.
    /// A web page or a refusal still comes back, the web view downloads the file itself once (the earlier path).
    private func downloadThroughGrant( // swiftlint:disable:this function_parameter_count
        _ file: NovelBookFile,
        url: URL,
        host: String,
        site: String,
        support: NovelBrowserSupport,
        downloader: any NovelBrowserDownloading,
        progress: @escaping @Sendable (NovelBookFileProgress) -> Void
    ) async throws -> NovelDownloadedBook {
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData)
        for (name, value) in BrowserRoute.browserHeaders(file.headers ?? [:]) {
            request.setValue(value, forHTTPHeaderField: name)
        }
        if request.value(forHTTPHeaderField: "Referer") == nil, !site.isEmpty {
            request.setValue(site.hasSuffix("/") ? site : site + "/", forHTTPHeaderField: "Referer")
        }
        let urlCheck = urlCheck
        let hopCheck: @Sendable (URL) async throws -> Void = { hop in
            do {
                try await urlCheck(hop)
            } catch {
                throw NovelBookFileError.refused((error as? LocalizedError)?.errorDescription ?? "\(error)")
            }
        }
        progress(.waiting(seconds: 0))
        guard let grant = try await downloader.findGrant(
            request, host: host, userAgent: support.userAgents?.userAgent(forHost: host),
            timeout: NovelFileWait.total, check: hopCheck, progress: progress
        ) else {
            return try await downloadInBrowser(
                file, url: url, host: host, site: site, support: support, downloader: downloader,
                progress: progress, throughPage: true
            )
        }
        progress(NovelBookFileProgress(bytes: 0, total: nil))
        do {
            return try await nativeDownload(
                file, from: grant.url, start: url, site: site, progress: progress, grant: grant
            )
        } catch let error as NovelBookFileError where error.isPageInsteadOfFile || Self.isRefusal(error) {
            progress(NovelBookFileProgress(bytes: 0, total: nil))
            return try await downloadInBrowser(
                file, url: url, host: host, site: site, support: support, downloader: downloader,
                progress: progress, throughPage: true
            )
        }
    }

    private static func isRefusal(_ error: NovelBookFileError) -> Bool {
        if case let .http(status) = error {
            return refusesTheApp(status)
        }
        return false
    }

    /// The native hop loop from `url`; `grant` adds the web view's cookies and User-Agent. `start` is the book's own
    /// address (an `authorization` header only goes to its origin).
    private func nativeDownload( // swiftlint:disable:this function_parameter_count
        _ file: NovelBookFile,
        from url: URL,
        start: URL,
        site: String,
        progress: @escaping @Sendable (NovelBookFileProgress) -> Void,
        grant: NovelBrowserGrant?
    ) async throws -> NovelDownloadedBook {
        try await check(url)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let siteHost = URL(string: site)?.host(percentEncoded: false)?.lowercased()
        var current = url
        var redirects = 0
        while true {
            try await check(current)
            let session = DownloadSession(
                cookieStorage: cookieStorage,
                siteHost: siteHost,
                maxBytes: maxBytes,
                destination: directory.appendingPathComponent("\(UUID().uuidString).part"),
                progress: progress
            )
            var request = makeRequest(file, at: current, start: start, site: site)
            session.attachCookies(to: &request)
            if let grant {
                if let agent = grant.userAgent, !agent.isEmpty {
                    request.setValue(agent, forHTTPHeaderField: "User-Agent")
                }
                if let cookies = grant.cookieHeader, !cookies.isEmpty,
                   current.host(percentEncoded: false)?.lowercased() == grant.url.host(percentEncoded: false)?
                       .lowercased() {
                    request.setValue(cookies, forHTTPHeaderField: "Cookie")
                }
            }
            switch try await session.run(request, configuration: configuration()) {
            case let .redirect(next):
                redirects += 1
                guard redirects <= Self.maxRedirects else { throw NovelBookFileError.refused("too many redirects") }
                guard ["http", "https"].contains(next.scheme?.lowercased() ?? "") else {
                    throw NovelBookFileError.refused("only http and https addresses are allowed")
                }
                current = next
            case let .file(temporary, status):
                return try Self.detect(temporary, host: current.host(percentEncoded: false) ?? "", status: status)
            }
        }
    }

    /// One hop's request: the entry's headers, `authorization` only on the start origin, a `Referer` of the site and a
    /// User-Agent.
    private func makeRequest(_ file: NovelBookFile, at url: URL, start: URL, site: String) -> URLRequest {
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData)
        for (name, value) in file.headers ?? [:] {
            request.setValue(value, forHTTPHeaderField: name)
        }
        if Self.origin(url) != Self.origin(start) {
            request.setValue(nil, forHTTPHeaderField: "Authorization")
        }
        if request.value(forHTTPHeaderField: "Referer") == nil, !site.isEmpty {
            request.setValue(site.hasSuffix("/") ? site : site + "/", forHTTPHeaderField: "Referer")
        }
        if request.value(forHTTPHeaderField: "User-Agent") == nil {
            request.setValue(
                url.host.flatMap { userAgents?.userAgent(forHost: $0) } ?? HTTPClient.defaultUserAgent,
                forHTTPHeaderField: "User-Agent"
            )
        }
        return request
    }

    private func check(_ url: URL) async throws {
        do {
            try await urlCheck(url)
        } catch {
            throw NovelBookFileError.refused((error as? LocalizedError)?.errorDescription ?? "\(error)")
        }
    }

    private static func origin(_ url: URL) -> String {
        let scheme = url.scheme?.lowercased() ?? ""
        let port = url.port ?? (scheme == "https" ? 443 : 80)
        return "\(scheme)://\(url.host(percentEncoded: false)?.lowercased() ?? ""):\(port)"
    }

    /// Detects the finished file's format from its content; a file that is no book is removed and rejected.
    static func detect(_ file: URL, host: String, status: Int) throws -> NovelDownloadedBook {
        switch BookFileDetector.detect(fileAt: file) {
        case let .success(format):
            return NovelDownloadedBook(url: file, format: format)
        case let .failure(reason):
            try? FileManager.default.removeItem(at: file)
            switch reason {
            case .html: throw NovelBookFileError.webPage(host: host, status: status)
            case .archive: throw NovelBookFileError.archive
            case .unknown: throw NovelBookFileError.unknownFormat
            }
        }
    }

    /// A host in browser mode: the web view's own download API (its cookies and User-Agent), never JavaScript, to a
    /// temporary file with the same cap, status handling and format detection.
    private func downloadInBrowser( // swiftlint:disable:this function_body_length function_parameter_count
        _ file: NovelBookFile,
        url: URL,
        host: String,
        site: String,
        support: NovelBrowserSupport,
        downloader: any NovelBrowserDownloading,
        progress: @escaping @Sendable (NovelBookFileProgress) -> Void,
        throughPage: Bool = false
    ) async throws -> NovelDownloadedBook {
        let destination = directory.appendingPathComponent("\(UUID().uuidString).part")
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData)
        for (name, value) in BrowserRoute.browserHeaders(file.headers ?? [:]) {
            request.setValue(value, forHTTPHeaderField: name)
        }
        if request.value(forHTTPHeaderField: "Referer") == nil, !site.isEmpty {
            request.setValue(site.hasSuffix("/") ? site : site + "/", forHTTPHeaderField: "Referer")
        }
        let result: NovelBrowserDownloadResult
        do {
            let hopCheck: @Sendable (URL) async throws -> Void = { [urlCheck] hop in
                do {
                    try await urlCheck(hop)
                } catch {
                    throw NovelBookFileError.refused((error as? LocalizedError)?.errorDescription ?? "\(error)")
                }
            }
            let agent = support.userAgents?.userAgent(forHost: host)
            if throughPage {
                result = try await downloader.downloadThroughPage(
                    request, host: host, userAgent: agent, destination: destination, maxBytes: maxBytes,
                    timeout: NovelFileWait.total, check: hopCheck, progress: progress
                )
            } else {
                result = try await downloader.download(
                    request, host: host, userAgent: agent, destination: destination, maxBytes: maxBytes,
                    check: hopCheck, progress: progress
                )
            }
        } catch {
            try? FileManager.default.removeItem(at: destination)
            throw error
        }
        do {
            try await urlCheck(result.finalURL)
        } catch {
            try? FileManager.default.removeItem(at: destination)
            throw NovelBookFileError.refused((error as? LocalizedError)?.errorDescription ?? "\(error)")
        }
        if !(200 ..< 300).contains(result.status) {
            let head = (try? FileHandle(forReadingFrom: destination))?.readData(ofLength: 4096) ?? Data()
            try? FileManager.default.removeItem(at: destination)
            throw Self.failure(status: result.status, isCheckHeader: result.isCheckHeader, head: head)
        }
        if let size = (try? FileManager.default.attributesOfItem(atPath: destination.path)[.size] as? Int64),
           size > maxBytes {
            try? FileManager.default.removeItem(at: destination)
            throw NovelBookFileError.tooLarge
        }
        return try Self.detect(
            destination,
            host: result.finalURL.host(percentEncoded: false) ?? host,
            status: result.status
        )
    }

    /// What a non-2xx answer means: a browser check (a header, a check page, or any 403/503 web page such as a waiting
    /// page, as on desktop's `judge_native`) or a plain status.
    static func failure(
        status: Int,
        isCheckHeader: Bool,
        head: Data,
        headers: [String: String] = [:]
    ) -> NovelBookFileError {
        if isCheckHeader || NovelBrowserMode.isCheckPage(status: status, headers: headers, body: head) {
            return .challenge
        }
        return .http(status: status)
    }
}
