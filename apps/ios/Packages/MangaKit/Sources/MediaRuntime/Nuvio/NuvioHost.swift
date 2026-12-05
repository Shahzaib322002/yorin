import Foundation
import JavaScriptCore
import MediaCore
import os

/// The sandbox limits for Nuvio-format providers (`docs/NUVIO_PLUGINS.md`, "Sandbox and limits").
public struct NuvioLimits: Sendable, Hashable {
    /// One provider run, from loading the script to the answer (synchronous code is interrupted there too).
    public var providerTimeout: Duration = .seconds(15)
    /// Every provider of one stream list together.
    public var overallTimeout: Duration = .seconds(16)
    /// `fetch` calls per run.
    public var maxRequests = 50
    /// One request (also never longer than the run has left).
    public var requestTimeoutMs = 10000
    /// Response bodies larger than this fail the fetch.
    public var maxResponseBytes = 8 * 1024 * 1024
    /// HTML documents (`cheerio.load`) per run.
    public var maxDocuments = 64
    /// Providers running at once.
    public var concurrency = 6

    public init() {}
}

/// Why a provider has no streams.
public enum NuvioRunError: Error, Sendable, Hashable, LocalizedError {
    /// The provider threw or rejected: its message.
    case script(String)
    case load(String)
    case timeout(seconds: Int)
    case cancelled
    case invalidResult(String)

    public var errorDescription: String? {
        switch self {
        case let .script(message): message
        case let .load(why): "The provider could not be started: \(why)"
        case let .timeout(seconds): "The provider took longer than \(seconds) s"
        case .cancelled: "Stopped: the other providers had already answered"
        case let .invalidResult(why): "The provider returned unexpected data: \(why)"
        }
    }
}

/// A provider ready to run: its key (`<manifest URL>#<id>`, also `SCRAPER_ID`), its name and code.
public struct NuvioProvider: Sendable, Hashable {
    public var id: String
    public var name: String
    public var code: String
    /// Its manifest lists `series`: episodes are asked for as `"series"`.
    public var wantsSeries: Bool

    public init(id: String, name: String, code: String, wantsSeries: Bool = false) {
        self.id = id
        self.name = name
        self.code = code
        self.wantsSeries = wantsSeries
    }
}

/// Globals a provider gets besides the prelude's: the user's TMDB key when they saved one (`TMDB_API_KEY`), its
/// settings (`SCRAPER_SETTINGS`), and for SkyStream providers the title to search for (`YORIN_TITLE`).
public struct NuvioRunGlobals: Sendable, Hashable {
    public var tmdbAPIKey: String?
    public var settings: [String: JSONValue]
    /// Set only for SkyStream providers.
    public var title: SkyStreamTitle?

    public init(tmdbAPIKey: String? = nil, settings: [String: JSONValue] = [:], title: SkyStreamTitle? = nil) {
        self.tmdbAPIKey = tmdbAPIKey
        self.settings = settings
        self.title = title
    }

    func values(providerID: String) -> [String: JSONValue] {
        var map: [String: JSONValue] = [
            "SCRAPER_ID": .string(providerID),
            "SCRAPER_SETTINGS": .object(settings),
        ]
        if let key = tmdbAPIKey?.trimmingCharacters(in: .whitespacesAndNewlines), !key.isEmpty {
            map["TMDB_API_KEY"] = .string(key)
        }
        if let title, title.isUsable {
            var hint: [String: JSONValue] = ["title": .string(title.title)]
            hint["originalTitle"] = title.originalTitle.map(JSONValue.string)
            hint["year"] = title.year.map { .number(Double($0)) }
            hint["tmdbId"] = title.tmdbId.map(JSONValue.string)
            hint["imdbId"] = title.imdbId.map(JSONValue.string)
            map["YORIN_TITLE"] = .object(hint)
        }
        return map
    }
}

/// One provider's outcome in `NuvioHost.runAll`.
public struct NuvioOutcome: Sendable {
    public var providerID: String
    public var result: Result<[NuvioStream], NuvioRunError>
}

