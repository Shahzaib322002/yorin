import CryptoKit
import Foundation
import JavaScriptCore
import MangaCore
import os
import SourceRuntime
import SwiftSoup

/// One loaded extension script and the JavaScriptCore context it runs in.
///
/// JavaScriptCore contexts are not thread-safe, so every touch of the context happens on this
/// extension's serial queue. Swift callers use the `async` API; the script's own async work
/// (HTTP requests) completes on the network and hops back to the queue.
///
/// ## Script contract (host API level 1)
/// The bundle must define `__extension.default` with `api`, `sources`, `describe(i)`,
/// `invoke(i, method, argsJSON, callback)`, `rateLimitFor(i, url)` and `cookiesFor(i, url)`.
/// The SDK in the extension repo provides all of these; source code never touches them.
/// Before the bundle runs, the host defines `__host` with the functions in `installHostAPI()`.
public final class ExtensionContext: @unchecked Sendable {
    /// One source of the extension, as loaded.
    struct LoadedSource {
        let index: Int
        let info: JSSourceInfo
        let id: Int64
        let client: HTTPClient
        let rateLimiters: [RateLimiter]
        let preferences: SourcePreferences
    }

    let environment: SourceEnvironment
    private let queue: DispatchQueue
    private let context: JSContext
    private var pendingException: String?
    private(set) var sources: [LoadedSource] = []
    private let logger: Logger
    /// Messages of Cloudflare challenges handed to the script, so an error the script rethrows
    /// can be turned back into `HTTPError.challenge` (the app then offers the WebView).
    private let challenges = ChallengeLog()

    /// Evaluates `script` and reads its sources.
    ///
    /// - Parameter name: used for log messages and the queue label, such as the package name.
    public init(script: String, name: String, environment: SourceEnvironment = .live) throws {
        self.environment = environment
        queue = DispatchQueue(label: "extension.\(name)")
        logger = Logger(subsystem: "Tachiyomi", category: "extension.\(name)")
        guard let context = JSContext() else { throw ExtensionError.load("JavaScriptCore could not create a context") }
        self.context = context
        context.name = name

        try queue.sync {
            context.exceptionHandler = { [weak self] _, exception in
                self?.pendingException = Self.describe(exception)
            }
            installHostAPI()
            try evaluate(script, file: "\(name).js")
            try loadSources()
        }
    }

    // MARK: - Calling into the script

    /// Calls `method` on source `index` with `arguments`, and decodes the JSON result.
    func invoke<Result: Decodable>(
        _ method: String,
        source index: Int,
        arguments: [any Encodable],
        as _: Result.Type
    ) async throws -> Result {
        let argumentsJSON = try String(
            bytes: JSONEncoder().encode(arguments.map(AnyEncodable.init)),
            encoding: .utf8
        ) ??
            "[]"
        let json: String
        do {
            json = try await call(method, source: index, argumentsJSON: argumentsJSON)
        } catch let ExtensionError.script(message) {
            if let url = challenges.url(in: message) {
                throw HTTPError.challenge(url: url)
            }
            throw ExtensionError.script(message)
        }
        do {
            return try JSONDecoder().decode(Result.self, from: Data(json.utf8))
        } catch {
            throw ExtensionError.script("\(method) returned unexpected data: \(error)")
        }
    }

