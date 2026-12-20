import Foundation
import Testing
@testable import SourceRuntime

/// The client against a fake HTTP layer: the fixture's connection cases end in the same state, send the probe the
/// fixture names, and the address, add-on and repository calls read what the server answers.
struct YorinServerClientTests {
    private typealias JSON = [String: Any]

    /// Answers by path; records every request.
    private final class Fake: YorinServerHTTP, @unchecked Sendable {
        private let lock = NSLock()
        private var requests: [URLRequest] = []
        var answers: [String: YorinServerRules.Answer]
        var fallback: YorinServerRules.Answer

        init(_ answers: [String: YorinServerRules.Answer] = [:], fallback: YorinServerRules.Answer = .unreachable) {
            self.answers = answers
            self.fallback = fallback
        }

        var sent: [URLRequest] {
            lock.withLock { requests }
        }

        func send(_ request: URLRequest) async -> YorinServerRules.Answer {
            lock.withLock { requests.append(request) }
            return answers[request.url?.path ?? ""] ?? fallback
        }
    }

    private static let token = "WW9yaW5FeGFtcGxlVG9rZW4tbm90LWEtc2VjcmV0ISE"
    private static let base = "http://10.0.0.5:4610"

    private static func fixture() throws -> JSON {
        var url = URL(fileURLWithPath: #filePath)
        for _ in 0 ..< 7 {
            url.deleteLastPathComponent()
        }
        let data = try Data(contentsOf: url.appendingPathComponent("contracts/fixtures/yorin-server/connection.json"))
        return try #require(JSONSerialization.jsonObject(with: data) as? JSON)
    }

    private static func answer(_ value: Any?) -> YorinServerRules.Answer {
        guard let json = value as? JSON, json["unreachable"] as? Bool != true else { return .unreachable }
        return YorinServerRules.Answer(status: json["status"] as? Int, body: json["body"] as? String ?? "")
    }

    @Test func connectionCasesThroughTheClient() async throws {
        let file = try Self.fixture()
        let probes = try #require(file["probes"] as? [String: JSON])
        for c in try #require(file["cases"] as? [JSON]) {
            let name = Comment(rawValue: c["name"] as? String ?? "")
            let expect = try #require(c["expect"] as? JSON)
            let saved = c["saved"] as? JSON ?? [:]
            let urls = YorinServerRules.Urls(baseUrl: Self.base, token: Self.token)
            let probePath = c["probe"] is NSNull ? nil : c["probe"]
            let http = Fake()
            http.answers = [
                "/yorin.json": Self.answer(c["info"]),
            ]
            http.fallback = probePath == nil ? .unreachable : Self.answer(probePath)
            let check = await YorinServerClient(http: http).check(
                baseUrl: Self.base, token: saved["hasToken"] as? Bool == true ? Self.token : nil,
                savedRemoteId: saved["remoteId"] as? String
            )
            #expect(check.state.rawValue == expect["state"] as? String, name)
            #expect(check.probeEngine == expect["probeEngine"] as? String, name)
            #expect(check.readyEngines == (expect["readyEngines"] as? [String]), name)
            let sent = http.sent
            if let engine = expect["probeEngine"] as? String {
                #expect(sent.count == 2, name)
                let spec = try #require(probes[engine], name)
                let last = try #require(sent.last, name)
                #expect(last.httpMethod ?? "GET" == spec["method"] as? String, name)
                #expect(
                    last.url?.absoluteString == "\(urls.baseUrl)/\(Self.token)/\(spec["path"] as? String ?? "")",
                    name
                )
                if let body = spec["body"] as? String {
                    #expect(String(decoding: last.httpBody ?? Data(), as: UTF8.self) == body, name)
                }
            } else {
                #expect(sent.count == 1, name)
            }
        }
    }

    @Test func addonsAndReposAreRead() async throws {
        let urls = YorinServerRules.Urls(baseUrl: Self.base, token: Self.token)
        let http = Fake([
            "/\(Self.token)/addons": .init(status: 200, body: """
            [{"internalName":"ExampleProvider","name":"Example","manifestUrl":"x"},{"name":"no internal name"}]
            """),
            "/\(Self.token)/repos": .init(status: 200, body: """
            [{"url":"https://cs.example.org/repo.json","name":"Example Streams","extensions":[{"internalName":"ExampleProvider","name":"Example","version":"3","installedVersion":null},{"internalName":"Other"}]}]
            """),
        ])
        let client = YorinServerClient(http: http)
        #expect(try await client.addons(urls) == [YorinServerAddon(internalName: "ExampleProvider", name: "Example")])
        let repos = try await client.repos(urls)
        #expect(repos.map(\.name) == ["Example Streams"])
        #expect(repos.first?.extensionCount == 2)
        #expect(repos.first?.extensions.first?.isInstalled == false)
    }

    /// The engine sends CloudStream's version numbers as JSON numbers: an installed one must read as installed.
    @Test func numericVersionsMarkAnExtensionInstalled() async throws {
        let urls = YorinServerRules.Urls(baseUrl: Self.base, token: Self.token)
        let http = Fake([
            "/\(Self.token)/repos": .init(status: 200, body: """
            [{"url":"https://cs.example.org/repo.json","name":"Example Streams","extensions":[{"internalName":"ExampleProvider","name":"Example","version":12,"installedVersion":12},{"internalName":"Other","version":3,"installedVersion":null}]}]
            """),
        ])
        let repos = try await YorinServerClient(http: http).repos(urls)
        let exts = try #require(repos.first?.extensions)
        #expect(exts.map(\.isInstalled) == [true, false])
        #expect(exts.first?.installedVersion == "12")
        #expect(exts.last?.version == "3")
    }

    @Test func addingARepoSendsItsUrlAndReadsTheRefusal() async throws {
        let urls = YorinServerRules.Urls(baseUrl: Self.base, token: Self.token)
        let http = Fake(["/\(Self.token)/repos": .init(
            status: 400,
            body: #"{"error":"Not a CloudStream repository"}"#
        )])
        let client = YorinServerClient(http: http)
        await #expect(throws: YorinServerError.message("Not a CloudStream repository")) {
            _ = try await client.addRepo(urls, url: "https://example.org/x.json")
        }
        let request = try #require(http.sent.first)
        #expect(request.httpMethod == "POST")
        #expect(String(decoding: request.httpBody ?? Data(), as: UTF8.self).contains("https://example.org/x.json"))
        http.answers["/\(Self.token)/repos"] = .init(
            status: 200,
            body: #"{"url":"https://example.org/x.json","name":"X","extensions":[]}"#
        )
        #expect(try await client.addRepo(urls, url: "https://example.org/x.json").name == "X")
    }

    @Test func removingARepoSendsDeleteWithItsEncodedUrl() async throws {
        let urls = YorinServerRules.Urls(baseUrl: Self.base, token: Self.token)
        let http = Fake(["/\(Self.token)/repos": .init(status: 200, body: #"{"removed":true}"#)])
        try await YorinServerClient(http: http).removeRepo(urls, url: "https://example.org/a b/repo.json?x=1")
        let request = try #require(http.sent.first)
        #expect(request.httpMethod == "DELETE")
        #expect(request.url?.query == "url=https%3A%2F%2Fexample.org%2Fa%20b%2Frepo.json%3Fx%3D1")
    }

    @Test func noAnswerThrows() async {
        let urls = YorinServerRules.Urls(baseUrl: Self.base, token: Self.token)
        await #expect(throws: YorinServerError.failed(nil)) {
            _ = try await YorinServerClient(http: Fake()).addons(urls)
        }
    }
}

struct SuwayomiRepoTests {
    @Test func readsBothShapes() {
        #expect(SuwayomiParse.extensionRepos(["settings": ["extensionRepos": ["https://example.org/index.min.json"]]])
            == ["https://example.org/index.min.json"])
        #expect(SuwayomiParse.extensionRepos(["setSettings": ["settings": ["extensionRepos": ["a", "b"]]]]) == [
            "a",
            "b",
        ])
        #expect(SuwayomiParse.extensionRepos([:]).isEmpty)
    }
}
