import Foundation
import Testing
@testable import SourceRuntime

/// `contracts/fixtures/yorin-server`: the client rules every Yorin app must pass (Android and desktop read the same
/// files).
struct YorinServerFixturesTests {
    private typealias JSON = [String: Any]

    private static func load(_ name: String) throws -> JSON {
        var url = URL(fileURLWithPath: #filePath)
        // YorinServerFixturesTests.swift, SourceRuntimeTests, Tests, MangaKit, Packages, ios, apps.
        for _ in 0 ..< 7 {
            url.deleteLastPathComponent()
        }
        let data = try Data(contentsOf: url.appendingPathComponent("contracts/fixtures/yorin-server/\(name).json"))
        return try #require(JSONSerialization.jsonObject(with: data) as? JSON)
    }

    private static func cases(_ file: JSON, _ key: String = "cases") -> [JSON] {
        file[key] as? [JSON] ?? []
    }

    private static func text(_ value: Any?) -> String? {
        value as? String
    }

    /// JSON `null`, a missing key and Optional.none are the same.
    private static func same(_ a: Any?, _ b: Any?) -> Bool {
        let na = a is NSNull ? nil : a
        let nb = b is NSNull ? nil : b
        switch (na, nb) {
        case (nil, nil): return true
        case let (x?, y?): return (x as AnyObject).isEqual(y)
        default: return false
        }
    }

    @Test func pairing() throws {
        let file = try Self.load("pairing")
        #expect(Self.cases(file).count > 40)
        for c in Self.cases(file) {
            let name = Self.text(c["name"]) ?? ""
            let expect = try #require(c["expect"] as? JSON, Comment(rawValue: name))
            let got = YorinServerRules.parsePairing(Self.text(c["input"]) ?? "")
            if let error = Self.text(expect["error"]) {
                #expect(
                    got == .invalid(YorinServerRules.PairingError(rawValue: error) ?? .empty),
                    Comment(rawValue: name)
                )
                continue
            }
            guard case let .address(baseUrl, token, remoteId) = got else {
                Issue.record("\(name): expected an address")
                continue
            }
            #expect(baseUrl == Self.text(expect["baseUrl"]), Comment(rawValue: name))
            #expect(token == Self.text(expect["token"]), Comment(rawValue: name))
            #expect(remoteId == Self.text(expect["remoteId"]), Comment(rawValue: name))
            #expect(YorinServerRules.serverIDKey(baseUrl) == Self.text(expect["serverIdKey"]), Comment(rawValue: name))
            #expect(
                String(YorinServerRules.serverID(baseUrl)) == Self.text(expect["serverId"]),
                Comment(rawValue: name)
            )
        }
        for c in Self.cases(file, "tokens") {
            #expect(
                YorinServerRules.token(Self.text(c["input"]) ?? "") == Self.text(c["expect"]),
                Comment(rawValue: Self.text(c["name"]) ?? "")
            )
        }
    }

    private static func engineJSON(_ e: YorinServerRules.Engine) -> JSON {
        [
            "id": e.id, "status": e.status, "usable": e.usable,
            "extensions": e.extensions.map { $0 as Any } ?? NSNull(),
            "version": e.version.map { $0 as Any } ?? NSNull(),
            "downloadBytes": e.downloadBytes.map { $0 as Any } ?? NSNull(),
            "error": e.error.map { $0 as Any } ?? NSNull(),
            "messageKey": e.messageKey,
        ]
    }

    @Test func serverInfo() throws {
        let file = try Self.load("server-info")
        #expect(Self.cases(file).count == 31)
        for c in Self.cases(file) {
            let name = Comment(rawValue: Self.text(c["name"]) ?? "")
            let expect = try #require(c["expect"] as? JSON)
            let info = YorinServerRules.parseInfo(Self.text(c["body"]) ?? "")
            if Self.text(expect["state"]) == "invalid" {
                #expect(info == nil, name)
                continue
            }
            let read = try #require(info, name)
            #expect(Self.text(expect["state"]) == (read.needsUpdate ? "updateYorin" : "ok"), name)
            #expect(Self.same(read.remoteId, expect["remoteId"]), name)
            #expect(read.name == Self.text(expect["name"]), name)
            #expect(Self.same(read.version, expect["version"]), name)
            #expect((expect["apiVersion"] as? Int) == read.apiVersion, name)
            guard !read.needsUpdate else {
                #expect(read.engines.isEmpty, name)
                continue
            }
            let engines = (expect["engines"] as? [JSON]) ?? []
            #expect(read.engines.count == engines.count, name)
            for (got, want) in zip(read.engines, engines) {
                let json = Self.engineJSON(got)
                for key in ["id", "status", "usable", "extensions", "version", "downloadBytes", "error", "messageKey"] {
                    #expect(Self.same(json[key], want[key]), Comment(rawValue: "\(name): \(key)"))
                }
            }
            #expect(read.engineLabels == (expect["engineLabels"] as? [String]), name)
        }
    }

    @Test func urls() throws {
        let file = try Self.load("urls")
        for c in Self.cases(file) {
            let name = Comment(rawValue: Self.text(c["name"]) ?? "")
            let expect = try #require(c["expect"] as? JSON)
            let urls = YorinServerRules.Urls(baseUrl: Self.text(c["baseUrl"]) ?? "", token: Self.text(c["token"]) ?? "")
            let pairs: [(String, String)] = [
                ("baseUrl", urls.baseUrl), ("serverIdKey", urls.serverIDKey), ("serverId", String(urls.serverID)),
                ("info", urls.info), ("bridgeStatus", urls.bridgeStatus), ("bridgeRepos", urls.bridgeRepos),
                ("bridgeAddons", urls.bridgeAddons), ("suwayomiBase", urls.suwayomiBase),
                ("suwayomiGraphql", urls.suwayomiGraphql), ("suwayomiServerIdKey", urls.suwayomiServerIDKey),
                ("suwayomiServerId", String(urls.suwayomiServerID)), ("mihonCall", urls.mihonCall),
            ]
            for (key, got) in pairs {
                #expect(got == Self.text(expect[key]), Comment(rawValue: "\(name.rawValue): \(key)"))
            }
            let names = c["internalNames"] as? [String] ?? []
            let addons = expect["addons"] as? [JSON] ?? []
            #expect(names.count == addons.count, name)
            for (internalName, want) in zip(names, addons) {
                #expect(urls.manifestUrl(internalName) == Self.text(want["manifestUrl"]), name)
                #expect(urls.addonKey(internalName) == Self.text(want["addonKey"]), name)
            }
        }
    }

    private static func answer(_ value: Any?) -> YorinServerRules.Answer? {
        guard let json = value as? JSON else { return nil }
        if json["unreachable"] as? Bool == true {
            return .unreachable
        }
        return YorinServerRules.Answer(status: json["status"] as? Int, body: text(json["body"]) ?? "")
    }

    @Test func connectionStates() throws {
        let file = try Self.load("connection")
        #expect(Set(file["states"] as? [String] ?? []) == Set(YorinServerRules.State.allCases.map(\.rawValue)))
        for c in Self.cases(file) {
            let name = Comment(rawValue: Self.text(c["name"]) ?? "")
            let expect = try #require(c["expect"] as? JSON)
            let saved = c["saved"] as? JSON ?? [:]
            let info = try #require(Self.answer(c["info"]), name)
            let probe = Self.answer(c["probe"])
            let state = YorinServerRules.state(
                savedRemoteId: Self.text(saved["remoteId"]), hasToken: saved["hasToken"] as? Bool ?? false,
                info: info, probe: probe
            )
            #expect(state.rawValue == Self.text(expect["state"]), name)
            #expect(state.messageKey == Self.text(expect["messageKey"]), name)
            #expect(state.paused == (expect["paused"] as? Bool), name)
            let read = YorinServerRules.parseInfo(info.body)
            let ready = state == .connected ? read.map(YorinServerRules.readyEngines) ?? [] : []
            #expect(ready == (expect["readyEngines"] as? [String]), name)
        }
    }

    @Test func repoLinks() throws {
        let file = try Self.load("repo-links")
        for c in Self.cases(file, "links") {
            let name = Comment(rawValue: Self.text(c["name"]) ?? "")
            let expect = try #require(c["expect"] as? JSON)
            let got = YorinServerRules.classifyLink(Self.text(c["input"]) ?? "")
            #expect(got.kind.rawValue == Self.text(expect["kind"]), name)
            #expect(Self.same(got.repoUrl, expect["repoUrl"]), name)
        }
        for c in Self.cases(file, "bodies") {
            let name = Comment(rawValue: Self.text(c["name"]) ?? "")
            let expect = try #require(c["expect"] as? JSON)
            let got = YorinServerRules.classifyBody(
                url: Self.text(c["url"]) ?? "", body: Self.text(c["body"]) ?? "", pluginList: Self.text(c["pluginList"])
            )
            #expect(got.kind.rawValue == Self.text(expect["kind"]), name)
            #expect(Self.same(got.url, expect["pluginListUrl"]), name)
        }
    }
}
