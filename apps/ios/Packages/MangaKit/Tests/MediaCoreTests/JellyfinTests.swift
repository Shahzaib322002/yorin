import Foundation
import Testing
@testable import MediaCore

/// `contracts/fixtures/jellyfin` against its answer key, `expected.json` (desktop and Android check the same).
struct JellyfinTests {
    private let e: [String: Any]
    private let base: String

    init() throws {
        e = try Fixtures.json("jellyfin/expected.json")
        base = e["base"] as? String ?? ""
    }

    private func fixture(_ name: String) throws -> [String: Any] {
        try Fixtures.json("jellyfin/\(name)")
    }

    private func s(_ v: Any?, _ key: String) -> String {
        (v as? [String: Any])?[key] as? String ?? ""
    }

    private static func same(_ actual: Any, _ expected: Any?, _ what: String) {
        let got = actual as AnyObject
        let want = (expected ?? NSNull()) as AnyObject
        // Compared outside #expect: the macro's expansion of an AnyObject `isEqual` crashes this compiler.
        let equal = got.isEqual(want)
        #expect(equal, "\(what): \(got) ≠ \(want)")
    }

    private static func value(_ v: Any?) -> Any {
        v ?? NSNull()
    }

    private static func dict(_ c: JellyfinCard) -> [String: Any] {
        [
            "url": c.url, "title": c.title, "kind": c.kind.rawValue, "year": value(c.year),
            "posterUrl": value(c.posterURL), "caption": value(c.caption), "episodeId": value(c.episodeID),
        ]
    }

    private static func dict(_ d: JellyfinDetails) -> [String: Any] {
        [
            "title": d.title, "kind": d.kind.rawValue, "year": value(d.year), "description": value(d.description),
            "genres": d.genres, "rating": value(d.rating), "certification": value(d.certification),
            "status": value(d.status), "posterUrl": value(d.posterURL), "backdropUrl": value(d.backdropURL),
            "externalIds": d.externalIDs,
            "cast": d.cast.map { ["name": $0.name, "role": value($0.role)] as [String: Any] },
            "director": value(d.director), "studio": value(d.studio), "runtimeMinutes": value(d.runtimeMinutes),
        ]
    }

    private static func dict(_ x: JellyfinEpisode) -> [String: Any] {
        [
            "url": x.url, "season": value(x.season), "number": x.number, "title": x.title,
            "stillUrl": value(x.stillURL), "summary": value(x.summary), "airDateMs": value(x.airDateMs),
            "durationMs": value(x.durationMs), "positionMs": x.positionMs, "played": x.played,
        ]
    }

    private static func dict(_ x: JellyfinStream) -> [String: Any] {
        [
            "mediaSourceId": x.mediaSourceID, "url": x.url, "container": x.container, "quality": value(x.quality),
            "label": value(x.label), "sizeBytes": value(x.sizeBytes), "audioLangs": x.audioLangs,
            "subtitles": x.subtitles.map {
                ["label": $0.label, "lang": value($0.lang), "url": $0.url, "isDefault": $0.isDefault] as [String: Any]
            },
        ]
    }

    private var clientInfo: JellyfinClientInfo {
        let c = (e["authHeaders"] as? [String: Any])?["client"]
        return JellyfinClientInfo(
            client: s(c, "client"),
            device: s(c, "device"),
            deviceID: s(c, "deviceId"),
            version: s(c, "version")
        )
    }

    @Test func serverURLsKindsAndSourceID() throws {
        for case let c as [String: Any] in JSONValue.array(e["normalizeServerUrl"]) {
            #expect(JellyfinServer.normalizeURL(s(c, "input")) == c["output"] as? String, "\(c)")
        }
        for case let c as [String: Any] in JSONValue.array(e["serverKind"]) {
            let info = try #require(JellyfinServerInfo(json: fixture(s(c, "file"))))
            #expect(info.kind.rawValue == s(c, "kind"))
            #expect(info.name == s(c, "name"))
            #expect(info.id == s(c, "id"))
            #expect(info.version == c["version"] as? String)
        }
        let sourceID = JSONValue.int64((e["sourceId"] as? [String: Any])?["value"])
        #expect(JellyfinServer.sourceID(serverID: s(e, "serverId"), userID: s(e, "userId")) == sourceID)
    }

    @Test func authHeaders() {
        let a = e["authHeaders"] as? [String: Any] ?? [:]
        let token = s(a, "token")
        Self.same(clientInfo.headers(kind: .jellyfin, token: token), a["jellyfin"], "jellyfin")
        Self.same(clientInfo.headers(kind: .jellyfin, token: nil), a["jellyfinNoToken"], "jellyfin, no token")
        Self.same(clientInfo.headers(kind: .emby, token: token), a["emby"], "emby")
        Self.same(clientInfo.headers(kind: .emby, token: nil), a["embyNoToken"], "emby, no token")
    }

