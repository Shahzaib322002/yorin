import Foundation
import Network

/// A tiny HTTP server on 127.0.0.1 that fetches streams for AVPlayer with the source's headers.
///
/// Anime hosts refuse playlists *and segments* without their Referer/Origin, and AVPlayer gives no public way to
/// add headers to the requests it makes for segments. So the player loads `http://127.0.0.1:<port>/…` instead:
/// playlists come back with every URI pointing at the proxy again, segments are streamed through (with `Range`
/// passed on), and every upstream request carries the stream's headers.
///
/// Everything runs on one serial queue; the class is `@unchecked Sendable` for that reason.
final class LoopbackProxy: @unchecked Sendable {
    static let shared = LoopbackProxy()

    let queue = DispatchQueue(label: "player.loopback-proxy")
    private var listener: NWListener?
    private var port: UInt16 = 0
    /// The last port listened on: a restart (after the app was suspended and the socket closed) asks for it again,
    /// so URLs already handed to AVPlayer keep working.
    private var lastPort: UInt16 = 0
    private var routes: [String: [String: String]] = [:]
    /// Route ids, oldest first, so the table stays small over a long session.
    private var routeOrder: [String] = []
    static let maxRoutes = 64
    private var starting: [CheckedContinuation<UInt16, Error>] = []
    lazy var upstream = ProxyUpstream(queue: queue)

    /// The proxied URL for `url`, sending `headers` upstream for it and for everything its playlists reference.
    func url(for url: URL, headers: [String: String]) async throws -> URL {
        let port = try await start()
        let route = queue.sync { register(headers) }
        return LoopbackProxyURL.make(upstream: url, route: route, port: port)
    }

    /// Starts listening, once; returns the port.
    func start() async throws -> UInt16 {
        try await withCheckedThrowingContinuation { continuation in
            queue.async { [self] in
                if listener != nil, port != 0 {
                    continuation.resume(returning: port)
                    return
                }
                starting.append(continuation)
                if listener == nil {
                    listen()
                }
            }
        }
    }

    func headers(route: String) -> [String: String]? {
        dispatchPrecondition(condition: .onQueue(queue))
        return routes[route]
    }

    func stop() {
        queue.async { [self] in
            listener?.cancel()
            listener = nil
            port = 0
        }
    }

    private func register(_ headers: [String: String]) -> String {
        if let existing = routes.first(where: { $0.value == headers })?.key {
            routeOrder.removeAll { $0 == existing }
            routeOrder.append(existing)
            return existing
        }
        let route = String(UUID().uuidString.prefix(8)).lowercased()
        routes[route] = headers
        routeOrder.append(route)
        while routeOrder.count > Self.maxRoutes {
            routes[routeOrder.removeFirst()] = nil
        }
        return route
    }

    private func listen(reusePort: Bool = true) {
        let parameters = NWParameters.tcp
        let wanted = reusePort && lastPort != 0 ? NWEndpoint.Port(rawValue: lastPort) ?? .any : .any
        parameters.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: wanted)
        parameters.allowLocalEndpointReuse = true
        guard let listener = try? NWListener(using: parameters) else {
            if wanted != .any {
                listen(reusePort: false)
                return
            }
            finishStarting(.failure(URLError(.cannotConnectToHost)))
            return
        }
        self.listener = listener
        listener.newConnectionHandler = { [weak self] connection in
            guard let self else { return }
            ProxyConnection(connection: connection, proxy: self).start()
        }
        listener.stateUpdateHandler = { [weak self] state in
            guard let self else { return }
            switch state {
            case .ready:
                port = listener.port?.rawValue ?? 0
                lastPort = port
                finishStarting(.success(port))
            case let .failed(error):
                listener.cancel()
                self.listener = nil
                port = 0
                // The old port may be taken: try any port before giving up.
                if wanted != .any, !starting.isEmpty {
                    listen(reusePort: false)
                } else {
                    finishStarting(.failure(error))
                }
            default:
                break
            }
        }
        listener.start(queue: queue)
    }

    private func finishStarting(_ result: Result<UInt16, Error>) {
        let waiting = starting
        starting = []
        for continuation in waiting {
            continuation.resume(with: result)
        }
    }
}

