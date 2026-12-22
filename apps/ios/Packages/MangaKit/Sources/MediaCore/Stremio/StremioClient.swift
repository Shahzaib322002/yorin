import CryptoKit
import Foundation

/// Why an add-on request failed.
public enum StremioError: Error, Sendable, Hashable, CustomStringConvertible {
    /// A non-2xx answer other than 404.
    case http(status: Int)
    case timedOut
    /// The manifest URL didn't return a manifest.
    case notAnAddon

    public var description: String {
        switch self {
        case let .http(status): "HTTP \(status)"
        case .timedOut: "Timed out"
        case .notAnAddon: "Not a Stremio add-on"
        }
    }

    /// One line for source health: the Stremio description, else the error's own text.
    public static func text(_ error: any Error) -> String {
        (error as? StremioError)?.description ?? error.localizedDescription
    }
}

/// One add-on's part in a request asked of several: its value, or the error that made it add nothing. Record it in
/// source health under the add-on's manifest id.
public struct StremioAddonOutcome<Value: Sendable>: Sendable {
    public var addon: StremioAddonRef
    /// Nil when the add-on failed or timed out.
    public var value: Value?
    public var errorText: String?

    public init(addon: StremioAddonRef, value: Value?, errorText: String?) {
        self.addon = addon
        self.value = value
        self.errorText = errorText
    }

    public var succeeded: Bool {
        errorText == nil
    }

    public var manifestID: String {
        addon.manifest.id
    }
}

/// Talks to add-ons over `MediaHTTP`. Catalogs are cached on disk for 6 h and metas for 24 h; a failed request
/// falls back to a stale cached answer; a 404 means "nothing here". Streams and subtitles are always fetched fresh
/// (their URLs expire) under a timeout. Cache file names are SHA-256 hashes of the URL, so configured URLs never
/// appear in them.
public final class StremioClient: Sendable {
    public static let catalogTtlMs: Int64 = 6 * 60 * 60 * 1000
    public static let metaTtlMs: Int64 = 24 * 60 * 60 * 1000

    private let http: any MediaHTTP
    private let cacheDirectory: URL?
    private let now: @Sendable () -> Int64
    private let streamTimeout: Duration
    private let subtitleTimeout: Duration

    /// `cacheDirectory` nil disables the disk cache (no stale fallback either).
    public init(
        http: any MediaHTTP,
        cacheDirectory: URL?,
        now: @escaping @Sendable () -> Int64 = { Int64(Date().timeIntervalSince1970 * 1000) },
        streamTimeout: Duration = .seconds(15),
        subtitleTimeout: Duration = .seconds(12)
    ) {
        self.http = http
        self.cacheDirectory = cacheDirectory
        self.now = now
        self.streamTimeout = streamTimeout
        self.subtitleTimeout = subtitleTimeout
    }

    // MARK: - Single add-on requests

    /// Fetches and parses a manifest (never cached). Throws `StremioError.notAnAddon` for anything else.
    public func manifest(url: String) async throws -> StremioManifest {
        guard let manifest = try await StremioManifest.parse(get(url)) else { throw StremioError.notAnAddon }
        return manifest
    }

    public func catalog(
        manifestURL: String,
        catalog: StremioCatalog,
        extras: [StremioExtraValue] = []
    ) async throws -> [StremioMetaPreview] {
        let url = StremioRoutes.catalog(manifestURL: manifestURL, catalog: catalog, extras: extras)
        guard let body = try await cached(url, ttl: Self.catalogTtlMs) else { return [] }
        return StremioParser.catalog(body)
    }

    /// Nil when the add-on has no meta for this id.
    public func meta(manifestURL: String, type: String, id: String) async throws -> StremioMeta? {
        let url = StremioRoutes.meta(manifestURL: manifestURL, type: type, id: id)
        guard let body = try await cached(url, ttl: Self.metaTtlMs) else { return nil }
        return StremioParser.meta(body)
    }

    public func streams(manifestURL: String, type: String, videoId: String) async throws -> [StremioStream] {
        try await streamsAnswer(manifestURL: manifestURL, type: type, videoId: videoId).streams
    }

