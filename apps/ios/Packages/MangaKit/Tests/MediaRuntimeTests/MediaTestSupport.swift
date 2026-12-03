import Foundation
@testable import MediaRuntime

/// The copied extension-repo fixtures: `Fixtures/<site>/tests.json` + `fixtures/`, and the built
/// scripts in `Fixtures/scripts/`.
enum MediaFixtures {
    static let root: URL = Bundle.module.resourceURL!.appendingPathComponent("Fixtures", isDirectory: true)

    static func data(_ path: String) throws -> Data {
        try Data(contentsOf: root.appendingPathComponent(path))
    }

    static func text(_ path: String) throws -> String {
        try String(contentsOf: root.appendingPathComponent(path), encoding: .utf8)
    }

    static func tests(_ site: String) throws -> JSONValue {
        try JSONValue.parse(text("\(site)/tests.json"))
    }

    /// A media case of a site's tests.json, by name.
    static func mediaCase(_ site: String, _ name: String) throws -> JSONValue {
        let cases = try tests(site)["media"]?.array ?? []
        guard let found = cases.first(where: { $0["name"]?.string == name }) else {
            throw FixtureError("no media case \(name) in \(site)")
        }
        return found
    }

    /// The extension repo checkout beside this one (any ancestor's sibling), if there is one.
    static func extensionsRepo(from file: String = #filePath) -> URL? {
        if let path = ProcessInfo.processInfo.environment["MEDIA_EXTENSIONS_REPO"] {
            return URL(fileURLWithPath: path)
        }
        var directory = URL(fileURLWithPath: file).deletingLastPathComponent()
        while directory.pathComponents.count > 1 {
            let candidate = directory.appendingPathComponent("tachiyomi-ios-extensions", isDirectory: true)
            if FileManager.default.fileExists(atPath: candidate.appendingPathComponent("sdk/media").path) {
                return candidate
            }
            directory.deleteLastPathComponent()
        }
        return nil
    }
}

struct FixtureError: Error, CustomStringConvertible {
    let description: String
    init(_ description: String) {
        self.description = description
    }
}

/// Swift port of the extension repo's `mediaFixtureTransport`: tests.json routes (exact URL or
/// `"match": "prefix"`, fragment ignored, optional `status`/`headers`), everything else a 404,
/// URL `rewrite`s first, and a segment request is a failure.
final class FixtureTransport: MediaHTTPTransport, @unchecked Sendable {
    private struct Route {
        let url: String
        let prefix: Bool
        let status: Int
        let headers: [String: String]
        let file: String
    }

    private static let segmentExtensions: Set<String> = [
        "ts", "m4s", "aac", "m4a", "m4v", "mp4", "fmp4", "cmfv", "cmfa", "mkv", "webm",
    ]

    private let routes: [Route]
    private let directory: URL
    private let rewrite: [String: String]
    private let lock = NSLock()
    private(set) var requests: [MediaHTTPRequest] = []
    private(set) var unmatched: [String] = []
    private(set) var segments: [String] = []

    init(site: String, rewrite: [String: String] = [:]) throws {
        let tests = try MediaFixtures.tests(site)
        routes = (tests["routes"]?.array ?? []).map { route in
            Route(
                url: route["url"]?.string ?? "",
                prefix: route["match"]?.string == "prefix",
                status: route["status"]?.int ?? 200,
                headers: (route["headers"]?.object ?? [:]).compactMapValues(\.string),
                file: route["file"]?.string ?? ""
            )
        }
        directory = MediaFixtures.root.appendingPathComponent(site, isDirectory: true)
        self.rewrite = rewrite
    }

    func send(_ request: MediaHTTPRequest) async throws -> MediaHTTPExchange {
        var url = String(request.url.split(separator: "#", maxSplits: 1, omittingEmptySubsequences: false).first ?? "")
        for (from, to) in rewrite where url.hasPrefix(from) {
            url = to + url.dropFirst(from.count)
        }
        lock.withLock { requests.append(request) }
        let path = String(url.split(separator: "?", maxSplits: 1, omittingEmptySubsequences: false).first ?? "")
        let last = path.split(separator: "/").last.map(String.init) ?? ""
        let ext = last.contains(".") ? String(last.split(separator: ".").last ?? "").lowercased() : ""
        if Self.segmentExtensions.contains(ext) {
            lock.withLock { segments.append(url) }
            throw FixtureError("segment requested: \(url) (sources must never fetch media segments)")
        }
        guard let route = routes.first(where: { $0.prefix ? url.hasPrefix($0.url) : url == $0.url }) else {
            lock.withLock { unmatched.append(url) }
            return MediaHTTPExchange(
                status: 404, url: url, headers: ["content-type": "text/plain"], body: Data("No fixture for \(url)".utf8)
            )
        }
        let body = try Data(contentsOf: directory.appendingPathComponent(route.file))
        var headers = ["content-type": Self.contentType(route.file)]
        for (name, value) in route.headers {
            headers[name.lowercased()] = value
        }
        return MediaHTTPExchange(status: route.status, statusText: "OK", url: url, headers: headers, body: body)
    }

    private static func contentType(_ file: String) -> String {
        if file.hasSuffix(".json") {
            return "application/json"
        }
        if file.hasSuffix(".m3u8") {
            return "application/vnd.apple.mpegurl"
        }
        if file.hasSuffix(".vtt") {
            return "text/vtt"
        }
        return "text/html; charset=utf-8"
    }
}