/// Runs Nuvio-format providers: one fresh JavaScriptCore context (in its own virtual machine) per run with the
/// shared prelude (`nuvio-prelude.js`, the desktop's `yorin-nuvio/src/prelude.js` byte for byte), crypto-js 4.2.0
/// and the provider as a CommonJS module, then `getStreams(tmdbId, mediaType, season, episode)`. Requests go through
/// the transport only (the app's `URLSessionMediaTransport`, with the network guard).
public enum NuvioHost {
    /// The prelude every provider runs on.
    public static let prelude = resource("nuvio-prelude", "js")
    /// crypto-js 4.2.0 (MIT, `crypto-js.LICENSE`), unmodified.
    public static let cryptoJS = resource("crypto-js", "js")
    /// Its SHA-256, the same pin as the desktop's `CRYPTO_JS_SHA256`.
    public static let cryptoJSSHA256 = "ee02257ffbaf0a9b481c7039b0f3bb20c360c9674fe4be8b38ae709b2ea59bbe"

    /// Whether endless synchronous code can be interrupted (JavaScriptCore's execution time limit is available).
    public static var canInterrupt: Bool {
        NuvioWatchdog.setLimit != nil
    }

    /// Runs one provider: its streams (normalised, at most 100), or why there are none.
    public static func run(
        _ provider: NuvioProvider,
        request: NuvioStreamRequest,
        globals: NuvioRunGlobals = NuvioRunGlobals(),
        transport: any MediaHTTPTransport,
        limits: NuvioLimits = NuvioLimits(),
        timeout: Duration? = nil
    ) async -> Result<[NuvioStream], NuvioRunError> {
        let budget = timeout ?? limits.providerTimeout
        let run = NuvioRun(
            provider: provider,
            request: request,
            globals: globals.values(providerID: provider.id),
            transport: transport,
            limits: limits,
            timeout: budget
        )
        let answer = await withTaskCancellationHandler {
            await withCheckedContinuation { (continuation: CheckedContinuation<NuvioRun.Answer, Never>) in
                run.start { continuation.resume(returning: $0) }
            }
        } onCancel: {
            run.stop(.cancelled)
        }
        switch answer {
        case let .failure(error):
            return .failure(error)
        case let .success(json):
            do {
                return try .success(NuvioStreams.normalize(json: json))
            } catch {
                return .failure(.invalidResult("not a list of streams"))
            }
        }
    }

    /// Runs every provider in parallel (at most `limits.concurrency` at once) under `limits.overallTimeout`; a
    /// provider still running at the deadline is stopped and answers `.timeout`. Outcomes keep the input order.
    public static func runAll(
        _ providers: [(NuvioProvider, NuvioRunGlobals)],
        request: NuvioStreamRequest,
        transport: any MediaHTTPTransport,
        limits: NuvioLimits = NuvioLimits()
    ) async -> [NuvioOutcome] {
        let clock = ContinuousClock()
        let deadline = clock.now + limits.overallTimeout
        let overallSeconds = Int(limits.overallTimeout.components.seconds)
        return await withTaskGroup(of: (Int, NuvioOutcome).self) { group in
            var outcomes = [NuvioOutcome?](repeating: nil, count: providers.count)
            var next = 0
            func add(_ index: Int) {
                let (provider, globals) = providers[index]
                group.addTask {
                    let left = deadline - clock.now
                    guard left > .zero else {
                        return (
                            index,
                            NuvioOutcome(providerID: provider.id, result: .failure(.timeout(seconds: overallSeconds)))
                        )
                    }
                    let result = await run(
                        provider,
                        request: request,
                        globals: globals,
                        transport: transport,
                        limits: limits,
                        timeout: min(limits.providerTimeout, left)
                    )
                    return (index, NuvioOutcome(providerID: provider.id, result: result))
                }
            }
            while next < providers.count, next < max(1, limits.concurrency) {
                add(next)
                next += 1
            }
            while let (index, outcome) = await group.next() {
                outcomes[index] = outcome
                if next < providers.count {
                    add(next)
                    next += 1
                }
            }
            return outcomes.enumerated().map { index, outcome in
                outcome ?? NuvioOutcome(providerID: providers[index].0.id, result: .failure(.cancelled))
            }
        }
    }

    private static func resource(_ name: String, _ ext: String) -> String {
        guard let url = Bundle.module.url(forResource: name, withExtension: ext),
              let text = try? String(contentsOf: url, encoding: .utf8) else { return "" }
        return text
    }
}

// MARK: The watchdog

/// When a run must stop: its deadline passed or it was stopped. Read by JavaScriptCore's watchdog on its thread.
final class NuvioRunControl: @unchecked Sendable {
    private let lock = NSLock()
    private let deadline: ContinuousClock.Instant
    private var stopped = false

