import Foundation
import JavaScriptCore
import os

/// One media source's JavaScriptCore context: the `__mediaHost` bridge, the prelude, the script.
///
/// JavaScriptCore contexts are not thread-safe, so every touch of the context happens on this
/// source's serial queue. HTTP runs on Swift concurrency and hops back to the queue to call the
/// script's callback; timers fire on the queue. Contexts are never shared between sources, and
/// never with manga extensions (docs/MEDIA-HOST.md "Load sequence").
final class MediaJSContext: @unchecked Sendable {
    let sourceID: String
    private(set) var description = MediaSourceDescription(json: .null)
    private let queue: DispatchQueue
    private let context: JSContext
    private let transport: any MediaHTTPTransport
    private let logger: Logger
    // Confined to `queue`.
    private var pendingException: String?
    private var timers: [Int: DispatchWorkItem] = [:]
    private var nextTimer = 1
    private var requests: [Int: Task<Void, Never>] = [:]
    private var nextRequest = 1
    private var disposed = false

    /// Creates the context and runs the load sequence: bridge and globals, prelude, script, `describe()`.
    init(
        script: String,
        name: String,
        sourceID: String,
        settings: [String: JSONValue],
        transport: any MediaHTTPTransport,
        prelude: String = MediaPrelude.source
    ) throws {
        self.sourceID = sourceID
        self.transport = transport
        queue = DispatchQueue(label: "media.\(sourceID)")
        logger = Logger(subsystem: "Tachiyomi", category: "media.\(sourceID)")
        guard let context = JSContext()
        else { throw MediaRuntimeError.load("JavaScriptCore could not create a context") }
        self.context = context
        context.name = "media.\(name)"
        try queue.sync {
            context.exceptionHandler = { [weak self] _, exception in
                self?.pendingException = exception?.toString() ?? "Unknown JavaScript error"
            }
            installBridge()
            context.setObject(sourceID, forKeyedSubscript: "__SOURCE_ID" as NSString)
            applySettings(settings)
            try evaluate(prelude, file: "media-prelude.js")
            try evaluate(script, file: "\(name).js")
            description = try describe()
        }
        guard description.mediaApi <= MediaPrelude.mediaApi else {
            throw MediaRuntimeError.unsupportedAPI(required: description.mediaApi, available: MediaPrelude.mediaApi)
        }
    }

    deinit {
        for timer in timers.values {
            timer.cancel()
        }
        for request in requests.values {
            request.cancel()
        }
    }

    // MARK: Calls