/// Answers every request with one closure; records requests.
final class ClosureTransport: MediaHTTPTransport, @unchecked Sendable {
    typealias Handler = @Sendable (MediaHTTPRequest) async throws -> MediaHTTPExchange
    private let handler: Handler
    private let lock = NSLock()
    private var recorded: [MediaHTTPRequest] = []

    init(_ handler: @escaping Handler) {
        self.handler = handler
    }

    var requests: [MediaHTTPRequest] {
        lock.withLock { recorded }
    }

    func send(_ request: MediaHTTPRequest) async throws -> MediaHTTPExchange {
        lock.withLock { recorded.append(request) }
        return try await handler(request)
    }
}

/// The Node harness's `checkMediaExpectations` and tests.json `paths`, in Swift.
enum MediaExpectations {
    /// Default arguments, as the harness's `mediaArgs`.
    static func arguments(_ call: String, _ given: [JSONValue]) -> [JSONValue] {
        func arg(_ index: Int, _ fallback: JSONValue) -> JSONValue {
            index < given.count ? given[index] : fallback
        }
        switch call {
        case "search": return [arg(0, ""), arg(1, 1), arg(2, .object([:]))]
        case "getHome": return [arg(0, .object([:]))]
        case "getHomePage": return [arg(0, ""), arg(1, 2), arg(2, .object([:]))]
        case "getDetail", "getEpisodes", "getVideoSources": return [arg(0, ""), arg(1, .object([:]))]
        default: return given
        }
    }

    static func check(call: String, result: JSONValue, expect: [String: JSONValue]) -> [String] {
        let list = result.array
        let episodes: [JSONValue]? = call == "getDetail" ? (result["episodes"]?.array ?? [])
            : call == "getEpisodes" ? (list ?? []) : nil
        var failures: [String] = []
        for (name, wanted) in expect {
            if let failure = checkOne(name, wanted, result: result, list: list, episodes: episodes) {
                failures.append(failure)
            }
        }
        return failures
    }

    private static func checkOne(
        _ name: String,
        _ wanted: JSONValue,
        result: JSONValue,
        list: [JSONValue]?,
        episodes: [JSONValue]?
    ) -> String? {
        switch name {
        case "minResults":
            (list?.count ?? -1) >= (wanted.int ?? 0) ? nil : "expected at least \(wanted) results"
        case "firstTitleMatches":
            matches(list?.first?["title"]?.string, wanted.string) ? nil : "first title does not match \(wanted)"
        case "titleMatches":
            matches(result["title"]?.string, wanted.string) ? nil : "title does not match \(wanted)"
        case "hasEpisodes":
            (episodes?.isEmpty == false) == (wanted.bool ?? false) ? nil : "hasEpisodes mismatch"
        case "malId":
            result["malId"]?.int == wanted.int ? nil : "malId = \(String(describing: result["malId"]))"
        case "count":
            (episodes ?? list)?.count == wanted.int ? nil : "count = \((episodes ?? list)?.count ?? -1)"
        case "monotonic":
            monotonic(episodes ?? []) || wanted.bool == false ? nil : "episode numbers are not increasing"
        default:
            checkStreams(name, wanted, result: result, list: list)
        }
    }

    private static func checkStreams(_ name: String, _ wanted: JSONValue, result: JSONValue, list: [JSONValue]?)
        -> String? {
        switch name {
        case "someHls":
            let some = list?.contains { $0["container"]?.string == "hls" } ?? false
            return some == (wanted.bool ?? false) ? nil : "someHls mismatch"
        case "headersHaveReferer":
            let all = !(list ?? []).isEmpty && (list ?? []).allSatisfy { source in
                (source["headers"]?.object ?? [:])
                    .contains { $0.key.lowercased() == "referer" && $0.value.string != nil }
            }
            return all || wanted.bool == false ? nil : "every source should carry a Referer header"
        case "subtitleLangs":
            let langs = Set((list ?? []).flatMap { ($0["subtitles"]?.array ?? []).compactMap { $0["lang"]?.string } })
            let missing = wanted.strings.filter { !langs.contains($0) }
            return missing.isEmpty ? nil : "missing subtitle languages \(missing); have \(langs.sorted())"
        case "paths":
            let failures = paths(result, wanted.object ?? [:])
            return failures.isEmpty ? nil : failures.joined(separator: "; ")
        case "error":
            return nil
        default:
            return "unknown expectation \(name)"
        }
    }

    static func paths(_ result: JSONValue, _ wanted: [String: JSONValue]) -> [String] {
        wanted.compactMap { path, expected in
            let actual = result.value(atPath: path)
            if let contains = expected["contains"]?.string {
                return actual?.string?.contains(contains) == true ? nil : "\(path) does not contain \(contains)"
            }
            if let bound = expected["gt"]?.double {
                return (actual?.double ?? -.infinity) > bound ? nil : "\(path) is not > \(bound)"
            }
            return actual == expected ? nil : "\(path) = \(String(describing: actual)), expected \(expected)"
        }
    }

    private static func matches(_ text: String?, _ pattern: String?) -> Bool {
        guard let text, let pattern else { return false }
        return text.range(of: pattern, options: [.regularExpression, .caseInsensitive]) != nil
    }

    private static func monotonic(_ episodes: [JSONValue]) -> Bool {
        let numbers = episodes.compactMap { $0["number"]?.double }
        guard !numbers.isEmpty, numbers.count == episodes.count else { return false }
        return zip(numbers, numbers.dropFirst()).allSatisfy { $0 < $1 }
    }
}
