import Foundation

/// A small Supabase Realtime client for the account's now-playing channel: one `URLSessionWebSocketTask`, the
/// Phoenix protocol (`RealtimeProtocol`), a 25 s heartbeat, the refreshed access token pushed to the channel, and a
/// reconnect with backoff. Events come out of `events`; `.disconnected` and `.channelClosed` tell the caller to poll
/// meanwhile. Nothing here logs a token.
public actor RealtimeClient {
    /// One consumer.
    public nonisolated let events: AsyncStream<RealtimeEvent>
    private let continuation: AsyncStream<RealtimeEvent>.Continuation
    private let api: AccountAPI
    private let http: URLSession
    private var runner: Task<Void, Never>?
    private var ref = 0
    private var joinRef: Int?
    private var sentToken = ""

    public init(api: AccountAPI, http: URLSession = .shared) {
        self.api = api
        self.http = http
        let stream = AsyncStream.makeStream(of: RealtimeEvent.self, bufferingPolicy: .bufferingNewest(64))
        events = stream.stream
        continuation = stream.continuation
    }

    /// Connects and keeps reconnecting until `stop()`.
    public func start() {
        guard runner == nil else { return }
        runner = Task { [weak self] in await self?.run() }
    }

    public func stop() {
        runner?.cancel()
        runner = nil
    }

    private func run() async {
        var attempt = 0
        while !Task.isCancelled {
            let joined = await connectOnce()
            if Task.isCancelled { return }
            continuation.yield(.disconnected)
            attempt = joined ? 0 : attempt + 1
            let delay = RealtimeProtocol.backoff(attempt: max(0, attempt - 1), jitter: .random(in: 0 ... 1))
            try? await Task.sleep(for: .seconds(delay))
        }
    }

    private func nextRef() -> Int {
        ref += 1
        return ref
    }

    /// One connection; true when the channel was joined before it ended.
    // swiftlint:disable:next cyclomatic_complexity
    private func connectOnce() async -> Bool {
        guard let userID = await api.session?.userID,
              let url = RealtimeProtocol.socketURL(base: api.config.baseURL, key: api.config.key),
              let token = try? await api.accessToken()
        else { return false }
        let topic = RealtimeProtocol.nowPlayingTopic(userID: userID)
        let socket = http.webSocketTask(with: url)
        socket.resume()
        defer { socket.cancel(with: .goingAway, reason: nil) }
        let join = nextRef()
        joinRef = join
        sentToken = token
        guard await send(RealtimeProtocol.join(topic: topic, accessToken: token, ref: join), on: socket) else {
            return false
        }
        let beat = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: RealtimeProtocol.heartbeatInterval)
                guard !Task.isCancelled, let self else { return }
                await self.beat(on: socket, topic: topic)
            }
        }
        defer { beat.cancel() }
        var joined = false
        while !Task.isCancelled {
            guard let message = try? await socket.receive() else { return joined }
            let data: Data = switch message {
            case let .string(text): Data(text.utf8)
            case let .data(data): data
            @unknown default: Data()
            }
            let event = RealtimeProtocol.decode(data, topic: topic)
            switch event {
            case let .joined(ok):
                guard ok else { return false }
                joined = true
            case .channelClosed:
                return joined
            default:
                break
            }
            continuation.yield(event)
        }
        return joined
    }

    private func beat(on socket: URLSessionWebSocketTask, topic: String) async {
        _ = await send(RealtimeProtocol.heartbeat(ref: nextRef()), on: socket)
        // `accessToken()` refreshes the session when it nears its end; the channel gets the new token.
        if let token = try? await api.accessToken(), token != sentToken {
            sentToken = token
            _ = await send(
                RealtimeProtocol.accessToken(topic: topic, token: token, ref: nextRef(), joinRef: joinRef),
                on: socket
            )
        }
    }

    private func send(_ data: Data, on socket: URLSessionWebSocketTask) async -> Bool {
        do {
            try await socket.send(.string(String(decoding: data, as: UTF8.self)))
            return true
        } catch {
            return false
        }
    }
}