    init(deadline: ContinuousClock.Instant) {
        self.deadline = deadline
    }

    var shouldStop: Bool {
        lock.withLock { stopped } || ContinuousClock.now >= deadline
    }

    var expired: Bool {
        ContinuousClock.now >= deadline
    }

    /// What is left of the run's time.
    var remaining: Duration {
        max(.zero, deadline - ContinuousClock.now)
    }

    func stop() {
        lock.withLock { stopped = true }
    }
}

/// JavaScriptCore's execution time limit (`JSContextGroupSetExecutionTimeLimit`, exported by the framework but
/// declared in a private header): the only way to stop an endless synchronous loop. The watchdog asks every 50 ms of
/// CPU time whether the run should stop; when it says yes, the running code is terminated (uncatchable).
enum NuvioWatchdog {
    typealias ShouldTerminate = @convention(c) (JSContextRef?, UnsafeMutableRawPointer?) -> Bool
    typealias SetLimit = @convention(c) (JSContextGroupRef?, Double, ShouldTerminate?, UnsafeMutableRawPointer?) -> Void

    nonisolated(unsafe) static let setLimit: SetLimit? = {
        let name = "JSContextGroupSetExecutionTimeLimit"
        if let symbol = dlsym(UnsafeMutableRawPointer(bitPattern: -2), name) {
            return unsafeBitCast(symbol, to: SetLimit.self)
        }
        let path = "/System/Library/Frameworks/JavaScriptCore.framework/JavaScriptCore"
        guard let handle = dlopen(path, RTLD_NOW), let symbol = dlsym(handle, name) else { return nil }
        return unsafeBitCast(symbol, to: SetLimit.self)
    }()

    /// Arms the watchdog for `context`'s group; `control` must outlive the context.
    @discardableResult
    static func arm(_ context: JSContext, control: NuvioRunControl) -> Bool {
        guard let setLimit else { return false }
        let group = JSContextGetGroup(context.jsGlobalContextRef)
        setLimit(group, 0.05, { _, info in
            guard let info else { return true }
            return Unmanaged<NuvioRunControl>.fromOpaque(info).takeUnretainedValue().shouldStop
        }, Unmanaged.passUnretained(control).toOpaque())
        return true
    }
}

// MARK: One run

/// One provider run: its own virtual machine and context, a serial queue every touch of the context happens on,
/// timers, requests and HTML documents. Nothing is kept after the answer.
final class NuvioRun: @unchecked Sendable {
    typealias Answer = Result<String, NuvioRunError>

    private let provider: NuvioProvider
    private let request: NuvioStreamRequest
    private let globals: [String: JSONValue]
    private let transport: any MediaHTTPTransport
    private let limits: NuvioLimits
    private let timeout: Duration
    private let control: NuvioRunControl
    private let queue: DispatchQueue
    private let logger: Logger
    private let lock = NSLock()
    private var completion: ((Answer) -> Void)?
    private var answered = false

    // Confined to `queue`.
    private var context: JSContext?
    private var pendingException: String?
    private var timers: [Int: DispatchWorkItem] = [:]
    private var requests: [Int: Task<Void, Never>] = [:]
    private var nextID = 1
    private var requestCount = 0
    let documents: NuvioDocuments

    init(
        provider: NuvioProvider,
        request: NuvioStreamRequest,
        globals: [String: JSONValue],
        transport: any MediaHTTPTransport,
        limits: NuvioLimits,
        timeout: Duration
    ) {
        self.provider = provider
        self.request = request
        self.globals = globals
        self.transport = transport
        self.limits = limits
        self.timeout = timeout
        control = NuvioRunControl(deadline: ContinuousClock.now + timeout)
        queue = DispatchQueue(label: "nuvio.\(provider.id)", qos: .userInitiated)
        logger = Logger(subsystem: "Yorin", category: "plugin.\(provider.id)")
        documents = NuvioDocuments(limit: limits.maxDocuments)
    }

    private var timeoutError: NuvioRunError {
        .timeout(seconds: max(1, (timeout.milliseconds + 999) / 1000))
    }

    func start(_ completion: @escaping (Answer) -> Void) {
        lock.withLock { self.completion = completion }
        // The deadline is kept off the run's queue, which an endless loop blocks until the watchdog stops it.
        DispatchQueue.global().asyncAfter(deadline: .now() + .milliseconds(timeout.milliseconds)) { [weak self] in
            guard let self else { return }
            stop(timeoutError)
        }
        queue.async { [self] in
            load()
        }
    }

