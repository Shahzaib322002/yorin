import Foundation
import JavaScriptCore
import os

/// One plugin's JavaScriptCore context: `__novelHost`, then `prelude.js`, `vendor.js`, `runtime.js`, then the plugin.
///
/// Contexts are not thread-safe, so every touch happens on this plugin's serial queue. HTTP runs on Swift
/// concurrency and hops back to the queue to call the runtime's callback; timers fire on the queue. A context is
/// never shared between plugins. Modelled on `MediaJSContext`.
final class NovelJSContext: @unchecked Sendable {
    let pluginID: String
    private let queue: DispatchQueue
    private let context: JSContext
    private let transport: any NovelHTTPTransport
    private let storage: any NovelPluginStorage
    private let logger: Logger
    // Confined to `queue`.
    private var pendingException: String?
    private var timers: [Int: DispatchWorkItem] = [:]
    private var requests: [Int: Task<Void, Never>] = [:]
    private var nextRequest = 1
    private var disposed = false
    /// Where the running `resolveBookFile` call's `reportProgress` updates go; nil outside such a call.
    private var progressSink: (@Sendable (NovelResolveProgress) -> Void)?

    /// Creates the context and runs the load sequence; `source` is the compiled plugin bundle.
    init(
        source: String,
        pluginID: String,
        transport: any NovelHTTPTransport,
        storage: any NovelPluginStorage
    ) throws {
        self.pluginID = pluginID
        self.transport = transport
        self.storage = storage
        queue = DispatchQueue(label: "novel.\(pluginID)")
        logger = Logger(subsystem: "Tachiyomi", category: "novel.\(pluginID)")
        guard let context = JSContext()
        else { throw NovelRuntimeError.load("JavaScriptCore could not create a context") }
        self.context = context
        context.name = "novel.\(pluginID)"
        try queue.sync {
            context.exceptionHandler = { [weak self] _, exception in
                self?.pendingException = exception?.toString() ?? "Unknown JavaScript error"
            }
            installBridge()
            try evaluate(NovelScripts.source("prelude.js"), file: "prelude.js")
            try evaluate(NovelScripts.source("vendor.js"), file: "vendor.js")
            try evaluate(NovelScripts.source("runtime.js"), file: "runtime.js")
            let reply = try call("load", [source, pluginID])
            if let error = Self.error(in: reply) {
                throw error is NovelRuntimeError ? error : NovelRuntimeError.load("\(error)")
            }
        }
    }

    deinit {
        timers.values.forEach { $0.cancel() }
        requests.values.forEach { $0.cancel() }
    }

    // MARK: Calls

    /// `describe()` as JSON text.
    func describe() throws -> String {
        try queue.sync { try call("describe", []) }
    }

