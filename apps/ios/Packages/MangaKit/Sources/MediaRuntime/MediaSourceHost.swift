import Foundation
import MediaCore

/// One loaded media source: its own JavaScriptCore context with the media prelude and the
/// source's script, and the calls the app makes (docs/MEDIA-HOST.md "Calls").
///
/// Errors: `ChallengeRequired` (offer the WebView, never solve it), `SourceError` (the script
/// failed), `MediaRuntimeError.timeout`, `CancellationError` when the calling task is cancelled.
public actor MediaSourceHost {
    public struct Configuration: Sendable, Hashable {
        /// The limit for browse and detail calls.
        public var callTimeout: Duration
        /// The limit for `getVideoSources`, which often walks several embed hosts.
        public var videoSourcesTimeout: Duration

        public init(callTimeout: Duration = .seconds(60), videoSourcesTimeout: Duration = .seconds(90)) {
            self.callTimeout = callTimeout
            self.videoSourcesTimeout = videoSourcesTimeout
        }
    }

    /// The source's `__SOURCE_ID` (`id` in the repository index).
    public nonisolated let scriptID: String
    /// What `describe()` reported at load: format, info, declared settings, methods.
    public nonisolated let description: MediaSourceDescription
    public nonisolated let configuration: Configuration
    private let context: MediaJSContext?
    private let native: (any MediaNativeBackend)?
    private var settings: [String: JSONValue]

    /// Loads `script` in a new context: bridge, prelude, script, registration.
    ///
    /// - Parameters:
    ///   - scriptID: the `__SOURCE_ID` the script sees.
    ///   - settings: the user's values for the keys the source declares (secrets included).
    public init(
        script: String,
        scriptID: String,
        name: String? = nil,
        settings: [String: JSONValue] = [:],
        transport: any MediaHTTPTransport = URLSessionMediaTransport(),
        configuration: Configuration = Configuration()
    ) throws {
        let context = try MediaJSContext(
            script: script,
            name: name ?? scriptID,
            sourceID: scriptID,
            settings: settings,
            transport: transport
        )
        self.scriptID = scriptID
        self.context = context
        native = nil
        self.settings = settings
        self.configuration = configuration
        description = context.description
    }

    /// A source that is not a script: a native backend answers the same calls (Aniyomi extensions on this iPhone).
    public init(
        native: any MediaNativeBackend,
        scriptID: String,
        description: MediaSourceDescription,
        configuration: Configuration = Configuration()
    ) {
        self.scriptID = scriptID
        self.description = description
        self.configuration = configuration
        context = nil
        self.native = native
        settings = [:]
    }

    deinit {
        context?.dispose()
    }

    // MARK: Calls

    public func getInfo() async throws -> MediaSourceInfo {
        try await MediaSourceInfo(json: invoke("getInfo", []))
    }

    public func getHome(options: MediaCallOptions = .none) async throws -> [MediaHomeSection] {
        try await list(invoke("getHome", [options.json]), method: "getHome").map(MediaHomeSection.init(json:))
    }

    public func getHomePage(rowId: String, page: Int, options: MediaCallOptions = .none) async throws -> [MediaItem] {
        let result = try await invoke("getHomePage", [.string(rowId), .number(Double(page)), options.json])
        return try MediaItem.list(.array(list(result, method: "getHomePage")))
    }

    public func search(query: String, page: Int = 1, options: MediaCallOptions = .none) async throws -> [MediaItem] {
        let result = try await invoke("search", [.string(query), .number(Double(page)), options.json])
        return try MediaItem.list(.array(list(result, method: "search")))
    }

    public func getDetail(url: String, options: MediaCallOptions = .none) async throws -> MediaDetail {
        let result = try await invoke("getDetail", [.string(url), options.json])
        guard result.object != nil else {
            throw MediaRuntimeError.invalidResult(method: "getDetail", reason: "not an object")
        }
        return MediaDetail(json: result)
    }

    public func getEpisodes(url: String, options: MediaCallOptions = .none) async throws -> [MediaEpisode] {
        let result = try await invoke("getEpisodes", [.string(url), options.json])
        return try MediaEpisode.list(.array(list(result, method: "getEpisodes")))
    }

    /// The streams for an episode, normalised by the prelude and mapped to MediaCore models.
    /// Send each stream's `headers` with every request for it (playlist, segments, keys, subtitles).
    public func getVideoSources(episodeUrl: String, options: MediaCallOptions = .none) async throws -> [MediaStream] {
        let result = try await invoke(
            "getVideoSources",
            [.string(episodeUrl), options.json],
            timeout: configuration.videoSourcesTimeout
        )
        return try MediaStreamMapping.streams(from: .array(list(result, method: "getVideoSources")))
    }

    /// The settings the source declares now (`describe()` captured them at load as well).
    public func getSettings() async throws -> [MediaSettingDef] {
        try await MediaSettingDef.list(.array(list(invoke("getSettings", []), method: "getSettings")))
    }

    // MARK: Settings

    /// The values the script currently sees in `__settings[__SOURCE_ID]`.
    public var currentSettings: [String: JSONValue] {
        settings
    }

    /// Replaces the script's `__settings` with `values` (the whole object, as the contract asks).
    public func updateSettings(_ values: [String: JSONValue]) async {
        settings = values
        await context?.setSettings(values)
    }

    // MARK: Raw calls

    /// Calls `method` with `arguments` and returns the raw JSON result, for tools and tests.
    public func invoke(_ method: String, _ arguments: [JSONValue], timeout: Duration? = nil) async throws -> JSONValue {
        let limit = timeout ?? configuration.callTimeout
        let argumentsJSON = JSONValue.array(arguments).jsonString
        if let native {
            return try await withThrowingTaskGroup(of: JSONValue.self) { group in
                group.addTask { try await native.invoke(method, arguments) }
                group.addTask {
                    try await Task.sleep(for: limit)
                    throw MediaRuntimeError.timeout(method: method, seconds: Self.seconds(limit))
                }
                defer { group.cancelAll() }
                guard let first = try await group.next() else { throw CancellationError() }
                return first
            }
        }
        guard let context else { throw CancellationError() }
        let json = try await withThrowingTaskGroup(of: String.self) { group in
            group.addTask { try await context.invoke(method, argumentsJSON: argumentsJSON) }
            group.addTask {
                try await Task.sleep(for: limit)
                throw MediaRuntimeError.timeout(method: method, seconds: Self.seconds(limit))
            }
            defer { group.cancelAll() }
            guard let first = try await group.next() else { throw CancellationError() }
            return first
        }
        do {
            return try JSONValue.parse(json)
        } catch {
            throw MediaRuntimeError.invalidResult(method: method, reason: "not JSON")
        }
    }

    private func list(_ value: JSONValue, method: String) throws -> [JSONValue] {
        if value.isNull {
            return []
        }
        guard let array = value.array
        else { throw MediaRuntimeError.invalidResult(method: method, reason: "not a list") }
        return array
    }

    private static func seconds(_ duration: Duration) -> Double {
        let parts = duration.components
        return Double(parts.seconds) + Double(parts.attoseconds) / 1e18
    }
}

/// What answers a media source's calls when it is not a script: the same methods and result shapes as a script's
/// (`getHome`, `getHomePage`, `search`, `getDetail`, `getEpisodes`, `getVideoSources`, `getSettings`).
public protocol MediaNativeBackend: Sendable {
    func invoke(_ method: String, _ arguments: [JSONValue]) async throws -> JSONValue
}