    /// Answers `error` unless the run already answered, and stops what is left.
    func stop(_ error: NuvioRunError) {
        control.stop()
        finish(.failure(error))
    }

    private func finish(_ answer: Answer) {
        let callback: ((Answer) -> Void)? = lock.withLock {
            guard !answered else { return nil }
            answered = true
            defer { completion = nil }
            return completion
        }
        guard let callback else { return }
        control.stop()
        callback(answer)
        queue.async { [self] in
            dispose()
        }
    }

    private var isAnswered: Bool {
        lock.withLock { answered }
    }

    private func dispose() {
        timers.values.forEach { $0.cancel() }
        timers = [:]
        requests.values.forEach { $0.cancel() }
        requests = [:]
        documents.clear()
        context?.exceptionHandler = nil
        context = nil
    }

    // MARK: Loading (on `queue`)

    private func load() {
        guard !isAnswered else { return }
        guard let context = JSContext(virtualMachine: JSVirtualMachine()) else {
            finish(.failure(.load("JavaScriptCore could not create a context")))
            return
        }
        self.context = context
        context.name = "plugin.\(provider.name)"
        context.exceptionHandler = { [weak self] _, exception in
            self?.pendingException = exception?.toString() ?? "Unknown JavaScript error"
        }
        if !NuvioWatchdog.arm(context, control: control) {
            logger.warning("JavaScriptCore's time limit is unavailable: endless loops can't be stopped")
        }
        installBridge(in: context)
        let config = JSONValue.object(["providerId": .string(provider.id), "globals": .object(globals)]).jsonString
        let parsed = context.objectForKeyedSubscript("JSON").invokeMethod("parse", withArguments: [config])
        context.setObject(parsed, forKeyedSubscript: "__nuvioConfig" as NSString)
        guard !NuvioHost.prelude.isEmpty, !NuvioHost.cryptoJS.isEmpty else {
            finish(.failure(.load("the app's plugin scripts are missing (nuvio-prelude.js, crypto-js.js)")))
            return
        }
        guard evaluate(NuvioHost.prelude, file: "nuvio-prelude.js", kind: { .load("prelude: \($0)") }) else { return }
        guard let nuvio = context.objectForKeyedSubscript("__nuvio"), nuvio.isObject else {
            finish(.failure(control.shouldStop ? timeoutError : .load(
                "the prelude did not load (\(NuvioHost.prelude.utf8.count) bytes, no __nuvio after it ran)"
            )))
            return
        }
        guard evaluate(NuvioHost.cryptoJS, file: "crypto-js.js", kind: { .load("crypto-js: \($0)") }) else { return }
        // The provider runs as a CommonJS module; a provider that declares a global `getStreams` works too.
        let wrapped = "(function (module, exports, require, __filename, __dirname) {\n\(provider.code)\n;"
            + "if (typeof getStreams === 'function' && !module.exports.getStreams && !exports.getStreams) "
            + "{ module.exports.getStreams = getStreams; }\n})"
        pendingException = nil
        let factory = context.evaluateScript(wrapped, withSourceURL: Self.sourceURL(provider.id))
        if let message = takeException() {
            finish(.failure(control.expired ? timeoutError : .script(message)))
            return
        }
        guard let factory, factory.isObject else {
            finish(.failure(control.shouldStop ? timeoutError : .script("the provider's script did not evaluate")))
            return
        }
        nuvio.invokeMethod("load", withArguments: [factory])
        if let message = takeException() {
            finish(.failure(control.expired || control.shouldStop ? timeoutError : .script(message)))
            return
        }
        let callback: @convention(block) (JSValue?, JSValue?) -> Void = { [weak self] error, result in
            guard let self else { return }
            if let error, !error.isNull, !error.isUndefined {
                finish(.failure(.script(error.toString() ?? "Unknown error")))
            } else if let result, result.isString, let json = result.toString() {
                finish(.success(json))
            } else {
                finish(.success("[]"))
            }
        }
        let mediaType = request.mediaType == .tv && provider.wantsSeries ? "series" : request.mediaType.rawValue
        nuvio.invokeMethod("run", withArguments: [
            request.tmdbID,
            mediaType,
            request.season.map { $0 as Any } ?? NSNull(),
            request.episode.map { $0 as Any } ?? NSNull(),
            unsafeBitCast(callback, to: AnyObject.self),
        ])
        if let message = takeException() {
            finish(.failure(control.expired || control.shouldStop ? timeoutError : .script(message)))
        }
    }