    @Test func requestPaths() {
        let p = e["paths"] as? [String: Any] ?? [:]
        let u = s(e, "userId")
        #expect(JellyfinPaths.systemInfo == s(p, "systemInfo"))
        #expect(JellyfinPaths.logout == s(p, "logout"))
        #expect(JellyfinPaths.authenticate == s(e["authenticate"], "path"))
        #expect(JellyfinPaths.views(user: u) == s(p, "views"))
        #expect(JellyfinPaths.library(user: u, parent: "f137a2dd21bbc1b99aa5c0f6bf02a805", start: 60) == s(
            p,
            "library"
        ))
        #expect(JellyfinPaths.latest(user: u, parent: "f137a2dd21bbc1b99aa5c0f6bf02a805") == s(p, "latest"))
        #expect(JellyfinPaths.resume(user: u) == s(p, "resume"))
        #expect(JellyfinPaths.nextUp(user: u) == s(p, "nextUp"))
        #expect(JellyfinPaths.search(user: u, query: s(p["search"], "query")) == s(p["search"], "path"))
        #expect(JellyfinPaths.item(user: u, id: "5c2f0e4d7a1b4c3e9f8a6b5d4c3e2f1a") == s(p, "item"))
        #expect(JellyfinPaths.episodes(user: u, series: "7e4b2a6f9c3d4e5fb1ac8d7f6e5a4b3c") == s(p, "episodes"))
        #expect(JellyfinPaths.playbackInfo(user: u, id: "aa000000000000000000000000000102") == s(p, "playbackInfo"))
        #expect(JellyfinPaths.played(user: u, id: "aa000000000000000000000000000102") == s(p, "played"))
        #expect(JellyfinPaths.playing == s(p, "playing"))
        #expect(JellyfinPaths.progress == s(p, "progress"))
        #expect(JellyfinPaths.stopped == s(p, "stopped"))
    }

    @Test func signInAnswerAndLibraries() throws {
        let a = try #require(JellyfinMapping.authResult(fixture("authenticate_by_name.json")))
        let want = e["authenticate"]
        #expect(a.token == s(want, "token"))
        #expect(a.userID == s(want, "userId"))
        #expect(a.userName == s(want, "userName"))
        #expect(a.serverID == s(want, "serverId"))
        let libraries = try JellyfinMapping.libraries(fixture("views.json")).map {
            ["id": $0.id, "name": $0.name, "collectionType": Self.value($0.collectionType)] as [String: Any]
        }
        Self.same(libraries, e["libraries"], "libraries")
    }

    @Test func cardsDetailsAndEpisodes() throws {
        for (file, want) in e["cards"] as? [String: Any] ?? [:] {
            try Self.same(JellyfinMapping.cards(base: base, fixture(file)).map(Self.dict), want, file)
        }
        for (file, want) in e["details"] as? [String: Any] ?? [:] {
            let d = try #require(JellyfinMapping.details(base: base, fixture(file)))
            Self.same(Self.dict(d), want, file)
        }
        let episodes = e["episodes"] as? [String: Any]
        try Self.same(
            JellyfinMapping.episodes(base: base, fixture("shows_episodes.json")).map(Self.dict),
            episodes?["shows_episodes.json"],
            "episodes"
        )
        let movie = try #require(JellyfinMapping.movieEpisode(fixture("item_movie.json")))
        Self.same([Self.dict(movie)], episodes?["item_movie.json"], "movie episode")
    }

    @Test func streamsTicksReportsAndMerge() throws {
        for (file, want) in e["streams"] as? [String: Any] ?? [:] {
            let info = try JellyfinMapping.playbackInfo(base: base, itemID: s(want, "itemId"), fixture(file))
            #expect(info.playSessionID == (want as? [String: Any])?["playSessionId"] as? String, "\(file)")
            Self.same(info.streams.map(Self.dict), (want as? [String: Any])?["streams"], file)
        }
        for case let t as [String: Any] in JSONValue.array(e["ticks"]) {
            #expect(JellyfinMapping.ticksToMs(JSONValue.int64(t["ticks"]) ?? -1) == JSONValue.int64(t["ms"]))
        }
        let r = e["reports"] as? [String: Any] ?? [:]
        let input = r["input"] as? [String: Any]
        let report = JellyfinReport(
            itemID: s(input, "itemId"),
            mediaSourceID: s(input, "mediaSourceId"),
            playSessionID: input?["playSessionId"] as? String,
            positionMs: JSONValue.int64(input?["positionMs"]) ?? 0
        )
        Self.same(report.playing, r["playing"], "playing")
        Self.same(report.progress(paused: false), r["progress"], "progress")
        Self.same(report.progress(paused: true), r["progressPaused"], "paused")
        Self.same(report.stopped, r["stopped"], "stopped")
        var noSession = report
        noSession.playSessionID = nil
        #expect(noSession.stopped["PlaySessionId"] == nil)
        for case let c as [String: Any] in JSONValue.array(e["userDataMerge"]) {
            let l = c["local"] as? [String: Any]
            let sv = c["server"] as? [String: Any]
            let want = c["result"] as? [String: Any]
            let got = JellyfinMapping.mergeWatchState(
                localSeen: JSONValue.bool(l?["seen"]),
                localPositionMs: JSONValue.int64(l?["positionMs"]) ?? 0,
                played: JSONValue.bool(sv?["played"]),
                serverPositionMs: JSONValue.int64(sv?["positionMs"]) ?? 0
            )
            #expect(got.seen == JSONValue.bool(want?["seen"]), "\(c["name"] ?? "")")
            #expect(got.positionMs == JSONValue.int64(want?["positionMs"]), "\(c["name"] ?? "")")
        }
    }

    @Test func playerStreamCarriesTheHeaderNotTheTokenInTheURL() throws {
        let info = try JellyfinMapping.playbackInfo(
            base: base,
            itemID: "aa000000000000000000000000000102",
            fixture("playback_info.json")
        )
        let stream = info.streams[0].mediaStream(
            headers: clientInfo.headers(kind: .jellyfin, token: "synthetic-access-token-0000")
        )
        #expect(!stream.url.contains("synthetic-access-token"))
        #expect(stream.headers["Authorization"]?.contains("Token=\"synthetic-access-token-0000\"") == true)
        #expect(stream.container == .mkv)
        #expect(stream.kind == .raw)
        #expect(stream.subtitles.count == 2)
        #expect(stream.subtitles[1].isDefault == true)
    }

    @Test func signInFlowAndReports() async throws {
        let http = try RecordingHTTP([
            "/System/Info/Public": (200, Fixtures.data("jellyfin/system_info_public.json")),
            "/Users/AuthenticateByName": (200, Fixtures.data("jellyfin/authenticate_by_name.json")),
            "/Sessions/Playing/Progress": (204, Data()),
            "/Sessions/Playing": (204, Data()),
        ])
        let client = JellyfinClient(http: http, base: base, kind: .jellyfin, info: clientInfo)
        #expect(try await client.systemInfo().kind == .jellyfin)
        let auth = try await client.authenticate(username: "sample-user", password: "sample-password")
        #expect(auth.token == "synthetic-access-token-0000")
        let login = http.requests[1]
        #expect(login.method == .post)
        #expect(login.url == "\(base)/Users/AuthenticateByName")
        Self.same(login.body ?? [:], (e["authenticate"] as? [String: Any])?["body"], "sign-in body")
        #expect(login.headers["Authorization"]?.contains("Token=") == false)

        let signed = client.signedIn(token: auth.token, userID: auth.userID)
        #expect(!"\(signed)".contains("synthetic-access-token"))
        let r = e["reports"] as? [String: Any]
        let input = r?["input"] as? [String: Any]
        let report = JellyfinReport(
            itemID: s(input, "itemId"),
            mediaSourceID: s(input, "mediaSourceId"),
            playSessionID: input?["playSessionId"] as? String,
            positionMs: 900_000
        )
        try await signed.reportPlaying(report)
        try await signed.reportProgress(report, paused: true)
        // Nothing answers Stopped: the error comes back for the caller to drop.
        await #expect(throws: (any Error).self) { try await signed.reportStopped(report) }
        let progress = http.requests[3]
        #expect(progress.url == "\(base)/Sessions/Playing/Progress")
        Self.same(progress.body ?? [:], r?["progressPaused"], "progress body")
        #expect(progress.headers["Authorization"]?.contains("Token=") == true)
    }

    @Test func wrongPasswordAndNotAServer() async throws {
        let http = RecordingHTTP(["/Users/AuthenticateByName": (401, Data()), "/System/Info/Public": (404, Data())])
        let client = JellyfinClient(http: http, base: base, kind: .jellyfin, info: clientInfo)
        await #expect(throws: JellyfinError.unauthorized) {
            try await client.authenticate(username: "sample-user", password: "nope")
        }
        await #expect(throws: JellyfinError.notAServer) { try await client.systemInfo() }
    }
}

