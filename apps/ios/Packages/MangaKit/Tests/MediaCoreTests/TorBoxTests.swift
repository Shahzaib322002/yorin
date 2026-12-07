import Foundation
import Testing
@testable import MediaCore

/// `contracts/fixtures/torbox` against its answer key, `expected.json` (desktop and Android check the same).
struct TorBoxTests {
    private let e: [String: Any]

    init() throws {
        e = try Fixtures.json("torbox/expected.json")
    }

    private func raw(_ name: String) throws -> Data {
        try Fixtures.data("torbox/\(name)")
    }

    private func s(_ v: Any?, _ key: String) -> String {
        (v as? [String: Any])?[key] as? String ?? ""
    }

    private var requests: [String: Any] {
        e["requests"] as? [String: Any] ?? [:]
    }

    @Test func hashesAreNormalised() {
        for case let c as [String: Any] in JSONValue.array(e["normalizeHash"]) {
            #expect(TorBoxAPI.normalizeHash(s(c, "input")) == c["output"] as? String, "\(c)")
        }
    }

    @Test func requestURLsAndBodies() throws {
        let key = e["apiKey"] as? String ?? ""
        #expect(TorBoxAPI.userURL == s(requests["user"], "url"))
        #expect(TorBoxAPI.checkCachedURL == s(requests["checkCached"], "url"))
        #expect(TorBoxAPI.myListURL == s(requests["myList"], "url"))
        #expect(TorBoxAPI.myListURL(bypassCache: true) == "\(TorBoxAPI.base)/torrents/mylist?bypass_cache=true")
        #expect(TorBoxAPI.torrentURL(5_550_003) == s(requests["myListById"], "url"))
        #expect(TorBoxAPI.createURL == s(requests["createTorrent"], "url"))
        #expect(TorBoxAPI.requestDownloadURL(key: key, torrentID: 5_550_001, fileID: 1) == s(
            requests["requestDl"],
            "url"
        ))

        let hash = try #require(TorBoxAPI.normalizeHash("aerukz4jvpg66ajdivtytk6n54asgrlh"))
        let form = Dictionary(uniqueKeysWithValues: TorBoxAPI.createForm(hash: hash).map { ($0.name, $0.value) })
        let wantForm = (requests["createTorrent"] as? [String: Any])?["form"] as? [String: String]
        #expect(form == wantForm)
        let queuedForm = Dictionary(uniqueKeysWithValues: TorBoxAPI.createForm(hash: hash, addOnlyIfCached: false)
            .map { ($0.name, $0.value) })
        #expect(queuedForm["magnet"] == "magnet:?xt=urn:btih:\(hash)")
        #expect(queuedForm["add_only_if_cached"] == "false")
        let enriched = Dictionary(uniqueKeysWithValues: TorBoxAPI.createForm(
            hash: hash,
            addOnlyIfCached: false,
            name: "Example Release 1080p",
            trackers: ["udp://tracker.example:6969/announce", "udp://tracker.example:6969/announce"]
        ).map { ($0.name, $0.value) })
        #expect(enriched["magnet"] == "magnet:?xt=urn:btih:\(hash)&dn=Example%20Release%201080p&tr=udp%3A%2F%2Ftracker.example%3A6969%2Fannounce")
        #expect(enriched["name"] == "Example Release 1080p", "deduplicated tracker and explicit display name")

        let check = e["checkCached"] as? [String: Any] ?? [:]
        let asked = JSONValue.array(check["asked"]).compactMap { $0 as? String }
        let body = try JSONSerialization.jsonObject(with: TorBoxAPI.checkCachedBody(TorBoxAPI.checkCachedHashes(asked)))
        let got = (body as? [String: Any])?["hashes"] as? [String]
        let want = (check["body"] as? [String: Any])?["hashes"] as? [String]
        #expect(got == want)
    }

    @Test func cachedSets() throws {
        let check = e["checkCached"] as? [String: Any] ?? [:]
        for case let c as [String: Any] in JSONValue.array(check["cached"]) {
            let got = try TorBoxAPI.cachedHashes(raw(s(c, "file"))).sorted()
            #expect(got == c["hashes"] as? [String], "\(c)")
        }
    }

    @Test func createdIDAcceptsTorBoxObjectAndArrayShapes() throws {
        let expectedHash = "0123456789abcdef0123456789abcdef01234567"
        let arrayAnswer = Data(
            #"{"success":true,"detail":"Torrent Added Successfully","data":[{"id":"5550003","hash":"0123456789abcdef0123456789abcdef01234567"}]}"#.utf8
        )
        #expect(try TorBoxAPI.createdID(arrayAnswer, hash: expectedHash) == 5_550_003)
        let objectAnswer = try raw("createtorrent.json")
        #expect(try TorBoxAPI.createdID(objectAnswer, hash: expectedHash) == 5_550_003)
    }

    @Test func accountAndPlans() throws {
        let want = e["account"] as? [String: Any] ?? [:]
        let account = try TorBoxAPI.account(raw(s(want, "file")))
        #expect(account.plan == JSONValue.int(want["plan"]))
        #expect(account.planName == want["planName"] as? String)
        #expect(account.premiumExpiresAt == want["premiumExpiresAt"] as? String)
        for case let c as [String: Any] in JSONValue.array(e["planNames"]) {
            #expect(TorBoxAPI.planName(JSONValue.int(c["plan"]) ?? -1) == c["name"] as? String, "\(c)")
        }
    }

    @Test func torrentsInTheAccount() throws {
        for case let c as [String: Any] in JSONValue.array(e["findInList"]) {
            let found = try TorBoxAPI.find(TorBoxAPI.torrents(raw(s(c, "file"))), hash: s(c, "hash"))
            #expect(found?.id == JSONValue.int64(c["torrentId"]), "\(c)")
            #expect(Int64(found?.files.count ?? 0) == JSONValue.int64(c["files"]), "\(c)")
        }
        let byID = e["torrentById"] as? [String: Any] ?? [:]
        let list = try TorBoxAPI.torrents(raw(s(byID, "file")))
        #expect(list.count == 1)
        #expect(list.first?.id == JSONValue.int64(byID["torrentId"]))
        #expect(list.first?.hash == byID["hash"] as? String)
        #expect(Int64(list.first?.files.count ?? 0) == JSONValue.int64(byID["files"]))
        let created = e["createTorrent"] as? [String: Any] ?? [:]
        #expect(try TorBoxAPI.createdID(raw(s(created, "file"))) == JSONValue.int64(created["torrentId"]))
        let download = e["downloadUrl"] as? [String: Any] ?? [:]
        #expect(try TorBoxAPI.downloadURL(raw(s(download, "file"))) == download["url"] as? String)
    }

    @Test func filePicks() throws {
        for case let c as [String: Any] in JSONValue.array(e["pickFile"]) {
            let list = try TorBoxAPI.torrents(raw(s(c, "file")))
            let torrent = try #require(TorBoxAPI.find(list, hash: s(c, "hash")))
            let ep = (c["episode"] as? [NSNumber]).map { (season: $0[0].intValue, number: $0[1].intValue) }
            let picked = TorBoxFilePicker.pick(
                torrent.files,
                fileIdx: JSONValue.int(c["fileIdx"]),
                filename: c["filename"] as? String,
                episode: ep
            )
            #expect(picked == JSONValue.int64(c["fileId"]), "\(c["_case"] ?? "")")
        }
    }

    @Test func errorKinds() throws {
        for case let c as [String: Any] in JSONValue.array(e["errors"]) {
            let body = try (c["file"] as? String).map(raw) ?? Data()
            let error = TorBoxAPI.error(status: JSONValue.int(c["status"]) ?? 0, body: body)
            #expect(error?.kind == c["kind"] as? String, "\(c)")
        }
        #expect(TorBoxAPI.error(status: 200, body: Data("{}".utf8)) == nil)
    }

    private static func ep(_ name: String) -> [Int]? {
        TorBoxFilePicker.episode(of: name).map { [$0.season, $0.number] }
    }

    @Test func episodePatterns() {
        #expect(Self.ep("Show.S02E10.720p.mkv") == [2, 10])
        #expect(Self.ep("show s2.e3.mkv") == [2, 3])
        #expect(Self.ep("[Grp] Show - 1x05 [1080p].mkv") == [1, 5])
        #expect(Self.ep("Show.2160p.x265.mkv") == nil)
        #expect(TorBoxFilePicker.episode(of: "Movie.1920x1080.mkv") == nil)
        #expect(TorBoxFilePicker.isVideo("a/b.MKV"))
        #expect(!TorBoxFilePicker.isVideo("a/sample.mkv"))
    }

    @Test func theClientSendsTheKeyOnlyWhereItBelongs() async throws {
        let key = e["apiKey"] as? String ?? ""
        let http = TorBoxStubHTTP(list: "mylist.json")
        let client = TorBoxClient(http: http, key: key)
        #expect(try await client.account().planName == "Pro")
        let asked = JSONValue.array((e["checkCached"] as? [String: Any])?["asked"]).compactMap { $0 as? String }
        #expect(try await client.cached(asked).count == 2)
        let url = try await client.link(
            hash: "A1B2C3D4E5F60718293A4B5C6D7E8F9012345678", fileIdx: nil, filename: nil, episode: (1, 2)
        )
        #expect(url == s(e["downloadUrl"], "url"))
        _ = try await client.link(
            hash: "a1b2c3d4e5f60718293a4b5c6d7e8f9012345678", fileIdx: nil, filename: nil, episode: (1, 3)
        )
        let sent = http.sent
        #expect(sent.map(\.url).prefix(4) == [
            s(requests["user"], "url"), s(requests["checkCached"], "url"), s(requests["myList"], "url"),
            s(requests["requestDl"], "url"),
        ])
        #expect(sent.count == 5, "the second link needs no mylist")
        #expect(sent[4].url.hasSuffix("&torrent_id=5550001&file_id=2"))
        #expect(sent[1].method == .post)
        let body = try JSONSerialization.jsonObject(with: sent[1].body ?? Data()) as? [String: Any]
        let want = (e["checkCached"] as? [String: Any])?["body"] as? [String: Any]
        #expect(body?["hashes"] as? [String] == want?["hashes"] as? [String])
        for request in sent {
            if request.url.contains("/requestdl") {
                #expect(request.headers["Authorization"] == nil)
            } else {
                #expect(!request.url.contains(key))
                #expect(request
                    .headers["Authorization"] == (requests["user"] as? [String: Any])?["authorization"] as? String)
            }
        }
    }

    @Test func aCachedTorrentNotInTheAccountIsAddedFirst() async throws {
        let http = TorBoxStubHTTP(list: "checkcached_empty.json")
        let client = TorBoxClient(http: http, key: e["apiKey"] as? String ?? "")
        _ = try await client.link(hash: "aerukz4jvpg66ajdivtytk6n54asgrlh", fileIdx: nil, filename: nil, episode: nil)
        let base = e["base"] as? String ?? ""
        let key = e["apiKey"] as? String ?? ""
        #expect(http.sent.map(\.url) == [
            s(requests["myList"], "url"), s(requests["createTorrent"], "url"), s(requests["myListById"], "url"),
            "\(base)/torrents/requestdl?token=\(key)&torrent_id=5550003&file_id=0",
        ])
        let form = String(bytes: http.sent[1].body ?? Data(), encoding: .utf8) ?? ""
        for (name, value) in (requests["createTorrent"] as? [String: Any])?["form"] as? [String: String] ?? [:] {
            #expect(form.contains("name=\"\(name)\"\r\n\r\n\(value)\r\n"), "\(name)")
        }
    }

    @Test func anUncachedTorrentIsEnqueuedOnlyAfterTheUserChoosesTorBox() async throws {
        let http = TorBoxStubHTTP(list: "mylist.json")
        let client = TorBoxClient(http: http, key: e["apiKey"] as? String ?? "")
        let added = try await client.enqueue(hash: "fedcba9876543210fedcba9876543210fedcba98")
        #expect(added)
        let create = try #require(http.sent.first { $0.url.contains("/createtorrent") })
        let form = String(bytes: create.body ?? Data(), encoding: .utf8) ?? ""
        #expect(form.contains("name=\"add_only_if_cached\"\r\n\r\nfalse\r\n"))
        let key = e["apiKey"] as? String ?? ""
        #expect(create.headers["Authorization"] == "Bearer \(key)")

        let alreadyAdded = try await client.enqueue(hash: "a1b2c3d4e5f60718293a4b5c6d7e8f9012345678")
        #expect(!alreadyAdded, "a torrent already in mylist is not added again")
        #expect(http.sent.filter { $0.url.contains("/createtorrent") }.count == 1)
    }

    @Test func failuresAreErrorsWithoutTheURL() async {
        let client = TorBoxClient(http: TorBoxStubHTTP(list: "", down: true), key: "synthetic-torbox-key-0000")
        do {
            _ = try await client.requestDownload(torrentID: 1, fileID: 2)
            Issue.record("expected an error")
        } catch {
            #expect(error as? TorBoxError == .network)
            #expect(!error.localizedDescription.contains("synthetic"))
        }
        #expect(!client.description.contains("synthetic"))
    }

    @Test func streamLabel() {
        let stream = e["stream"] as? [String: Any] ?? [:]
        #expect(TorBoxStreams.label(addonName: s(stream, "addonName")) == stream["label"] as? String)
        #expect(TorBoxStreams.debridCode == stream["debrid"] as? String)
        #expect(TorBoxStreams.scheme == stream["placeholderScheme"] as? String)
        let torrent = StremioTorrent(
            infoHash: "a1b2c3d4e5f60718293a4b5c6d7e8f9012345678",
            fileIdx: 2,
            quality: "1080p",
            addonName: s(stream, "addonName")
        )
        let placeholder = TorBoxStreams.stream(torrent)
        #expect(TorBoxStreams.isPlaceholder(placeholder.url))
        #expect(!TorBoxStreams.isPlaceholder("yorin-torrent://\(torrent.key)"))
        #expect(placeholder.label == stream["label"] as? String)
        #expect(TorBoxStreams.detailLine(torrent).hasPrefix("TB ⚡ · "))
    }

    /// When connected, every torrent gets a TorBox choice; cached ones sort first, and uncached ones remain available
    /// as P2P when the torrent engine is enabled.
    @Test func pickerListsCachedAndUncachedTorBoxChoices() {
        let cached = StremioTorrent(
            infoHash: "a1b2c3d4e5f60718293a4b5c6d7e8f9012345678",
            quality: "1080p",
            addonName: "Example Torrents"
        )
        let other = StremioTorrent(
            infoHash: "fedcba9876543210fedcba9876543210fedcba98",
            quality: "2160p",
            addonName: "Example Torrents"
        )
        let result = StremioStreamResult(hiddenTorrents: 2, torrents: [other, cached])
        #expect(TorrentPickerState(result, availability: .allowed).torbox.isEmpty, "no TorBox rows without a key")
        let off = TorrentPickerState(
            result, availability: .off, torBoxCached: [cached.infoHash], torBoxEnabled: true
        )
        #expect(off.torbox == [other, cached] && off.torrents.isEmpty)
        #expect(off.hiddenLine == nil, "both torrent hashes have TorBox choices even with P2P off")
        let on = TorrentPickerState(
            result, availability: .allowed, torBoxCached: [cached.infoHash], torBoxEnabled: true
        )
        #expect(on.torbox == [other, cached] && on.torrents == [other] && on.hiddenLine == nil)
        let groups = StremioStreamGroups.groups(
            playable: [], torrents: on.torrents, torbox: on.torbox, torboxCached: on.torBoxCached
        )
        #expect(groups.count == 1)
        #expect(groups.first?.picks == [.torbox(cached), .torbox(other), .torrent(other)])
        #expect(groups.first?.hasWeb == true, "TorBox streams are web streams")
    }
}

