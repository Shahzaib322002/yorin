import Foundation
import MediaCore

/// The proxy's upstream side: one URLSession whose delegate runs on the proxy queue and streams each response to
/// its client connection. Playlists are read whole and rewritten; everything else is passed through as it arrives,
/// pausing the download while the client is behind.
final class ProxyUpstream: NSObject, URLSessionDataDelegate, @unchecked Sendable {
    private let queue: DispatchQueue
    private var session: URLSession!
    private var exchanges: [Int: ProxyExchange] = [:]

    /// Unsent bytes above which the upstream task is suspended, and below which it resumes.
    static let highWater = 4 << 20
    static let lowWater = 1 << 20

    init(queue: DispatchQueue) {
        self.queue = queue
        super.init()
        let operations = OperationQueue()
        operations.underlyingQueue = queue
        operations.maxConcurrentOperationCount = 1
        let configuration = URLSessionConfiguration.default
        configuration.httpCookieStorage = .shared
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        configuration.httpMaximumConnectionsPerHost = 6
        session = URLSession(configuration: configuration, delegate: self, delegateQueue: operations)
    }

    /// Forwards `request` for `connection`; `proxy` maps an upstream URL found in a playlist to a proxied one.
    func start(_ request: URLRequest, connection: ProxyConnection, proxy: @escaping (URL) -> URL) {
        let task = session.dataTask(with: request)
        let exchange = ProxyExchange(task: task, connection: connection, requestURL: request.url, proxy: proxy)
        exchanges[task.taskIdentifier] = exchange
        connection.onClose = { [weak self, weak task] in
            guard let self, let task else { return }
            queue.async {
                task.cancel()
                self.exchanges[task.taskIdentifier] = nil
            }
        }
        task.resume()
    }

    func urlSession(
        _: URLSession,
        dataTask: URLSessionDataTask,
        didReceive response: URLResponse,
        completionHandler: @escaping @Sendable (URLSession.ResponseDisposition) -> Void
    ) {
        exchanges[dataTask.taskIdentifier]?.received(response, url: dataTask.originalRequest?.url)
        completionHandler(.allow)
    }

    func urlSession(_: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        exchanges[dataTask.taskIdentifier]?.received(data)
    }

    func urlSession(_: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        guard let exchange = exchanges.removeValue(forKey: task.taskIdentifier) else { return }
        exchange.finished(error: error)
    }
}

/// One forwarded request.
final class ProxyExchange: @unchecked Sendable {
    let task: URLSessionDataTask
    let connection: ProxyConnection
    let proxy: (URL) -> URL
    /// The upstream URL as asked for, with the fragment that names a DASH representation.
    let requestURL: URL?
    private var playlistURL: URL?
    private var playlistBody = Data()
    private var headSent = false
    private var pending = 0
    private var suspended = false
    private var status = 502
    private var responseHeaders: [String: String] = [:]

    init(task: URLSessionDataTask, connection: ProxyConnection, requestURL: URL?, proxy: @escaping (URL) -> URL) {
        self.task = task
        self.connection = connection
        self.requestURL = requestURL
        self.proxy = proxy
    }

    func received(_ response: URLResponse, url: URL?) {
        let http = response as? HTTPURLResponse
        // `file:` URLs (the debug fixtures) answer without HTTP.
        status = http?.statusCode ?? 200
        let url = response.url ?? url ?? URL(fileURLWithPath: "/")
        let type = http?.value(forHTTPHeaderField: "Content-Type") ?? response.mimeType
        if let http {
            responseHeaders = Self.forwardedHeaders(http)
        } else {
            responseHeaders["Content-Type"] = response.mimeType ?? "application/octet-stream"
            if response.expectedContentLength >= 0 {
                responseHeaders["Content-Length"] = String(response.expectedContentLength)
            }
        }
        if (200 ..< 300).contains(status), HLSProxyRewriter.mayBePlaylist(contentType: type, url: url) {
            playlistURL = url
            return
        }
        sendHead(headers: responseHeaders)
    }

    func received(_ data: Data) {
        if playlistURL != nil {
            playlistBody.append(data)
            return
        }
        pending += data.count
        if pending > ProxyUpstream.highWater, !suspended {
            suspended = true
            task.suspend()
        }
        connection.send(data) { [weak self] in
            guard let self else { return }
            connection.proxy.queue.async { self.sent(data.count) }
        }
    }

