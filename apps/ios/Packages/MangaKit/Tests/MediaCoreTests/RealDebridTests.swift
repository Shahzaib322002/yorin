import Foundation
import Testing
@testable import MediaCore

/// `contracts/fixtures/realdebrid` against its answer key, `expected.json` (mirrors the TorBox tests).
struct RealDebridTests {
    private let e: [String: Any]

    init() throws {
        e = try Fixtures.json("realdebrid/expected.json")
    }

    private func raw(_ name: String) throws -> Data {
        try Fixtures.data("realdebrid/\(name)")
    }

    private func s(_ v: Any?, _ key: String) -> String {
        (v as? [String: Any])?[key] as? String ?? ""
    }

    private var requests: [String: Any] {
        e["requests"] as? [String: Any] ?? [:]
    }

    @Test func requestURLsAndBodies() throws {
        let key = e["apiKey"] as? String ?? ""
        #expect(RealDebridAPI.userURL == s(requests["user"], "url"))
        #expect(RealDebridAPI.torrentsURL() == s(requests["torrentList"], "url"))
        #expect(RealDebridAPI.addMagnetURL == s(requests["addMagnet"], "url"))
        #expect(RealDebridAPI.selectFilesURL("987654321") == s(requests["selectFiles"], "url"))
        #expect(RealDebridAPI.infoURL("987654321") == s(requests["torrentInfo"], "url"))
        #expect(RealDebridAPI.unrestrictURL == s(requests["unrestrict"], "url"))
        #expect(RealDebridAPI.deleteURL("987654321") == s(requests["delete"], "url"))

        let magnetBody = String(
            bytes: RealDebridAPI.addMagnetBody(hash: "a1b2c3d4e5f60718293a4b5c6d7e8f9012345678"),
            encoding: .utf8
        ) ?? ""
        let magnetValue = String(magnetBody.dropFirst("magnet=".count)).removingPercentEncoding ?? magnetBody
        let wantMagnet = (requests["addMagnet"] as? [String: Any])?["form"] as? [String: String]
        #expect(magnetValue == wantMagnet?["magnet"])
        let select = String(bytes: RealDebridAPI.selectFilesBody(fileIDs: [2]), encoding: .utf8) ?? ""
        #expect(select == "files=2")
        let unrestrict = String(bytes: RealDebridAPI.unrestrictBody(link: "https://real-debrid.com/d/SYNTHETIC0002"), encoding: .utf8) ?? ""
        #expect(unrestrict == "link=https%3A%2F%2Freal-debrid.com%2Fd%2FSYNTHETIC0002")
        _ = key
    }

    @Test func accountTorrentCacheSets() throws {
        let want = e["torrentList"] as? [String: Any] ?? [:]
        let body = try raw(s(want, "file"))
        let got = try RealDebridAPI.downloadedTorrentHashes(body).sorted()
        #expect(got == (want["downloadedHashes"] as? [String] ?? []).sorted())
        #expect(try RealDebridAPI.torrentListCount(body) == JSONValue.int(want["count"]))
    }

    @Test func realDebridParsersAcceptWrappedListsAndNumericIDs() throws {
        let hash = "a1b2c3d4e5f60718293a4b5c6d7e8f9012345678"
        #expect(try RealDebridAPI.torrentListCount(Data()) == 0)
        #expect(try RealDebridAPI.downloadedTorrentHashes(Data()).isEmpty)
        #expect(try RealDebridAPI.torrentListCount(Data("[]".utf8)) == 0)
        #expect(try RealDebridAPI.torrentListCount(Data("null".utf8)) == 0)
        #expect(try RealDebridAPI.torrentListCount(Data("{}".utf8)) == 0)
        let singleton = try JSONSerialization.data(withJSONObject: ["hash": hash, "status": "downloaded"])
        #expect(try RealDebridAPI.downloadedTorrentHashes(singleton) == [hash])
        let wrappedList = try JSONSerialization.data(withJSONObject: [
            "data": [["hash": hash, "status": "downloaded"]],
        ])
        #expect(try RealDebridAPI.downloadedTorrentHashes(wrappedList) == [hash])
        #expect(try RealDebridAPI.torrentListCount(wrappedList) == 1)

        let numericID = try JSONSerialization.data(withJSONObject: ["id": 987654321])
        #expect(try RealDebridAPI.addedID(numericID) == "987654321")
        let nestedID = try JSONSerialization.data(withJSONObject: ["data": ["id": "987654321"]])
        #expect(try RealDebridAPI.addedID(nestedID) == "987654321")

        let infoWithoutHash = try JSONSerialization.data(withJSONObject: [
            "id": 987654321,
            "status": "waiting_files_selection",
            "files": [["id": 1, "path": "/Video.mp4", "bytes": 100]],
        ])
        let torrent = try RealDebridAPI.torrentInfo(infoWithoutHash, fallbackID: "987654321", fallbackHash: hash)
        #expect(torrent.hash == hash)
        #expect(torrent.id == "987654321")
    }