    private func call(_ method: String, source index: Int, argumentsJSON: String) async throws -> String {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<String, Error>) in
            let once = ResumeOnce(continuation)
            queue.async { [self] in
                let callback: @convention(block) (JSValue?, JSValue?) -> Void = { error, result in
                    if let error, !error.isNull, !error.isUndefined {
                        once.resume(throwing: ExtensionError.script(error.toString() ?? "Unknown error"))
                    } else {
                        once.resume(returning: result?.toString() ?? "null")
                    }
                }
                pendingException = nil
                extensionObject?.invokeMethod(
                    "invoke",
                    withArguments: [index, method, argumentsJSON, unsafeBitCast(callback, to: AnyObject.self)]
                )
                if let message = pendingException {
                    pendingException = nil
                    once.resume(throwing: ExtensionError.script(message))
                }
            }
        }
    }

    /// Index of the rate-limit rule the script applies to `url`, or `nil`.
    func rateLimitRule(source index: Int, url: URL) async -> Int? {
        await onQueue { [self] in
            let value = extensionObject?.invokeMethod("rateLimitFor", withArguments: [index, url.absoluteString])
            guard let value, value.isNumber else { return nil }
            return Int(value.toInt32())
        }
    }

    /// Cookies the script's cookie rules add to a request for `url`.
    func cookies(source index: Int, url: URL) async -> [[String]] {
        await onQueue { [self] in
            let json = extensionObject?.invokeMethod("cookiesFor", withArguments: [index, url.absoluteString])?
                .toString()
            return json.flatMap { try? JSONDecoder().decode([[String]].self, from: Data($0.utf8)) } ?? []
        }
    }

    private func onQueue<T: Sendable>(_ body: @escaping @Sendable () -> T) async -> T {
        await withCheckedContinuation { continuation in
            queue.async { continuation.resume(returning: body()) }
        }
    }

    // MARK: - Loading

    private var extensionObject: JSValue? {
        context.objectForKeyedSubscript("__extension")?.objectForKeyedSubscript("default")
    }

    private func evaluate(_ script: String, file: String) throws {
        pendingException = nil
        context.evaluateScript(script, withSourceURL: URL(string: "extension://\(file)"))
        if let message = pendingException {
            throw ExtensionError.load(message)
        }
    }

    private func loadSources() throws {
        guard let object = extensionObject, object.isObject else {
            throw ExtensionError.load("The script does not define __extension.default")
        }
        let api = Int(object.objectForKeyedSubscript("api").toInt32())
        guard api <= extensionHostAPILevel else {
            throw ExtensionError.unsupportedAPI(required: api, available: extensionHostAPILevel)
        }
        let count = Int(object.objectForKeyedSubscript("sources").objectForKeyedSubscript("length").toInt32())
        sources = try (0 ..< count).map { index in
            pendingException = nil
            let json = object.invokeMethod("describe", withArguments: [index])?.toString() ?? ""
            if let message = pendingException {
                throw ExtensionError.load(message)
            }
            let info: JSSourceInfo
            do {
                info = try JSONDecoder().decode(JSSourceInfo.self, from: Data(json.utf8))
            } catch {
                throw ExtensionError.load("Source \(index) has an invalid description: \(error)")
            }
            let id = try info.id.map { fixed in
                guard let id = Int64(fixed) else { throw ExtensionError.load("Invalid source ID \(fixed)") }
                return id
            } ?? SourceID.generate(name: info.name, lang: info.lang, versionId: info.versionId ?? 1)
            let client = environment.makeClient(
                site: URL(string: info.baseUrl),
                userAgent: info.client.userAgent,
                headers: info.client.headers
            )
            let rules = environment.rateLimitsEnabled ? info.client.rateLimits : []
            let limiters: [RateLimiter] = rules.map { rule in
                let limit = RateLimitRule(
                    permits: rule.permits,
                    period: .milliseconds(rule.periodMs),
                    interval: .milliseconds(rule.intervalMs)
                )
                return RateLimiter(rules: [limit])
            }
            return LoadedSource(
                index: index,
                info: info,
                id: id,
                client: client,
                rateLimiters: limiters,
                preferences: environment.preferences(for: id)
            )
        }
    }

    // MARK: - Host API

    private func installHostAPI() {
        let host = JSValue(newObjectIn: context)!
        for (name, function) in sourceBindings().merging(utilityBindings(), uniquingKeysWith: { first, _ in first }) {
            host.setObject(function, forKeyedSubscript: name as NSString)
        }
        host.setObject(extensionHostAPILevel, forKeyedSubscript: "apiLevel" as NSString)
        context.setObject(host, forKeyedSubscript: "__host" as NSString)
    }

    /// Bindings that act for a source: HTTP, HTML and preferences.
    private func sourceBindings() -> [String: Any] {
        let http: @convention(block) (String, JSValue) -> Void = { [weak self] payload, callback in
            self?.performHTTP(payload: payload, callback: callback)
        }
        let parseHtml: @convention(block) (String, String) -> HTMLElement? = { html, baseUri in
            do {
                return try HTMLElement(SwiftSoup.parse(html, baseUri))
            } catch {
                Self.throwInJavaScript("HTML parse failed: \(error)")
                return nil
            }
        }
        let prefGet: @convention(block) (Int, String) -> String? = { [weak self] index, key in
            self?.preferenceJSON(source: index, key: key)
        }
        let prefSet: @convention(block) (Int, String, String) -> Void = { [weak self] index, key, json in
            self?.setPreference(source: index, key: key, json: json)
        }
        let webview: @convention(block) (String, JSValue) -> Void = { [weak self] payload, callback in
            self?.performWebView(payload: payload, callback: callback)
        }
        return ["http": http, "parseHtml": parseHtml, "prefGet": prefGet, "prefSet": prefSet, "webview": webview]
    }

    /// Bindings with no source state: isolated evaluation, hashing, Base64 and logging.
    private func utilityBindings() -> [String: Any] {
        let evaluate: @convention(block) (String) -> String? = { script in
            do {
                return try JavaScriptEvaluator.evaluate(script)
            } catch {
                Self.throwInJavaScript(error.localizedDescription)
                return nil
            }
        }
        let md5: @convention(block) (String) -> String = { text in
            Insecure.MD5.hash(data: Data(text.utf8)).map { String(format: "%02x", $0) }.joined()
        }
        let sha256: @convention(block) (String) -> String = { text in
            SHA256.hash(data: Data(text.utf8)).map { String(format: "%02x", $0) }.joined()
        }
        let base64Encode: @convention(block) (String) -> String = { Data($0.utf8).base64EncodedString() }
        let base64Decode: @convention(block) (String) -> String? = { text in
            Data(base64Encoded: text, options: .ignoreUnknownCharacters).flatMap { String(data: $0, encoding: .utf8) }
        }
        let log: @convention(block) (String, String) -> Void = { [weak self] level, message in
            switch level {
            case "error": self?.logger.error("\(message, privacy: .public)")
            case "warn": self?.logger.warning("\(message, privacy: .public)")
            default: self?.logger.debug("\(message, privacy: .public)")
            }
        }
        return [
            "evaluate": evaluate, "md5": md5, "sha256": sha256,
            "base64Encode": base64Encode, "base64Decode": base64Decode, "log": log,
        ]
    }

    private static func throwInJavaScript(_ message: String) {
        guard let context = JSContext.current() else { return }
        context.exception = JSValue(newErrorFromMessage: message, in: context)
    }

    private func preferenceJSON(source index: Int, key: String) -> String? {
        guard sources.indices.contains(index) else { return nil }
        let storageKey = sources[index].preferences.storageKey(key)
        guard let value = environment.defaults.object(forKey: storageKey),
              JSONSerialization.isValidJSONObject([value]),
              let data = try? JSONSerialization.data(withJSONObject: value, options: .fragmentsAllowed)
        else { return nil }
        return String(bytes: data, encoding: .utf8)
    }

    private func setPreference(source index: Int, key: String, json: String) {
        guard sources.indices.contains(index) else { return }
        let preferences = sources[index].preferences
        let value = try? JSONSerialization.jsonObject(with: Data(json.utf8), options: .fragmentsAllowed)
        switch value {
        case let bool as Bool: preferences.set(bool, for: key)
        case let string as String: preferences.set(string, for: key)
        case let strings as [String]: preferences.set(Set(strings), for: key)
        default: preferences.removeValue(for: key)
        }
    }

    // MARK: - WebView for scripts

    private func performWebView(payload: String, callback: JSValue) {
        let callbackBox = UncheckedBox(callback)
        let runner = environment.webViewRunner
        Task { [self] in
            let outcome: (String?, String?)
            do {
                let request = try JSONDecoder().decode(WebViewRequest.self, from: Data(payload.utf8))
                guard let runner else { throw ExtensionError.script("This app has no WebView for extensions.") }
                let result = try await runner.run(request)
                outcome = try (nil, String(bytes: JSONEncoder().encode(result), encoding: .utf8))
            } catch {
                outcome = (recordingChallenge(error), nil)
            }
            queue.async {
                callbackBox.value.call(withArguments: [outcome.0 as Any? ?? NSNull(), outcome.1 as Any? ?? NSNull()])
            }
        }
    }

    /// The message handed to the script for `error`, remembered when it is a Cloudflare check.
    private func recordingChallenge(_ error: Error) -> String {
        let message = Self.message(for: error)
        if case let HTTPError.challenge(url) = error {
            challenges.record(message, url: url)
        }
        return message
    }

    // MARK: - HTTP for scripts

    struct HTTPPayload: Decodable {
        let source: Int
        let url: String
        let method: String
        let headers: [String: String]
        let body: String?
        let bodyBase64: String?
        let fetch: String?
        let initiator: String?
        let cookies: [[String]]
        let rateLimit: Int?
        let ensureSuccess: Bool
        let responseType: String
    }

    struct HTTPResult: Encodable {
        let status: Int
        let url: String
        let headers: [String: String]
        let body: String
    }

    private func performHTTP(payload: String, callback: JSValue) {
        let request: HTTPPayload
        do {
            request = try JSONDecoder().decode(HTTPPayload.self, from: Data(payload.utf8))
        } catch {
            callback.call(withArguments: ["Invalid HTTP request: \(error)", NSNull()])
            return
        }
        guard sources.indices.contains(request.source) else {
            callback.call(withArguments: ["Unknown source \(request.source)", NSNull()])
            return
        }
        let source = sources[request.source]
        let callbackBox = UncheckedBox(callback)
        Task { [self] in
            let outcome: (String?, String?)
            do {
                let result = try await send(request, with: source)
                outcome = try (nil, String(bytes: JSONEncoder().encode(result), encoding: .utf8))
            } catch {
                outcome = (recordingChallenge(error), nil)
            }
            queue.async {
                callbackBox.value.call(withArguments: [outcome.0 as Any? ?? NSNull(), outcome.1 as Any? ?? NSNull()])
            }
        }
    }

    private func send(_ payload: HTTPPayload, with source: LoadedSource) async throws -> HTTPResult {
        guard let url = URL(string: payload.url), url.scheme != nil else { throw HTTPError.invalidURL(payload.url) }
        var request = URLRequest(url: url)
        request.httpMethod = payload.method
        for (name, value) in payload.headers {
            request.setValue(value, forHTTPHeaderField: name)
        }
        if let body = payload.bodyBase64.flatMap({ Data(base64Encoded: $0) }) ?? payload.body.map({ Data($0.utf8) }) {
            request.httpBody = body
        }
        let fetch: Fetch? = switch payload.fetch {
        case "document": .document
        case "xhr": .xhr
        case "image": .image
        default: nil
        }
        let initiated = payload.initiator.flatMap(URL.init(string:)).map { page in fetch?.from(page) } ?? fetch
        let limiter = payload.rateLimit
            .flatMap { source.rateLimiters.indices.contains($0) ? source.rateLimiters[$0] : nil }
        let cookies = payload.cookies.compactMap { $0.count == 2 ? ($0[0], $0[1]) : nil }

        let response = try await source.client.send(
            request,
            fetch: initiated,
            cookies: cookies,
            rateLimit: limiter,
            ensureSuccess: payload.ensureSuccess
        )
        let headers = Dictionary(
            response.response.allHeaderFields.compactMap { key, value in
                (key as? String).map { ($0.lowercased(), "\(value)") }
            },
            uniquingKeysWith: { first, _ in first }
        )
        let body = payload.responseType == "base64" ? response.data.base64EncodedString() : response.text
        return HTTPResult(
            status: response.statusCode,
            url: response.url?.absoluteString ?? payload.url,
            headers: headers,
            body: body
        )
    }

    // MARK: - Helpers

    private static func describe(_ exception: JSValue?) -> String {
        guard let exception else { return "Unknown JavaScript error" }
        var message = exception.toString() ?? "Unknown JavaScript error"
        if let stack = exception.objectForKeyedSubscript("stack")?.toString(), stack != "undefined", !stack.isEmpty {
            message += "\n\(stack)"
        }
        return message
    }

    private static func message(for error: Error) -> String {
        if let error = error as? LocalizedError, let description = error.errorDescription {
            return description
        }
        return error.localizedDescription
    }
}

