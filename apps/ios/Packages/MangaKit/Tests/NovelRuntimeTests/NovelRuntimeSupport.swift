import Foundation
@testable import NovelRuntime

/// Replays `plugins/example/http.json` (or another recording file): a recording matches on method, url and (when it
/// has one) body. Requests that match the same recordings are answered in turn; the last answer repeats.
final class FixtureTransport: NovelHTTPTransport, @unchecked Sendable {
    private struct Recording {
        var method: String
        var url: String
        var body: String?
        var response: NovelHTTPResponse
    }

    private let lock = NSLock()
    private var recordings: [Recording] = []
    private var log: [String] = []
    private var served: [String: Int] = [:]

    init(file: String = "http.json") throws {
        let http = try NovelFixtures.json("plugins/example/\(file)")
        for item in http["recordings"] as? [[String: Any]] ?? [] {
            var body = Data((item["body"] as? String ?? "").utf8)
            if let file = item["bodyFile"] as? String {
                body = try NovelFixtures.data("plugins/example/\(file)")
            }
            let url = item["url"] as? String ?? ""
            recordings.append(Recording(
                method: item["method"] as? String ?? "GET",
                url: url,
                body: item["bodyFile"] != nil ? item["body"] as? String : nil,
                response: NovelHTTPResponse(
                    status: item["status"] as? Int ?? 200,
                    url: url,
                    headers: item["headers"] as? [String: String] ?? [:],
                    body: body
                )
            ))
        }
    }

    var requests: [String] {
        lock.withLock { log }
    }

    func send(_ request: NovelHTTPRequest) async throws -> NovelHTTPResponse {
        let body = request.body.flatMap { String(bytes: $0, encoding: .utf8) }
        lock.withLock { log.append("\(request.method) \(request.url)") }
        let hit = lock.withLock { () -> Recording? in
            let matches = recordings.filter {
                $0.method == request.method && $0.url == request.url && ($0.body == nil || $0.body == body)
            }
            let key = "\(request.method) \(request.url) \(body ?? "")"
            let turn = served[key, default: 0]
            served[key] = turn + 1
            return matches.isEmpty ? nil : matches[min(turn, matches.count - 1)]
        }
        guard let hit else { throw URLError(.cannotFindHost) }
        return hit.response
    }
}

func pluginSource(_ name: String) throws -> String {
    try String(bytes: NovelFixtures.data("plugins/example/\(name)"), encoding: .utf8) ?? ""
}

/// JSON text to a Foundation value, fragments allowed.
func jsonObject(_ text: String) throws -> Any {
    try JSONSerialization.jsonObject(with: Data(text.utf8), options: [.fragmentsAllowed])
}

func jsonText(_ value: Any) throws -> String {
    let data = try JSONSerialization.data(withJSONObject: value, options: [.fragmentsAllowed, .withoutEscapingSlashes])
    return String(bytes: data, encoding: .utf8) ?? ""
}
