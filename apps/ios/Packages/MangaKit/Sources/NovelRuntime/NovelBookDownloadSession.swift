import Foundation
import SourceRuntime

/// How one request ended: the file it answered with, or a redirect to follow by hand.
enum DownloadOutcome {
    case file(URL, status: Int)
    case redirect(URL)
}

/// One request of a download: the delegate of a private session. It never follows a redirect; the downloader does.
final class DownloadSession: NSObject, URLSessionDownloadDelegate, @unchecked Sendable {
    private let cookieStorage: HTTPCookieStorage
    private let siteHost: String?
    private let maxBytes: Int64
    private let destination: URL
    private let progress: @Sendable (NovelBookFileProgress) -> Void

    private let lock = NSLock()
    private var failure: NovelBookFileError?
    private var moved = false
    private var status = 0
    private var redirect: URL?
    private var continuation: CheckedContinuation<DownloadOutcome, Error>?
    private var task: URLSessionDownloadTask?
    private var cancelled = false

    init(
        cookieStorage: HTTPCookieStorage,
        siteHost: String?,
        maxBytes: Int64,
        destination: URL,
        progress: @escaping @Sendable (NovelBookFileProgress) -> Void
    ) {
        self.cookieStorage = cookieStorage
        self.siteHost = siteHost
        self.maxBytes = maxBytes
        self.destination = destination
        self.progress = progress
    }

