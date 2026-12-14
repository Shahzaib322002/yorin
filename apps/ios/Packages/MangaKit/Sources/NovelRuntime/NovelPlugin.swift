import Foundation
import NovelCore

/// A loaded LNReader plugin: one JavaScriptCore context, typed calls, 60 s per call.
public final class NovelPlugin: Sendable {
    /// The limit of one call (host contract: "the 60 s limit per call is the host's").
    public static let callTimeout: Duration = .seconds(60)

    public let description: NovelPluginDescription
    private let context: NovelJSContext
    private let timeout: Duration

    /// Loads `source` (a compiled plugin bundle) into a new context and reads `describe()`.
    public init(
        source: String,
        pluginID: String,
        transport: any NovelHTTPTransport = HTTPClientNovelTransport(),
        storage: any NovelPluginStorage = UserDefaultsNovelPluginStorage(),
        timeout: Duration = NovelPlugin.callTimeout
    ) throws {
        context = try NovelJSContext(source: source, pluginID: pluginID, transport: transport, storage: storage)
        self.timeout = timeout
        let json = try context.describe()
        if let error = NovelJSContext.error(in: json) {
            throw NovelRuntimeError.load((error as? NovelRuntimeError)?.errorDescription ?? "\(error)")
        }
        do {
            description = try JSONDecoder().decode(NovelPluginDescription.self, from: Data(json.utf8))
        } catch {
            throw NovelRuntimeError.load("describe() returned unexpected data")
        }
    }

    deinit {
        context.dispose()
    }

    public var sourceID: Int64 {
        NovelIDs.lnreaderSourceID(pluginID: description.id)
    }

    // MARK: Typed calls

    /// `showLatestNovels` and `filters` (`{key: {type, value}}`) are left out when default.
    public func popularNovels(
        page: Int,
        showLatest: Bool = false,
        filters: [String: NovelFilterValue] = [:]
    ) async throws -> [NovelItem] {
        var options: [String: NovelJSON] = [:]
        if showLatest {
            options["showLatestNovels"] = .bool(true)
        }
        if !filters.isEmpty {
            options["filters"] = try JSONDecoder().decode(NovelJSON.self, from: JSONEncoder().encode(filters))
        }
        return try await call("popularNovels", [.number(Double(page)), .object(options)])
    }

    public func searchNovels(_ term: String, page: Int) async throws -> [NovelItem] {
        try await call("searchNovels", [.string(term), .number(Double(page))])
    }

    public func parseNovel(path: String) async throws -> SourceNovel {
        try await call("parseNovel", [.string(path)])
    }

    /// One page of chapters of a paged plugin (`pages` start at "1").
    public func parsePage(path: String, page: String) async throws -> SourcePage {
        try await call("parsePage", [.string(path), .string(page)])
    }

    /// The chapter's HTML.
    public func parseChapter(path: String) async throws -> String {
        try await call("parseChapter", [.string(path)])
    }

    public func filterSuggestions(filterKey: String, query: String) async throws -> [NovelFilterOption] {
        try await call("getFilterSuggestions", [.string(filterKey), .string(query)])
    }

    /// The plugin's own `resolveUrl`, else `site/path`.
    public func resolveURL(path: String, isNovel: Bool = false) async throws -> String {
        try await call("resolveUrl", [.string(path), .bool(isNovel)])
    }

    /// The whole-novel files the plugin offers for `path` (a plugin without `getBookFiles` throws a `plugin` error).
    public func bookFiles(path: String) async throws -> [NovelBookFile] {
        try await call("getBookFiles", [.string(path)])
    }

    /// Turns a listed candidate into the file's own address, right before a download, never cached (a plugin without
    /// `resolveBookFile` throws a `plugin` error).
    /// `progress` receives the plugin's `reportProgress` updates while this call runs; cancelling the calling task
    /// stops the call, its timers and its updates.
    public func resolveBookFile(
        _ candidate: NovelBookFile,
        novelPath: String,
        progress: (@Sendable (NovelResolveProgress) -> Void)? = nil
    ) async throws -> NovelBookFile {
        let entry = try JSONDecoder().decode(NovelJSON.self, from: JSONEncoder().encode(candidate))
        return try await call("resolveBookFile", [entry, .string(novelPath)], progress: progress)
    }

    // MARK: Raw calls

    /// `invoke(method, argsJSON)`: the reply JSON as the runtime wrote it. A failure reply is returned as is.
    public func invokeRaw(
        _ method: String,
        argumentsJSON: String,
        progress: (@Sendable (NovelResolveProgress) -> Void)? = nil
    ) async throws -> String {
        let context = context
        let timeout = timeout
        return try await withThrowingTaskGroup(of: String.self) { group in
            group.addTask { try await context.invoke(method, argumentsJSON: argumentsJSON, progress: progress) }
            group.addTask {
                try await Task.sleep(for: timeout)
                throw NovelRuntimeError.timeout(method: method, seconds: Double(timeout.components.seconds))
            }
            defer { group.cancelAll() }
            guard let first = try await group.next() else {
                throw NovelRuntimeError.timeout(method: method, seconds: Double(timeout.components.seconds))
            }
            return first
        }
    }

    private func call<Value: Decodable>(
        _ method: String,
        _ arguments: [NovelJSON],
        progress: (@Sendable (NovelResolveProgress) -> Void)? = nil
    ) async throws -> Value {
        let argumentsJSON = try String(bytes: JSONEncoder().encode(arguments), encoding: .utf8) ?? "[]"
        let reply = try await invokeRaw(method, argumentsJSON: argumentsJSON, progress: progress)
        if let error = NovelJSContext.error(in: reply) {
            throw error
        }
        do {
            // Fragments (a bare string) are valid replies; wrap them so one decoder handles every shape.
            return try JSONDecoder().decode(Value.self, from: Data(reply.utf8))
        } catch {
            throw NovelRuntimeError.invalidResult(method: method, reason: "\(error)")
        }
    }
}