    /// The streams and whether the add-on said the list is still partial. `timeout` replaces the client's stream
    /// timeout (slow engine add-ons).
    public func streamsAnswer(
        manifestURL: String,
        type: String,
        videoId: String,
        timeout: Duration? = nil
    ) async throws -> (streams: [StremioStream], isPartial: Bool) {
        let url = StremioRoutes.stream(manifestURL: manifestURL, type: type, videoId: videoId)
        let http = http
        let body = try await Self.withTimeout(timeout ?? streamTimeout) { try await Self.getOrNilOn404(http, url) }
        guard let body else { return ([], false) }
        return (StremioParser.streams(body), StremioParser.isPartial(body))
    }

    public func subtitles(
        manifestURL: String,
        type: String,
        videoId: String,
        hints: StremioFileHints? = nil
    ) async throws -> [StremioSubtitle] {
        let url = StremioRoutes.subtitles(manifestURL: manifestURL, type: type, videoId: videoId, hints: hints)
        let http = http
        let body = try await Self.withTimeout(subtitleTimeout) { try await Self.getOrNilOn404(http, url) }
        return body.map(StremioParser.subtitles) ?? []
    }

    // MARK: - Several add-ons

    /// Asks every add-on in parallel; outcomes come back in the order given. A failing add-on gives an outcome
    /// with its error text and no value. `timeout` nil = no extra timeout beyond what `fetch` does.
    public static func ask<Value: Sendable>(
        _ addons: [StremioAddonRef],
        timeout: Duration? = nil,
        _ fetch: @escaping @Sendable (StremioAddonRef) async throws -> Value
    ) async -> [StremioAddonOutcome<Value>] {
        await withTaskGroup(of: (Int, StremioAddonOutcome<Value>).self) { group in
            for (index, addon) in addons.enumerated() {
                group.addTask {
                    do {
                        let value = if let timeout {
                            try await withTimeout(timeout) { try await fetch(addon) }
                        } else {
                            try await fetch(addon)
                        }
                        return (index, StremioAddonOutcome(addon: addon, value: value, errorText: nil))
                    } catch {
                        return (
                            index,
                            StremioAddonOutcome(addon: addon, value: nil, errorText: StremioError.text(error))
                        )
                    }
                }
            }
            var outcomes: [(Int, StremioAddonOutcome<Value>)] = []
            for await outcome in group {
                outcomes.append(outcome)
            }
            return outcomes.sorted { $0.0 < $1.0 }.map(\.1)
        }
    }

    /// Streams from every enabled add-on that answers `stream/<type>/<videoId>`, each under the stream timeout,
    /// merged in position order (duplicate URLs dropped). The outcomes are for source health.
    public func streams(
        from addons: [StremioAddonRef],
        type: String,
        videoId: String
    ) async -> (result: StremioStreamResult, outcomes: [StremioAddonOutcome<StremioStreamResult>]) {
        let answering = StremioSelection.answering(addons, resource: "stream", type: type, id: videoId)
        let outcomes = await Self.ask(answering) { addon in
            let streams = try await self.streams(manifestURL: addon.manifestURL, type: type, videoId: videoId)
            return StremioStreams.map(streams, addonName: addon.name)
        }
        return (StremioStreams.merge(outcomes.compactMap(\.value)), outcomes)
    }

    /// Subtitles from every enabled add-on that answers `subtitles/<type>/<videoId>`, each under the subtitle
    /// timeout, merged in position order and numbered per language ("English 2").
    public func subtitles(
        from addons: [StremioAddonRef],
        type: String,
        videoId: String,
        hints: StremioFileHints? = nil
    ) async -> (subtitles: [SubtitleRef], outcomes: [StremioAddonOutcome<[StremioSubtitle]>]) {
        let answering = StremioSelection.answering(addons, resource: "subtitles", type: type, id: videoId)
        let outcomes = await Self.ask(answering) { addon in
            try await self.subtitles(manifestURL: addon.manifestURL, type: type, videoId: videoId, hints: hints)
        }
        return (StremioStreams.subtitleRefs(outcomes.flatMap { $0.value ?? [] }), outcomes)
    }

    // MARK: - Cache