    private func evaluate(_ script: String, file: String, kind: (String) -> NuvioRunError) -> Bool {
        pendingException = nil
        context?.evaluateScript(script, withSourceURL: Self.sourceURL(file))
        if let message = takeException() {
            finish(.failure(control.expired ? timeoutError : kind(message)))
            return false
        }
        return true
    }

    /// A valid URL for stack traces: a provider's key (`plugin:<manifest URL>#<id>`) isn't one as it is.
    static func sourceURL(_ name: String) -> URL? {
        let safe = name.map { $0.isLetter || $0.isNumber || "._-".contains($0) ? $0 : "_" }
        return URL(string: "plugin://yorin/" + String(safe.suffix(120)) + (name.hasSuffix(".js") ? "" : ".js"))
    }

    private func takeException() -> String? {
        defer { pendingException = nil }
        return pendingException
    }

    /// After a timer or a request callback: an uncaught error there is logged, an interrupted run times out.
    private func afterCallback(_ what: String) {
        guard let message = takeException() else { return }
        if control.shouldStop {
            stop(timeoutError)
        } else {
            log("error", "\(what): \(message)")
        }
    }

    // MARK: The bridge (`__native`, hidden again by the prelude)

    private func installBridge(in context: JSContext) {
        guard let native = JSValue(newObjectIn: context) else { return }
        let fetch: @convention(block) (String, JSValue) -> Void = { [weak self] json, callback in
            self?.startFetch(json, callback: callback)
        }
        let setTimer: @convention(block) (JSValue, JSValue) -> Int = { [weak self] ms, callback in
            self?.addTimer(ms: ms.isNumber ? ms.toDouble() : 0, callback: callback) ?? 0
        }
        let clearTimer: @convention(block) (JSValue) -> Void = { [weak self] id in
            guard id.isNumber else { return }
            self?.timers.removeValue(forKey: Int(id.toInt32()))?.cancel()
        }
        let log: @convention(block) (JSValue, JSValue) -> Void = { [weak self] level, message in
            self?.log(level.toString() ?? "info", message.toString() ?? "")
        }
        let randomBytes: @convention(block) (Double) -> [Int] = { count in
            let n = count.isFinite ? min(max(0, Int(count)), 65536) : 0
            var generator = SystemRandomNumberGenerator()
            return (0 ..< n).map { _ in Int(UInt8.random(in: 0 ... 255, using: &generator)) }
        }
        let btoa: @convention(block) (String) -> String? = { text in
            var bytes: [UInt8] = []
            for unit in text.utf16 {
                guard unit <= 0xFF else {
                    NuvioRun.throwJS("btoa: the string contains characters outside of Latin1")
                    return nil
                }
                bytes.append(UInt8(unit))
            }
            return Data(bytes).base64EncodedString()
        }
        let atob: @convention(block) (String) -> String? = { text in
            var cleaned = text.filter { !$0.isWhitespace }
            while cleaned.hasSuffix("=") {
                cleaned.removeLast()
            }
            let padded = cleaned + String(repeating: "=", count: (4 - cleaned.count % 4) % 4)
            guard cleaned.count % 4 != 1, let data = Data(base64Encoded: padded) else {
                NuvioRun.throwJS("atob: the string is not correctly encoded")
                return nil
            }
            return String(String.UnicodeScalarView(data.map { Unicode.Scalar($0) }))
        }
        let parseURL: @convention(block) (String, JSValue) -> String? = { href, base in
            let baseText = base.isString ? base.toString() : nil
            return NuvioURL.parse(href, base: baseText)
        }
        let members: [String: Any] = [
            "fetch": fetch, "setTimer": setTimer, "clearTimer": clearTimer, "log": log, "randomBytes": randomBytes,
            "btoa": btoa, "atob": atob, "parseUrl": parseURL,
        ]
        for (name, function) in members {
            native.setObject(function, forKeyedSubscript: name as NSString)
        }
        documents.install(on: native)
        context.setObject(native, forKeyedSubscript: "__native" as NSString)
    }

    static func throwJS(_ message: String) {
        guard let context = JSContext.current() else { return }
        context.exception = JSValue(newErrorFromMessage: message, in: context)
    }