/// Answers from the fixtures by URL; records every request.
private final class TorBoxStubHTTP: MediaHTTP, @unchecked Sendable {
    struct Sent {
        var method: MediaHTTPMethod
        var url: String
        var headers: [String: String]
        var body: Data?
    }

    private let lock = NSLock()
    private var log: [Sent] = []
    private let list: String
    private let down: Bool

    init(list: String, down: Bool = false) {
        self.list = list
        self.down = down
    }

    var sent: [Sent] {
        lock.withLock { log }
    }

    func get(_ url: String, headers: [String: String]) async throws -> MediaHTTPResponse {
        try await send(.get, url, headers: headers, body: nil)
    }

    func send(_ method: MediaHTTPMethod, _ url: String, headers: [String: String], body: Data?) async throws
        -> MediaHTTPResponse {
        lock.withLock { log.append(Sent(method: method, url: url, headers: headers, body: body)) }
        if down {
            throw URLError(.notConnectedToInternet, userInfo: [NSURLErrorFailingURLStringErrorKey: url])
        }
        let file = if url.contains("/user/me") {
            "user_me.json"
        } else if url.contains("/checkcached") {
            "checkcached.json"
        } else if url.contains("/mylist?id=") {
            "mylist_by_id.json"
        } else if url.contains("/mylist") {
            list
        } else if url.contains("/createtorrent") {
            "createtorrent.json"
        } else {
            "requestdl.json"
        }
        return try MediaHTTPResponse(status: 200, body: Fixtures.data("torbox/\(file)"))
    }
}