    @Test func accountAndPlan() throws {
        let want = e["account"] as? [String: Any] ?? [:]
        let account = try RealDebridAPI.account(raw(s(want, "file")))
        #expect(account.type == want["type"] as? String)
        #expect(account.planName == want["planName"] as? String)
        #expect(account.expiration == want["expiration"] as? String)
        #expect(RealDebridAccount(type: "free", premiumSecondsLeft: 0, expiration: nil).planName == "Free")
        #expect(RealDebridAccount(type: nil, premiumSecondsLeft: nil, expiration: nil).planName == nil)
    }

    @Test func torrentInfoParses() throws {
        let want = e["torrent"] as? [String: Any] ?? [:]
        let torrent = try RealDebridAPI.torrentInfo(raw(s(want, "file")))
        #expect(torrent.id == want["id"] as? String)
        #expect(torrent.hash == want["hash"] as? String)
        #expect(torrent.files.count == JSONValue.int(want["files"]))
        #expect(torrent.status == want["status"] as? String)
        #expect(torrent.links.count == JSONValue.int(want["links"]))
        #expect(torrent.isDownloaded)
        #expect(!torrent.isDead)
        let selecting = try RealDebridAPI.torrentInfo(raw("torrent_info_selecting.json"))
        #expect(!selecting.isDownloaded)
        #expect(selecting.links.isEmpty)
        #expect(selecting.files.count == 3)
    }

    @Test func filePicks() throws {
        for case let c as [String: Any] in JSONValue.array(e["pickFile"]) {
            let torrent = try RealDebridAPI.torrentInfo(raw(s(c, "file")))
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
            let error = RealDebridAPI.error(status: JSONValue.int(c["status"]) ?? 0, body: body)
            #expect(error?.kind == c["kind"] as? String, "\(c)")
        }
        #expect(RealDebridAPI.error(status: 200, body: Data("{}\n".utf8)) == nil)
    }