    private func log(_ level: String, _ message: String) {
        let line = String(message.prefix(2000))
        switch level {
        case "error": logger.error("\(line, privacy: .public)")
        case "warn": logger.warning("\(line, privacy: .public)")
        case "info": logger.info("\(line, privacy: .public)")
        default: logger.debug("\(line, privacy: .public)")
        }
    }

    // MARK: Timers (on `queue`)

    private func addTimer(ms: Double, callback: JSValue) -> Int {
        let id = nextID
        nextID += 1
        let item = DispatchWorkItem { [weak self] in
            guard let self, !isAnswered, timers.removeValue(forKey: id) != nil else { return }
            pendingException = nil
            callback.call(withArguments: [])
            afterCallback("timer")
        }
        timers[id] = item
        let delay = ms.isFinite ? min(max(0, ms), 3_600_000) : 0
        queue.asyncAfter(deadline: .now() + .microseconds(Int(delay * 1000)), execute: item)
        return id
    }

    // MARK: fetch (on `queue`)

    private func startFetch(_ json: String, callback: JSValue) {
        requestCount += 1
        guard requestCount <= limits.maxRequests else {
            NuvioRun.throwJS("fetch refused: more than \(limits.maxRequests) requests")
            return
        }
        let box = UncheckedBox(callback)
        let id = nextID
        nextID += 1
        guard let object = try? JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any],
              let url = object["url"] as? String else {
            queue.async { [weak self] in
                self?.reply(id: nil, box, error: "Invalid request", json: nil)
            }
            return
        }
        var headers: [String: String] = [:]
        for pair in object["headers"] as? [[Any]] ?? [] where pair.count == 2 {
            guard let name = pair[0] as? String, let value = pair[1] as? String else { continue }
            headers[name] = value
        }
        let left = control.remaining.milliseconds
        let asked = (object["timeoutMs"] as? NSNumber).map(\.intValue).flatMap { $0 >= 1 ? $0 : nil }
            ?? limits.requestTimeoutMs
        let timeoutMs = max(1, min(asked, limits.requestTimeoutMs, left))
        let request = MediaHTTPRequest(
            url: url,
            method: (object["method"] as? String ?? "GET").uppercased(),
            headers: headers,
            body: object["body"] as? String,
            timeoutMs: timeoutMs,
            followRedirects: object["followRedirects"] as? Bool ?? true,
            sourceId: provider.id
        )
        let transport = transport
        let maxBytes = limits.maxResponseBytes
        requests[id] = Task { [weak self] in
            var failure: String?
            var json: String?
            do {
                let exchange = try await MediaJSContext.withTimeout(ms: timeoutMs) {
                    try await transport.send(request)
                }
                if exchange.body.count > maxBytes {
                    failure = "response larger than \(maxBytes / (1024 * 1024)) MB"
                } else {
                    json = NuvioRun.responseJSON(exchange)
                }
            } catch is MediaBridgeTimeout {
                failure = "timed out after \(timeoutMs) ms"
            } catch let refused as MediaNetworkGuard.Refused {
                failure = "refused: \(refused.reason)"
            } catch {
                failure = error.localizedDescription
            }
            let reply = (failure, json)
            self?.queue.async { [weak self] in
                self?.reply(id: id, box, error: reply.0, json: reply.1)
            }
        }
    }

    private func reply(id: Int?, _ box: UncheckedBox<JSValue>, error: String?, json: String?) {
        if let id, requests.removeValue(forKey: id) == nil {
            return
        }
        guard !isAnswered else { return }
        pendingException = nil
        box.value.call(withArguments: [error as Any? ?? NSNull(), json as Any? ?? NSNull()])
        afterCallback("fetch callback")
    }

    static func responseJSON(_ exchange: MediaHTTPExchange) -> String {
        let headers = exchange.headers.sorted { $0.key < $1.key }.map { [$0.key.lowercased(), $0.value] }
        let object: [String: Any] = [
            "status": exchange.status,
            "url": exchange.url,
            "headers": headers,
            "body": String(decoding: exchange.body, as: UTF8.self),
        ]
        guard let data = try? JSONSerialization.data(withJSONObject: object) else { return "{\"status\":0}" }
        return String(decoding: data, as: UTF8.self)
    }
}

extension Duration {
    /// Whole milliseconds.
    var milliseconds: Int {
        Int(components.seconds * 1000 + components.attoseconds / 1_000_000_000_000_000)
    }
}