    func finished(error: Error?) {
        if let playlistURL {
            sendPlaylist(from: playlistURL)
            return
        }
        guard headSent else {
            connection.respondError(error == nil ? status : 502)
            return
        }
        // Close once everything queued has gone out.
        connection.send(Data()) { [connection] in connection.close() }
    }

    private func sent(_ count: Int) {
        pending -= count
        if suspended, pending < ProxyUpstream.lowWater {
            suspended = false
            task.resume()
        }
    }

    private func sendPlaylist(from url: URL) {
        if DashManifest.isManifest(playlistBody) {
            sendDash(from: url)
            return
        }
        guard HLSProxyRewriter.isPlaylist(playlistBody) else {
            // Not a playlist after all (a segment with a vague type): pass it on unchanged.
            sendHead(headers: responseHeaders, length: playlistBody.count)
            connection.send(playlistBody) { [connection] in connection.close() }
            return
        }
        let text = String(bytes: playlistBody, encoding: .utf8) ?? String(bytes: playlistBody, encoding: .isoLatin1) ??
            ""
        let rewritten = Data(HLSProxyRewriter.rewrite(text, playlistURL: url, proxy: proxy).utf8)
        status = 200
        sendHead(headers: ["Content-Type": "application/vnd.apple.mpegurl"], length: rewritten.count)
        connection.send(rewritten) { [connection] in connection.close() }
    }

    /// A DASH manifest as HLS: the master playlist, or the media playlist of the representation in the fragment.
    private func sendDash(from url: URL) {
        let manifestURL = (requestURL ?? url).withoutFragment
        let marker = "yorin-dash="
        let fragment = requestURL?.fragment
        let playlist: String? = if let fragment, fragment.hasPrefix(marker) {
            DashManifest.mediaPlaylist(
                playlistBody, url: manifestURL,
                representation: String(fragment.dropFirst(marker.count)).removingPercentEncoding ?? ""
            )
        } else {
            DashManifest.master(playlistBody, url: manifestURL) { id in
                var parts = URLComponents(url: manifestURL, resolvingAgainstBaseURL: false)
                parts?.fragment = marker + (id.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? id)
                return parts?.url ?? manifestURL
            }
        }
        guard let playlist else {
            connection.respondError(502)
            return
        }
        let rewritten = Data(HLSProxyRewriter.rewrite(playlist, playlistURL: manifestURL, proxy: proxy).utf8)
        status = 200
        sendHead(headers: ["Content-Type": "application/vnd.apple.mpegurl"], length: rewritten.count)
        connection.send(rewritten) { [connection] in connection.close() }
    }

    private func sendHead(headers: [String: String], length: Int? = nil) {
        guard !headSent else { return }
        headSent = true
        var headers = headers
        if let length {
            headers["Content-Length"] = String(length)
            headers["Content-Range"] = nil
        }
        headers["Connection"] = "close"
        var head = "HTTP/1.1 \(status) \(HTTPURLResponse.localizedString(forStatusCode: status))\r\n"
        for (name, value) in headers.sorted(by: { $0.key < $1.key }) {
            head += "\(name): \(value)\r\n"
        }
        head += "\r\n"
        connection.send(Data(head.utf8)) {}
    }

    /// Type, length, range and caching headers. The length is dropped when the body was compressed, as URLSession
    /// hands over the decoded bytes; the connection then ends the body.
    static func forwardedHeaders(_ response: HTTPURLResponse) -> [String: String] {
        var result: [String: String] = [:]
        let compressed = response.value(forHTTPHeaderField: "Content-Encoding").map { $0 != "identity" } ?? false
        for name in ["Content-Type", "Content-Length", "Content-Range", "Accept-Ranges", "Last-Modified", "ETag"] {
            if compressed, name == "Content-Length" || name == "Content-Range" {
                continue
            }
            if let value = response.value(forHTTPHeaderField: name) {
                result[name] = value
            }
        }
        if result["Accept-Ranges"] == nil, result["Content-Range"] != nil {
            result["Accept-Ranges"] = "bytes"
        }
        return result
    }
}

private extension URL {
    var withoutFragment: URL {
        var parts = URLComponents(url: self, resolvingAgainstBaseURL: false)
        parts?.fragment = nil
        return parts?.url ?? self
    }
}