    @Test func theClientSendsTheKeyOnlyWhereItBelongs() async throws {
        let key = e["apiKey"] as? String ?? ""
        let http = RealDebridStubHTTP()
        let client = RealDebridClient(http: http, key: key)
        #expect(try await client.account().planName == "Premium")
        let asked = [
            "A1B2C3D4E5F60718293A4B5C6D7E8F9012345678",
            "0123456789abcdef0123456789abcdef01234567",
            "fedcba9876543210fedcba9876543210fedcba98",
        ]
        #expect(try await client.cached(asked).count == 2)
        let url = try await client.link(
            hash: "A1B2C3D4E5F60718293A4B5C6D7E8F9012345678", fileIdx: nil, filename: nil, episode: (1, 2)
        )
        #expect(url == "https://download.real-debrid.com/d/SYNTHETIC0002/Harbor.Lights.S01E02.1080p.WEB-DL.mkv")
        _ = try await client.link(
            hash: "a1b2c3d4e5f60718293a4b5c6d7e8f9012345678", fileIdx: nil, filename: nil, episode: (1, 3)
        )
        let sent = http.sent
        #expect(sent.map(\.url) == [
            s(requests["user"], "url"),
            s(requests["torrentList"], "url"),
            s(requests["addMagnet"], "url"),
            s(requests["torrentInfo"], "url"),
            s(requests["selectFiles"], "url"),
            s(requests["torrentInfo"], "url"),
            s(requests["unrestrict"], "url"),
            s(requests["selectFiles"], "url"),
            s(requests["torrentInfo"], "url"),
            s(requests["unrestrict"], "url"),
        ])
        for request in sent {
            #expect(!request.url.contains(key))
            #expect(request.headers["Authorization"] == "Bearer \(key)")
        }
        #expect(sent[2].method == .post)
        #expect(sent[4].method == .post)
        let selectBody = String(bytes: sent[4].body ?? Data(), encoding: .utf8) ?? ""
        #expect(selectBody == "files=2")
    }

    @Test func playbackTreatsAlreadySelectedFilesAsSuccess() async throws {
        let http = RealDebridStubHTTP(selectAlreadyDone: true)
        let client = RealDebridClient(http: http, key: e["apiKey"] as? String ?? "")
        let url = try await client.link(
            hash: "a1b2c3d4e5f60718293a4b5c6d7e8f9012345678",
            fileIdx: nil,
            filename: nil,
            episode: (1, 2)
        )
        #expect(url == "https://download.real-debrid.com/d/SYNTHETIC0002/Harbor.Lights.S01E02.1080p.WEB-DL.mkv")
        #expect(http.sent.filter { $0.url.contains("/selectFiles/") }.count == 1)
        #expect(http.sent.last?.url == s(requests["unrestrict"], "url"))
    }

    @Test func enqueueAddsHashAndSelectsOnlyTheChosenVideo() async throws {
        let http = RealDebridStubHTTP()
        let client = RealDebridClient(http: http, key: e["apiKey"] as? String ?? "")
        let added = try await client.enqueue(
            hash: "fedcba9876543210fedcba9876543210fedcba98",
            fileIdx: nil,
            filename: nil,
            episode: (1, 2)
        )
        #expect(added)
        #expect(http.sent.map(\.url) == [
            s(requests["torrentList"], "url"),
            s(requests["addMagnet"], "url"),
            s(requests["torrentInfo"], "url"),
            s(requests["selectFiles"], "url"),
        ])
        let selection = String(bytes: http.sent.last?.body ?? Data(), encoding: .utf8) ?? ""
        #expect(selection == "files=2")

        // The list response can be empty even though RD accepted the add. Track the returned ID and ask its info
        // endpoint so a completed torrent becomes playable rather than being submitted a second time.
        let addedHash = "fedcba9876543210fedcba9876543210fedcba98"
        #expect(try await client.cached([addedHash]) == [addedHash])
        let duplicateAdd = try await client.enqueue(
            hash: addedHash,
            fileIdx: nil,
            filename: nil,
            episode: (1, 2)
        )
        #expect(!duplicateAdd)
        #expect(http.sent.filter { $0.url.contains("/addMagnet") }.count == 1)

        let alreadyDownloaded = RealDebridClient(http: RealDebridStubHTTP(), key: e["apiKey"] as? String ?? "")
        let accountDuplicate = try await alreadyDownloaded.enqueue(
            hash: "a1b2c3d4e5f60718293a4b5c6d7e8f9012345678",
            fileIdx: nil,
            filename: nil,
            episode: nil
        )
        #expect(!accountDuplicate)
    }

    @Test func failuresAreErrorsWithoutTheKey() async throws {
        let client = RealDebridClient(http: RealDebridStubHTTP(down: true), key: "synthetic-realdebrid-key-0000")
        do {
            _ = try await client.account()
            Issue.record("expected an error")
        } catch {
            #expect(error as? RealDebridError == .network)
            #expect(!error.localizedDescription.contains("synthetic"))
        }
        #expect(!client.description.contains("synthetic"))
    }

    @Test func streamLabel() {
        let stream = e["stream"] as? [String: Any] ?? [:]
        #expect(RealDebridStreams.label(addonName: s(stream, "addonName")) == stream["label"] as? String)
        #expect(RealDebridStreams.debridCode == stream["debrid"] as? String)
        #expect(RealDebridStreams.scheme == stream["placeholderScheme"] as? String)
        let torrent = StremioTorrent(
            infoHash: "a1b2c3d4e5f60718293a4b5c6d7e8f9012345678",
            addonName: s(stream, "addonName")
        )
        #expect(RealDebridStreams.isPlaceholder(RealDebridStreams.placeholderURL(torrent)))
        #expect(!RealDebridStreams.isPlaceholder(TorBoxStreams.placeholderURL(torrent)))
    }
}

/// Answers from the fixtures by URL; records every request. The torrent info answers "waiting_files_selection"
/// the first time an id is asked about, "downloaded" after that (the client selects a file in between).
private final class RealDebridStubHTTP: MediaHTTP, @unchecked Sendable {
    struct Sent {
        var method: MediaHTTPMethod
        var url: String
        var headers: [String: String]
        var body: Data?
    }

    private let lock = NSLock()
    private var log: [Sent] = []
    private var infoCalls = 0
    private let down: Bool
    private let selectAlreadyDone: Bool

    init(down: Bool = false, selectAlreadyDone: Bool = false) {
        self.down = down
        self.selectAlreadyDone = selectAlreadyDone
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
        let file: String
        if url.contains("/user") {
            file = "user.json"
        } else if url.contains("/torrents?limit=") {
            file = "torrents_list.json"
        } else if url.contains("/addMagnet") {
            file = "add_magnet.json"
        } else if url.contains("/selectFiles/") {
            if selectAlreadyDone {
                return MediaHTTPResponse(
                    status: 202,
                    body: Data(#"{"error_code":31,"error":"action_already_done"}"#.utf8)
                )
            }
            return MediaHTTPResponse(status: 204, body: Data())
        } else if url.contains("/torrents/info/") {
            lock.withLock { infoCalls += 1 }
            file = lock.withLock { infoCalls } == 1 ? "torrent_info_selecting.json" : "torrent_info.json"
        } else if url.contains("/unrestrict/link") {
            file = "unrestrict.json"
        } else {
            throw URLError(.badURL)
        }
        return try MediaHTTPResponse(status: 200, body: Fixtures.data("realdebrid/\(file)"))
    }
}
