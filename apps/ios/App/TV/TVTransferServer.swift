import Foundation
import MangaCore
import Network

/// The one-endpoint HTTP/1.1 listener for `TVTransferSession` (Android's `TransferServer`): `POST /transfer` with the
/// token in `X-Yorin-Token` and the sealed payload as the body. Listens on a random port, refuses peers that aren't
/// on the local network, and never logs bodies. The request rules live in `TVTransferHTTP` (MangaCore, tested).
final class TVTransferServer: @unchecked Sendable {
    private let session: TVTransferSession
    private let queue = DispatchQueue(label: "app.yorin.tv.transfer")
    private let onPayload: @Sendable (Data) -> Void
    private var listener: NWListener?

    init(session: TVTransferSession, onPayload: @escaping @Sendable (Data) -> Void) {
        self.session = session
        self.onPayload = onPayload
    }

    /// Starts listening and returns the port once the listener is ready.
    func start() async throws -> Int {
        let listener = try NWListener(using: .tcp)
        self.listener = listener
        listener.newConnectionHandler = { [weak self] connection in
            guard let self else { return connection.cancel() }
            TVTransferConnection(connection, server: self, queue: queue).start()
        }
        return try await withCheckedThrowingContinuation { continuation in
            let gate = Gate()
            listener.stateUpdateHandler = { state in
                switch state {
                case .ready:
                    guard gate.once() else { return }
                    if let port = listener.port?.rawValue {
                        continuation.resume(returning: Int(port))
                    } else {
                        listener.cancel()
                        continuation.resume(throwing: URLError(.cannotConnectToHost))
                    }
                case let .failed(error):
                    if gate.once() {
                        continuation.resume(throwing: error)
                    }
                case .cancelled:
                    if gate.once() {
                        continuation.resume(throwing: CancellationError())
                    }
                default:
                    break
                }
            }
            listener.start(queue: queue)
        }
    }

    func stop() {
        listener?.cancel()
        listener = nil
    }

    fileprivate var isOpen: Bool {
        session.isOpen
    }

    fileprivate func receive(token: String?, body: Data) -> TVTransferSession.Outcome {
        let outcome = session.receive(tokenHeader: token, body: body)
        if case let .accepted(plain) = outcome {
            stop()
            onPayload(plain)
        }
        return outcome
    }

    private final class Gate: @unchecked Sendable {
        private let lock = NSLock()
        private var fired = false

        func once() -> Bool {
            lock.withLock {
                defer { fired = true }
                return !fired
            }
        }
    }
}

/// One client: reads the head, applies `TVTransferHTTP.verdict`, reads the body and answers.
private final class TVTransferConnection: @unchecked Sendable {
    private let connection: NWConnection
    private let server: TVTransferServer
    private let queue: DispatchQueue
    private var buffer = Data()
    private var head: TVTransferHTTP.Head?
    private var headEnd = 0
    private var bodyLength = 0

    init(_ connection: NWConnection, server: TVTransferServer, queue: DispatchQueue) {
        self.connection = connection
        self.server = server
        self.queue = queue
    }

    func start() {
        // Kept alive by the connection's own handlers until it is cancelled (nothing else holds this object).
        connection.stateUpdateHandler = { [self] state in
            switch state {
            case .ready: begin()
            case .cancelled, .failed: connection.stateUpdateHandler = nil
            default: break
            }
        }
        connection.start(queue: queue)
        // A stalled client gives up after 60 s, as on Android.
        queue.asyncAfter(deadline: .now() + 60) { [connection] in connection.cancel() }
    }

    private func begin() {
        guard isLocalPeer else { return reply(403, "Not on the local network") }
        read()
    }

    private var isLocalPeer: Bool {
        guard case let .hostPort(host, _) = connection.currentPath?.remoteEndpoint ?? connection.endpoint else {
            return false
        }
        switch host {
        case let .ipv4(address): return TVTransferLAN.isLocalPeer(Array(address.rawValue))
        case let .ipv6(address): return TVTransferLAN.isLocalPeer(Array(address.rawValue))
        case .name: return false
        @unknown default: return false
        }
    }

    private func read() {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 256 * 1024) { [self] data, _, complete, error in
            if let data {
                buffer.append(data)
            }
            if error != nil {
                return connection.cancel()
            }
            if handleBuffer() {
                return
            }
            if complete {
                return reply(400, "Short body")
            }
            read()
        }
    }

    /// True once the request is answered.
    private func handleBuffer() -> Bool {
        if head == nil {
            guard let end = TVTransferHTTP.headEnd(in: buffer) else {
                if buffer.count > TVTransferHTTP.maxHead {
                    reply(400, "Bad request"); return true
                }
                return false
            }
            guard let parsed = TVTransferHTTP.parseHead(buffer.prefix(end)) else {
                reply(400, "Bad request")
                return true
            }
            switch TVTransferHTTP.verdict(for: parsed, sessionIsOpen: server.isOpen) {
            case let .reply(status, reason):
                reply(status, reason)
                return true
            case let .proceed(length, expectContinue):
                head = parsed
                headEnd = end
                bodyLength = length
                if expectContinue {
                    connection.send(content: TVTransferHTTP.continueResponse, completion: .idempotent)
                }
            }
        }
        guard buffer.count - headEnd >= bodyLength, let head else { return false }
        let body =
            Data(buffer[buffer.startIndex.advanced(by: headEnd) ..< buffer.startIndex
                    .advanced(by: headEnd + bodyLength)])
        switch server.receive(token: head.headers[TVTransferInvite.tokenHeader.lowercased()], body: body) {
        case let .rejected(status, reason): reply(status, reason)
        case .accepted: reply(200, nil)
        }
        return true
    }

    private func reply(_ status: Int, _ error: String?) {
        connection.send(
            content: TVTransferHTTP.response(status: status, error: error),
            completion: .contentProcessed { [connection] _ in connection.cancel() }
        )
    }
}