public enum ExtensionError: Error, Equatable, Sendable, LocalizedError {
    case load(String)
    case script(String)
    case unsupportedAPI(required: Int, available: Int)
    case integrity(expected: String, actual: String)
    case notInstalled(String)

    public var errorDescription: String? {
        switch self {
        case let .load(message): "The extension could not be loaded: \(message)"
        case let .script(message): message
        case let .unsupportedAPI(required, available):
            "The extension needs host API \(required); this app provides \(available). Update the app."
        case let .integrity(expected, actual):
            "The downloaded extension does not match the repository (expected \(expected), got \(actual))."
        case let .notInstalled(pkg): "\(pkg) is not installed."
        }
    }
}

/// Challenge messages the script was given, newest kept, so its rethrown error can be traced.
private final class ChallengeLog: @unchecked Sendable {
    private let lock = NSLock()
    private var entries: [(message: String, url: URL)] = []

    func record(_ message: String, url: URL) {
        lock.withLock {
            entries.removeAll { $0.message == message }
            entries.append((message, url))
            if entries.count > 8 {
                entries.removeFirst()
            }
        }
    }

    /// The URL of a recorded challenge whose message `text` contains.
    func url(in text: String) -> URL? {
        lock.withLock { entries.last { text.contains($0.message) }?.url }
    }
}

/// Resumes a continuation once, ignoring later calls; a script may call back after it threw.
private final class ResumeOnce<T: Sendable>: @unchecked Sendable {
    private var continuation: CheckedContinuation<T, Error>?
    private let lock = NSLock()

    init(_ continuation: CheckedContinuation<T, Error>) {
        self.continuation = continuation
    }

    func resume(returning value: T) {
        take()?.resume(returning: value)
    }

    func resume(throwing error: Error) {
        take()?.resume(throwing: error)
    }

    private func take() -> CheckedContinuation<T, Error>? {
        lock.withLock {
            defer { continuation = nil }
            return continuation
        }
    }
}

/// Carries a value that is only used on the extension's queue across a `Task`.
private struct UncheckedBox<T>: @unchecked Sendable {
    let value: T

    init(_ value: T) {
        self.value = value
    }
}

private struct AnyEncodable: Encodable {
    let value: any Encodable

    init(_ value: any Encodable) {
        self.value = value
    }

    func encode(to encoder: Encoder) throws {
        try value.encode(to: encoder)
    }
}