    func run(_ request: URLRequest, configuration: URLSessionConfiguration) async throws -> DownloadOutcome {
        let session = URLSession(configuration: configuration, delegate: self, delegateQueue: nil)
        defer { session.finishTasksAndInvalidate() }
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<DownloadOutcome, Error>) in
                let task = session.downloadTask(with: request)
                let alreadyCancelled = lock.withLock { () -> Bool in
                    self.continuation = continuation
                    self.task = task
                    return cancelled
                }
                if alreadyCancelled {
                    task.cancel()
                }
                task.resume()
            }
        } onCancel: {
            let task = lock.withLock { () -> URLSessionDownloadTask? in
                cancelled = true
                return self.task
            }
            task?.cancel()
        }
    }

    // MARK: Cookies and headers

    /// Whether `host` is the plugin's site or one of its subdomains: the only hosts that get its cookies.
    private func inSiteScope(_ host: String?) -> Bool {
        guard let siteHost, let host = host?.lowercased() else { return false }
        return host == siteHost || host.hasSuffix("." + siteHost)
    }

    func attachCookies(to request: inout URLRequest) {
        request.setValue(nil, forHTTPHeaderField: "Cookie")
        guard let url = request.url, inSiteScope(url.host(percentEncoded: false)),
              let cookies = cookieStorage.cookies(for: url), !cookies.isEmpty else { return }
        for (name, value) in HTTPCookie.requestHeaderFields(with: cookies) {
            request.setValue(value, forHTTPHeaderField: name)
        }
    }

    private func fail(_ error: NovelBookFileError) {
        let running = lock.withLock { () -> URLSessionDownloadTask? in
            failure = failure ?? error
            return task
        }
        running?.cancel()
    }

    // MARK: URLSession delegate

    /// A redirect is not followed here: its answer ends the request and the downloader decides (limit, guard, scheme).
    func urlSession(
        _: URLSession,
        task _: URLSessionTask,
        willPerformHTTPRedirection _: HTTPURLResponse,
        newRequest _: URLRequest
    ) async -> URLRequest? {
        nil
    }

    func urlSession(
        _: URLSession,
        downloadTask: URLSessionDownloadTask,
        didWriteData _: Int64,
        totalBytesWritten: Int64,
        totalBytesExpectedToWrite: Int64
    ) {
        if totalBytesExpectedToWrite > maxBytes || totalBytesWritten > maxBytes {
            fail(.tooLarge)
            return
        }
        if let http = downloadTask.response as? HTTPURLResponse {
            // A web page is never the book: decide on the headers and stop reading. Waiting pages may hold the
            // connection open after their HTML, so reading to the end would hang before the web view gets its turn.
            if Self.isWebPage(http) {
                fail(Self.pageFailure(http))
                return
            }
            // An error page is not worth reading on: the answer is already known.
            if !(200 ..< 400).contains(http.statusCode), totalBytesWritten > 64 * 1024 {
                fail(.http(status: http.statusCode))
                return
            }
        }
        progress(NovelBookFileProgress(
            bytes: totalBytesWritten,
            total: totalBytesExpectedToWrite > 0 ? totalBytesExpectedToWrite : nil
        ))
    }

    func urlSession(_: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {
        guard let http = downloadTask.response as? HTTPURLResponse else {
            fail(.http(status: 0))
            return
        }
        if (300 ..< 400).contains(http.statusCode), http.statusCode != 304,
           let header = http.value(forHTTPHeaderField: "Location") {
            guard let target = URL(string: header, relativeTo: http.url)?.absoluteURL else {
                fail(.refused("a redirect without an address"))
                return
            }
            lock.withLock { redirect = target }
            return
        }
        if !(200 ..< 300).contains(http.statusCode) {
            let head = (try? FileHandle(forReadingFrom: location))?.readData(ofLength: 4096) ?? Data()
            fail(NovelBookFileDownloader.failure(
                status: http.statusCode,
                isCheckHeader: CloudflareChallenge.isChallenge(http),
                head: head,
                headers: http.allHeaderFields.reduce(into: [String: String]()) { out, pair in
                    if let key = pair.key as? String, let value = pair.value as? String {
                        out[key] = value
                    }
                }
            ))
            return
        }
        if http.expectedContentLength > maxBytes {
            fail(.tooLarge)
            return
        }
        if let size = (try? FileManager.default.attributesOfItem(atPath: location.path)[.size] as? Int64),
           size > maxBytes {
            fail(.tooLarge)
            return
        }
        do {
            try FileManager.default.moveItem(at: location, to: destination)
            lock.withLock {
                moved = true
                status = http.statusCode
            }
        } catch {
            fail(.storage("The downloaded file could not be saved."))
        }
    }

    static func isWebPage(_ http: HTTPURLResponse) -> Bool {
        guard !(300 ..< 400).contains(http.statusCode) else { return false }
        let type = (http.value(forHTTPHeaderField: "Content-Type") ?? "").lowercased()
        return type.contains("text/html") || type.contains("application/xhtml+xml")
    }

    /// A 2xx page is a waiting page; any other is judged like a finished error page, on its headers.
    static func pageFailure(_ http: HTTPURLResponse) -> NovelBookFileError {
        if (200 ..< 300).contains(http.statusCode) {
            return .webPage(host: http.url?.host(percentEncoded: false) ?? "", status: http.statusCode)
        }
        return NovelBookFileDownloader.failure(
            status: http.statusCode,
            isCheckHeader: CloudflareChallenge.isChallenge(http),
            head: Data(),
            headers: http.allHeaderFields.reduce(into: [String: String]()) { out, pair in
                if let key = pair.key as? String, let value = pair.value as? String {
                    out[key] = value
                }
            }
        )
    }

    func urlSession(_: URLSession, task _: URLSessionTask, didCompleteWithError error: Error?) {
        let (continuation, failure, moved, cancelled, redirect, status) = lock.withLock {
            let continuation = self.continuation
            self.continuation = nil
            return (continuation, self.failure, self.moved, self.cancelled, self.redirect, self.status)
        }
        guard let continuation else { return }
        if let failure {
            try? FileManager.default.removeItem(at: destination)
            continuation.resume(throwing: failure)
        } else if cancelled || (error as? URLError)?.code == .cancelled {
            try? FileManager.default.removeItem(at: destination)
            continuation.resume(throwing: NovelBookFileError.cancelled)
        } else if let error {
            try? FileManager.default.removeItem(at: destination)
            continuation.resume(throwing: error)
        } else if let redirect {
            continuation.resume(returning: .redirect(redirect))
        } else if moved {
            continuation.resume(returning: .file(destination, status: status))
        } else {
            try? FileManager.default.removeItem(at: destination)
            continuation.resume(throwing: NovelBookFileError.storage("The download did not finish."))
        }
    }
}