    /// `__novelRuntime.invoke(method, argsJSON, cb)`: the callback's JSON text. Throws `CancellationError` when the
    /// calling task is cancelled (the runtime's callback is then ignored). `progress` receives the updates of a
    /// `resolveBookFile` call only, until it ends or is cancelled; a cancel also calls `__novelRuntime.cancel()`, which
    /// stops the call's timers and ignores its late answers.
    func invoke(
        _ method: String,
        argumentsJSON: String,
        progress: (@Sendable (NovelResolveProgress) -> Void)? = nil
    ) async throws -> String {
        let box = ResumeBox()
        let resolves = method == "resolveBookFile"
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<String, Error>) in
                guard box.install(continuation) else { return }
                queue.async { [self] in
                    guard !box.isFinished else { return }
                    let callback: @convention(block) (JSValue?) -> Void = { [weak self] result in
                        if resolves {
                            self?.progressSink = nil
                        }
                        box.resume(returning: result?.toString() ?? "null")
                    }
                    pendingException = nil
                    progressSink = resolves ? progress : nil
                    context.objectForKeyedSubscript("__novelRuntime")?.invokeMethod(
                        "invoke",
                        withArguments: [method, argumentsJSON, unsafeBitCast(callback, to: AnyObject.self)]
                    )
                    if let message = pendingException {
                        pendingException = nil
                        if resolves {
                            progressSink = nil
                        }
                        box.resume(throwing: NovelRuntimeError.plugin(message))
                    }
                }
            }
        } onCancel: {
            box.cancel()
            guard resolves else { return }
            queue.async { [self] in
                progressSink = nil
                context.objectForKeyedSubscript("__novelRuntime")?.invokeMethod("cancel", withArguments: [])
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

    /// A top-level `error` in a reply, as a Swift error.
    static func error(in reply: String) -> (any Error)? {
        guard let object = try? JSONSerialization.jsonObject(with: Data(reply.utf8), options: [.fragmentsAllowed])
            as? [String: Any],
            let error = object["error"] as? [String: Any]
        else { return nil }
        return NovelRuntimeError(
            kind: error["kind"] as? String ?? "plugin",
            message: error["message"] as? String ?? "Unknown error",
            url: error["url"] as? String
        )
    }

    // MARK: Loading

    /// Calls `__novelRuntime.<name>(args)` synchronously (on `queue`) and returns its string result.
    private func call(_ name: String, _ arguments: [Any]) throws -> String {
        guard let runtime = context.objectForKeyedSubscript("__novelRuntime"), runtime.isObject else {
            throw NovelRuntimeError.load("the runtime did not load")
        }
        pendingException = nil
        let result = runtime.invokeMethod(name, withArguments: arguments)?.toString() ?? ""
        if let message = pendingException {
            pendingException = nil
            throw NovelRuntimeError.load(message)
        }
        return result
    }

    private func evaluate(_ script: String, file: String) throws {
        pendingException = nil
        context.evaluateScript(script, withSourceURL: URL(string: "novel://\(file)"))
        if let message = pendingException {
            pendingException = nil
            throw NovelRuntimeError.load("\(file): \(message)")
        }
    }

    // MARK: The bridge

    private func installBridge() {
        guard let host = JSValue(newObjectIn: context) else { return }
        let id = pluginID
        let storage = storage
        let http: @convention(block) (String, JSValue) -> Void = { [weak self] json, callback in
            self?.performHTTP(json, callback: callback)
        }
        let setTimer: @convention(block) (JSValue, Double) -> Void = { [weak self] id, ms in
            self?.addTimer(id: id, ms: ms)
        }
        let clearTimer: @convention(block) (JSValue) -> Void = { [weak self] id in
            self?.removeTimer(Self.timerKey(id))
        }
        let storageGet: @convention(block) (String) -> Any = { key in
            storage.get(key, plugin: id) as Any? ?? NSNull()
        }
        let storageSet: @convention(block) (String, String) -> Void = { key, json in
            storage.set(key, json: json, plugin: id)
        }
        let storageKeys: @convention(block) () -> [String] = {
            storage.keys(plugin: id)
        }
        let storageClear: @convention(block) () -> Void = {
            storage.clear(plugin: id)
        }
        let log: @convention(block) (String, String) -> Void = { [weak self] level, message in
            self?.log(level: level, message: message)
        }
        let progress: @convention(block) (String) -> Void = { [weak self] json in
            guard let self, let sink = progressSink, let update = NovelResolveProgress.decode(json) else { return }
            sink(update)
        }
        let members: [String: Any] = [
            "http": http, "setTimer": setTimer, "clearTimer": clearTimer, "storageGet": storageGet,
            "storageSet": storageSet, "storageKeys": storageKeys, "storageClear": storageClear, "log": log,
            "progress": progress,
        ]
        for (name, function) in members {
            host.setObject(function, forKeyedSubscript: name as NSString)
        }
        context.setObject(host, forKeyedSubscript: "__novelHost" as NSString)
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

    private static func timerKey(_ id: JSValue) -> Int {
        id.isNumber ? Int(id.toInt32()) : 0
    }

    /// One-shot; re-using an id re-arms it. When it fires, the global `__fireTimer(id)` runs.
    private func addTimer(id value: JSValue, ms: Double) {
        let id = Self.timerKey(value)
        timers.removeValue(forKey: id)?.cancel()
        let item = DispatchWorkItem { [weak self] in
            guard let self, !disposed, timers.removeValue(forKey: id) != nil else { return }
            context.objectForKeyedSubscript("__fireTimer")?.call(withArguments: [id])
        }
        timers[id] = item
        let delay = ms.isFinite ? max(0, ms) : 0
        queue.asyncAfter(deadline: .now() + .microseconds(Int(delay * 1000)), execute: item)
    }

    private func removeTimer(_ id: Int) {
        timers.removeValue(forKey: id)?.cancel()
    }

    // MARK: HTTP

    private func performHTTP(_ json: String, callback: JSValue) {
        let box = UncheckedBox(callback)
        guard let request = Self.decodeRequest(json) else {
            queue.async { box.value.call(withArguments: [Self.errorReply("Invalid HTTP request")]) }
            return
        }
        let id = nextRequest
        nextRequest += 1
        let transport = transport
        requests[id] = Task { [weak self] in
            let reply: String
            do {
                let response = try await transport.send(request)
                reply = Self.reply(response, encoding: request.encoding)
            } catch {
                reply = Self.errorReply((error as? LocalizedError)?.errorDescription ?? error.localizedDescription)
            }
            self?.queue.async { [weak self] in
                guard let self, requests.removeValue(forKey: id) != nil, !disposed else { return }
                box.value.call(withArguments: [reply])
            }
        }
    }

    static func decodeRequest(_ json: String) -> NovelHTTPRequest? {
        guard let object = try? JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any],
              let url = object["url"] as? String
        else { return nil }
        var body: Data?
        if let base64 = object["bodyBase64"] as? String {
            body = Data(base64Encoded: base64)
        } else if let text = object["body"] as? String {
            body = Data(text.utf8)
        }
        return NovelHTTPRequest(
            url: url,
            method: ((object["method"] as? String) ?? "GET").uppercased(),
            headers: (object["headers"] as? [String: Any])?.compactMapValues { $0 as? String } ?? [:],
            body: body,
            encoding: object["encoding"] as? String
        )
    }

    /// `{status, url, headers, bodyBase64}`; with an `encoding`, `{…, body}` decoded by the host.
    static func reply(_ response: NovelHTTPResponse, encoding: String?) -> String {
        var object: [String: Any] = ["status": response.status, "url": response.url, "headers": response.headers]
        if let encoding, !encoding.isEmpty, let text = decode(response.body, charset: encoding) {
            object["body"] = text
        } else {
            object["bodyBase64"] = response.body.base64EncodedString()
        }
        return json(object)
    }

    static func errorReply(_ message: String) -> String {
        json(["error": message])
    }

    private static func json(_ object: [String: Any]) -> String {
        guard let data = try? JSONSerialization.data(withJSONObject: object, options: [.withoutEscapingSlashes]) else {
            return #"{"error":"unreadable reply"}"#
        }
        return String(bytes: data, encoding: .utf8) ?? #"{"error":"unreadable reply"}"#
    }

    private static func decode(_ data: Data, charset: String) -> String? {
        let cfEncoding = CFStringConvertIANACharSetNameToEncoding(charset as CFString)
        guard cfEncoding != kCFStringEncodingInvalidId else { return nil }
        let encoding = String.Encoding(rawValue: CFStringConvertEncodingToNSStringEncoding(cfEncoding))
        return String(data: data, encoding: encoding)
    }
}

/// Resumes a continuation exactly once: from the runtime's callback, an exception, or cancellation.
final class ResumeBox: @unchecked Sendable {
    private let lock = NSLock()
    private var continuation: CheckedContinuation<String, Error>?
    private var finished = false

    /// Stores the continuation; returns false (after resuming it with `CancellationError`) when the task was
    /// already cancelled.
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

    var isFinished: Bool {
        lock.withLock { finished }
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