    /// `__mediaRuntime.invoke(method, argumentsJSON, callback)`; returns the result JSON. Throws the
    /// mapped error (`ChallengeRequired`, `SourceError`) on failure and `CancellationError` when the
    /// calling task is cancelled (the script's callback is then ignored).
    func invoke(_ method: String, argumentsJSON: String) async throws -> String {
        let box = ResumeBox()
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<String, Error>) in
                guard box.install(continuation) else { return }
                queue.async { [self] in
                    let callback: @convention(block) (JSValue?, JSValue?) -> Void = { error, result in
                        if let error, !error.isNull, !error.isUndefined {
                            let message = error.toString() ?? "Unknown error"
                            box.resume(throwing: MediaErrorMapping.error(from: message, method: method))
                        } else {
                            box.resume(returning: result?.toString() ?? "null")
                        }
                    }
                    pendingException = nil
                    runtime?.invokeMethod(
                        "invoke",
                        withArguments: [method, argumentsJSON, unsafeBitCast(callback, to: AnyObject.self)]
                    )
                    if let message = pendingException {
                        pendingException = nil
                        box.resume(throwing: SourceError(method: method, message: message))
                    }
                }
            }
        } onCancel: {
            box.cancel()
        }
    }

    /// Replaces `__settings` (the whole object, as the host contract asks).
    func setSettings(_ values: [String: JSONValue]) async {
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            queue.async { [self] in
                applySettings(values)
                continuation.resume()
            }
        }
    }

    /// Stops timers and in-flight requests; later callbacks are dropped.
    func dispose() {
        queue.async { [self] in
            disposed = true
            timers.values.forEach { $0.cancel() }
            timers = [:]
            requests.values.forEach { $0.cancel() }
            requests = [:]
        }
    }

    // MARK: Loading

    private var runtime: JSValue? {
        context.objectForKeyedSubscript("__mediaRuntime")
    }

    private func evaluate(_ script: String, file: String) throws {
        pendingException = nil
        context.evaluateScript(script, withSourceURL: URL(string: "media://\(file)"))
        if let message = pendingException {
            pendingException = nil
            throw MediaRuntimeError.load("\(file): \(message)")
        }
    }

    private func describe() throws -> MediaSourceDescription {
        guard let runtime, runtime.isObject else { throw MediaRuntimeError.load("the prelude did not load") }
        pendingException = nil
        let json = runtime.invokeMethod("describe", withArguments: [])?.toString() ?? ""
        if let message = pendingException {
            pendingException = nil
            if let required = Self.requiredAPI(in: message) {
                throw MediaRuntimeError.unsupportedAPI(required: required, available: MediaPrelude.mediaApi)
            }
            throw MediaRuntimeError.load(message)
        }
        guard let value = try? JSONValue.parse(json), value.object != nil else {
            throw MediaRuntimeError.load("describe() returned unexpected data")
        }
        return MediaSourceDescription(json: value)
    }

    /// The level in the prelude's "this source needs mediaApi N" refusal.
    private static func requiredAPI(in message: String) -> Int? {
        guard let range = message.range(of: "needs mediaApi ") else { return nil }
        return Int(message[range.upperBound...].prefix { $0.isNumber })
    }

    private func applySettings(_ values: [String: JSONValue]) {
        let json = JSONValue.object([sourceID: .object(values)]).jsonString
        let parsed = context.objectForKeyedSubscript("JSON").invokeMethod("parse", withArguments: [json])
        context.setObject(parsed, forKeyedSubscript: "__settings" as NSString)
    }

    // MARK: The bridge

    private func installBridge() {
        let host = JSValue(newObjectIn: context)!
        let http: @convention(block) (String, JSValue) -> Void = { [weak self] json, callback in
            self?.performHTTP(json, callback: callback)
        }
        let setTimer: @convention(block) (Double, JSValue) -> Int = { [weak self] ms, callback in
            self?.addTimer(ms: ms, callback: callback) ?? 0
        }
        let clearTimer: @convention(block) (JSValue) -> Void = { [weak self] id in
            guard id.isNumber else { return }
            self?.removeTimer(Int(id.toInt32()))
        }
        let aes: @convention(block) (String) -> String = { MediaAES.handle($0) }
        let log: @convention(block) (String, String) -> Void = { [weak self] level, message in
            self?.log(level: level, message: message)
        }
        let members: [String: Any] = [
            "http": http, "setTimer": setTimer, "clearTimer": clearTimer, "aes": aes, "log": log,
        ]
        for (name, function) in members {
            host.setObject(function, forKeyedSubscript: name as NSString)
        }
        host.setObject(MediaPrelude.mediaApi, forKeyedSubscript: "apiLevel" as NSString)
        context.setObject(host, forKeyedSubscript: "__mediaHost" as NSString)
    }

    private func log(level: String, message: String) {
        switch level {
        case "error": logger.error("\(message, privacy: .public)")
        case "warn": logger.warning("\(message, privacy: .public)")
        case "info": logger.info("\(message, privacy: .public)")
        default: logger.debug("\(message, privacy: .public)")
        }
    }

    // MARK: Timers (on `queue`)

    private func addTimer(ms: Double, callback: JSValue) -> Int {
        let id = nextTimer
        nextTimer += 1
        let item = DispatchWorkItem { [weak self] in
            guard let self, !disposed, timers.removeValue(forKey: id) != nil else { return }
            callback.call(withArguments: [])
        }
        timers[id] = item
        let delay = ms.isFinite ? max(0, ms) : 0
        queue.asyncAfter(deadline: .now() + .microseconds(Int(delay * 1000)), execute: item)
        return id
    }

    private func removeTimer(_ id: Int) {
        timers.removeValue(forKey: id)?.cancel()
    }

    // MARK: HTTP

    private func performHTTP(_ json: String, callback: JSValue) {
        let box = UncheckedBox(callback)
        let request: MediaHTTPRequest
        do {
            request = try JSONDecoder().decode(MediaHTTPRequest.self, from: Data(json.utf8))
        } catch {
            queue.async { box.value.call(withArguments: ["Invalid HTTP request: \(error)", NSNull()]) }
            return
        }
        let id = nextRequest
        nextRequest += 1
        let transport = transport
        requests[id] = Task { [weak self] in
            let reply: (String?, String?)
            do {
                let exchange = try await Self.withTimeout(ms: request.timeoutMs) {
                    try await transport.send(request)
                }
                reply = (nil, MediaBridgeJSON.response(exchange, responseType: request.responseType))
            } catch {
                reply = (MediaBridgeJSON.message(for: error), nil)
            }
            self?.queue.async { [weak self] in
                guard let self, requests.removeValue(forKey: id) != nil, !disposed else { return }
                box.value.call(withArguments: [reply.0 as Any? ?? NSNull(), reply.1 as Any? ?? NSNull()])
            }
        }
    }

    /// Runs `operation`, failing with "timeout after <n> ms" when it takes longer.
    static func withTimeout<T: Sendable>(
        ms: Int,
        _ operation: @escaping @Sendable () async throws -> T
    ) async throws -> T {
        try await withThrowingTaskGroup(of: T.self) { group in
            group.addTask { try await operation() }
            group.addTask {
                try await Task.sleep(for: .milliseconds(ms))
                throw MediaBridgeTimeout(ms: ms)
            }
            defer { group.cancelAll() }
            guard let first = try await group.next() else { throw MediaBridgeTimeout(ms: ms) }
            return first
        }
    }
}

struct MediaBridgeTimeout: Error, LocalizedError {
    let ms: Int
    var errorDescription: String? {
        "timeout after \(ms) ms"
    }
}

/// Resumes a continuation exactly once: from the script's callback, an exception, or cancellation.
final class ResumeBox: @unchecked Sendable {
    private let lock = NSLock()
    private var continuation: CheckedContinuation<String, Error>?
    private var finished = false

    /// Stores the continuation; returns false (after resuming it with `CancellationError`) when
    /// the task was already cancelled.
    func install(_ continuation: CheckedContinuation<String, Error>) -> Bool {
        let alreadyFinished = lock.withLock {
            if finished {
                return true
            }
            self.continuation = continuation
            return false
        }
        if alreadyFinished {
            continuation.resume(throwing: CancellationError())
        }
        return !alreadyFinished
    }

    func resume(returning value: String) {
        take()?.resume(returning: value)
    }

    func resume(throwing error: any Error) {
        take()?.resume(throwing: error)
    }

    func cancel() {
        resume(throwing: CancellationError())
    }

    private func take() -> CheckedContinuation<String, Error>? {
        lock.withLock {
            if finished {
                return nil
            }
            finished = true
            defer { continuation = nil }
            return continuation
        }
    }
}

/// Carries a JavaScriptCore value across a `Task`; it is only touched on the context's queue.
struct UncheckedBox<Value>: @unchecked Sendable {
    let value: Value
    init(_ value: Value) {
        self.value = value
    }
}