/// Answers by path suffix and records every request with its method, headers and JSON body.
private final class RecordingHTTP: MediaHTTP, @unchecked Sendable {
    struct Recorded {
        var method: MediaHTTPMethod
        var url: String
        var headers: [String: String]
        var body: [String: Any]?
    }

    private let lock = NSLock()
    private struct Answer {
        var suffix: String
        var status: Int
        var body: Data
    }

    private let answers: [Answer]
    private var log: [Recorded] = []

    init(_ answers: KeyValuePairs<String, (Int, Data)>) {
        self.answers = answers.map { Answer(suffix: $0.key, status: $0.value.0, body: $0.value.1) }
    }

    var requests: [Recorded] {
        lock.withLock { log }
    }

    func get(_ url: String, headers: [String: String]) async throws -> MediaHTTPResponse {
        try await send(.get, url, headers: headers, body: nil)
    }

    func send(_ method: MediaHTTPMethod, _ url: String, headers: [String: String], body: Data?) async throws
        -> MediaHTTPResponse {
        let json = body.flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] }
        lock.withLock { log.append(Recorded(method: method, url: url, headers: headers, body: json)) }
        guard let answer = answers.first(where: { url.hasSuffix($0.suffix) }) else { throw URLError(.cannotFindHost) }
        return MediaHTTPResponse(status: answer.status, body: answer.body)
    }
}