/// One client connection: reads a request, forwards it upstream, writes the answer, closes.
final class ProxyConnection: @unchecked Sendable {
    let connection: NWConnection
    let proxy: LoopbackProxy
    private var buffer = Data()
    private var requestSeen = false

    init(connection: NWConnection, proxy: LoopbackProxy) {
        self.connection = connection
        self.proxy = proxy
    }

    func start() {
        connection.start(queue: proxy.queue)
        receive()
        // A client that never sends a full request is dropped.
        proxy.queue.asyncAfter(deadline: .now() + 15) { [weak self] in
            guard let self, !requestSeen else { return }
            connection.cancel()
        }
    }

    private func receive() {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 64 * 1024) { [self] data, _, done, error in
            if let data {
                buffer.append(data)
            }
            if let request = ProxyRequest.parse(buffer) {
                requestSeen = true
                handle(request)
            } else if done || error != nil || buffer.count > 64 * 1024 {
                connection.cancel()
            } else {
                receive()
            }
        }
    }

    private func handle(_ request: ProxyRequest) {
        guard let (route, upstreamURL) = LoopbackProxyURL.parse(path: request.path),
              let headers = proxy.headers(route: route)
        else {
            respondError(404)
            return
        }
        if upstreamURL.isFileURL {
            serveFile(upstreamURL, request: request, route: route)
            return
        }
        var urlRequest = URLRequest(url: upstreamURL, timeoutInterval: 20)
        urlRequest.httpMethod = request.method == "HEAD" ? "HEAD" : "GET"
        for (name, value) in headers {
            urlRequest.setValue(value, forHTTPHeaderField: name)
        }
        if let range = request.header("Range") {
            urlRequest.setValue(range, forHTTPHeaderField: "Range")
        }
        // Lengths must match what is sent on; a compressed body would be decoded by URLSession.
        urlRequest.setValue("identity", forHTTPHeaderField: "Accept-Encoding")
        proxy.upstream.start(urlRequest, connection: self) { [proxy] url in
            LoopbackProxyURL.make(upstream: url, route: route, port: proxy.listenerPort)
        }
    }

    func respondError(_ status: Int) {
        let head = "HTTP/1.1 \(status) Error\r\nContent-Length: 0\r\nConnection: close\r\n\r\n"
        send(Data(head.utf8)) { [self] in connection.cancel() }
    }

    func send(_ data: Data, completion: @escaping @Sendable () -> Void) {
        connection.send(content: data, completion: .contentProcessed { _ in completion() })
    }

    /// Called when the client goes away; the upstream task is cancelled.
    var onClose: (() -> Void)? {
        didSet {
            connection.stateUpdateHandler = { [weak self] state in
                switch state {
                case .cancelled, .failed: self?.onClose?()
                default: break
                }
            }
        }
    }

    func close() {
        connection.cancel()
    }
}

extension LoopbackProxy {
    /// The port, read on the proxy queue.
    var listenerPort: UInt16 {
        dispatchPrecondition(condition: .onQueue(queue))
        return listener?.port?.rawValue ?? 0
    }
}

/// The parts of an HTTP/1.1 request the proxy needs.
struct ProxyRequest: Equatable {
    var method: String
    var path: String
    var headers: [String: String]

    func header(_ name: String) -> String? {
        headers.first { $0.key.caseInsensitiveCompare(name) == .orderedSame }?.value
    }

    /// A request from a buffer holding at least its head, or nil while more bytes are needed.
    static func parse(_ data: Data) -> ProxyRequest? {
        guard let end = data.range(of: Data("\r\n\r\n".utf8)) else { return nil }
        let head = String(bytes: data[..<end.lowerBound], encoding: .utf8) ?? ""
        var lines = head.components(separatedBy: "\r\n")
        let start = lines.removeFirst().split(separator: " ")
        guard start.count >= 2 else { return nil }
        var headers: [String: String] = [:]
        for line in lines {
            guard let colon = line.firstIndex(of: ":") else { continue }
            let name = line[..<colon].trimmingCharacters(in: .whitespaces)
            headers[name] = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
        }
        return ProxyRequest(method: String(start[0]), path: String(start[1]), headers: headers)
    }
}