    /// The cache file name for a URL: SHA-256 hex.
    public static func cacheKey(_ url: String) -> String {
        SHA256.hash(data: Data(url.utf8)).map { String(format: "%02x", $0) }.joined()
    }

    /// Nil for a 404. A fresh cache hit skips the network; a failure falls back to a stale hit, else throws.
    private func cached(_ url: String, ttl: Int64) async throws -> Data? {
        let file = cacheDirectory?.appendingPathComponent(Self.cacheKey(url))
        let hit = file.flatMap(Self.read)
        if let hit, now() - hit.savedAtMs < ttl {
            return hit.body
        }
        do {
            let body = try await Self.getOrNilOn404(http, url)
            if let body, let file {
                Self.write(file, savedAtMs: now(), body: body)
            }
            return body
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            guard let hit else { throw error }
            return hit.body
        }
    }

    /// File layout: the save time in ms, a newline, then the body.
    private static func read(_ file: URL) -> (savedAtMs: Int64, body: Data)? {
        guard let data = try? Data(contentsOf: file), let newline = data.firstIndex(of: 0x0A),
              let stamp = String(bytes: data[data.startIndex ..< newline], encoding: .utf8),
              let savedAtMs = Int64(stamp)
        else { return nil }
        return (savedAtMs, Data(data[data.index(after: newline)...]))
    }

    private static func write(_ file: URL, savedAtMs: Int64, body: Data) {
        try? FileManager.default.createDirectory(
            at: file.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        var data = Data("\(savedAtMs)\n".utf8)
        data.append(body)
        try? data.write(to: file, options: .atomic)
    }

    // MARK: - HTTP

    private func get(_ url: String) async throws -> Data {
        guard let body = try await Self.getOrNilOn404(http, url) else { throw StremioError.http(status: 404) }
        return body
    }

    private static func getOrNilOn404(_ http: any MediaHTTP, _ url: String) async throws -> Data? {
        let response = try await http.get(url, headers: ["Accept": "application/json"])
        if response.status == 404 {
            return nil
        }
        guard (200 ..< 300).contains(response.status) else { throw StremioError.http(status: response.status) }
        return response.body
    }

    /// Runs `operation`, giving up with `StremioError.timedOut` after `timeout` even if it ignores cancellation
    /// (it is cancelled, but not waited for).
    public static func withTimeout<Value: Sendable>(
        _ timeout: Duration,
        _ operation: @escaping @Sendable () async throws -> Value
    ) async throws -> Value {
        let gate = RaceGate<Value>()
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                gate.start(continuation)
                gate.add(Task {
                    do {
                        try await gate.finish(.success(operation()))
                    } catch {
                        gate.finish(.failure(error))
                    }
                })
                gate.add(Task {
                    try? await Task.sleep(for: timeout)
                    gate.finish(.failure(StremioError.timedOut))
                })
            }
        } onCancel: {
            gate.finish(.failure(CancellationError()))
        }
    }
}

/// Resumes a continuation once with whichever side of a race finishes first, then cancels the rest.
private final class RaceGate<Value: Sendable>: @unchecked Sendable {
    private let lock = NSLock()
    private var continuation: CheckedContinuation<Value, any Error>?
    private var pending: Result<Value, any Error>?
    private var done = false
    private var tasks: [Task<Void, Never>] = []

    func start(_ continuation: CheckedContinuation<Value, any Error>) {
        lock.lock()
        if let pending {
            self.pending = nil
            lock.unlock()
            continuation.resume(with: pending)
            return
        }
        self.continuation = continuation
        lock.unlock()
    }

    func add(_ task: Task<Void, Never>) {
        lock.lock()
        let cancel = done
        if !cancel {
            tasks.append(task)
        }
        lock.unlock()
        if cancel {
            task.cancel()
        }
    }

    func finish(_ result: Result<Value, any Error>) {
        lock.lock()
        guard !done else {
            lock.unlock()
            return
        }
        done = true
        let continuation = continuation
        self.continuation = nil
        if continuation == nil {
            pending = result
        }
        let running = tasks
        tasks = []
        lock.unlock()
        continuation?.resume(with: result)
        for task in running {
            task.cancel()
        }
    }
}
