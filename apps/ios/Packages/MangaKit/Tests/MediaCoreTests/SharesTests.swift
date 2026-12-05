import Foundation
import Testing
@testable import MediaCore

/// `contracts/fixtures/webdav` against its answer key, `expected.json` (desktop and Android check the same).
struct SharesTests {
    private let e: [String: Any]

    init() throws {
        e = try Fixtures.json("webdav/expected.json")
    }

    private func list(_ key: String) -> [[String: Any]] {
        e[key] as? [[String: Any]] ?? []
    }

    private func s(_ v: [String: Any], _ key: String) -> String {
        v[key] as? String ?? ""
    }

    private static func dict(_ x: ShareEntry) -> [String: Any] {
        [
            "name": x.name, "path": x.path, "folder": x.folder, "size": x.size.map { NSNumber(value: $0) } ?? NSNull(),
            "subtitles": x.subtitles.map {
                ["name": $0.name, "path": $0.path, "lang": $0.lang ?? NSNull()] as [String: Any]
            },
        ]
    }

    private static func same(_ actual: Any, _ expected: Any?, _ what: String) {
        let got = actual as AnyObject
        let want = (expected ?? NSNull()) as AnyObject
        let equal = got.isEqual(want)
        #expect(equal, "\(what): \(got) ≠ \(want)")
    }

    @Test func urlsNamesIDsAndAuth() throws {
        for c in list("sourceId") {
            let kind = ShareKind(rawValue: s(c, "kind")) ?? .webdav
            #expect(ShareURL.sourceID(kind: kind, url: s(c, "url"), user: s(c, "user")) == JSONValue.int64(c["value"]))
        }
        for c in list("normalizeShareUrl") {
            #expect(ShareURL.normalizeWebDAV(s(c, "input")) == c["output"] as? String, "\(c)")
        }
        for c in list("normalizeSmbUrl") {
            let got = ShareURL.normalizeSMB(s(c, "input"))
            #expect(got?.url == c["output"] as? String, "\(c)")
            if let got {
                #expect(got.host == s(c, "host"))
                #expect(got.share == s(c, "share"))
                #expect(got.path == s(c, "path"))
            }
        }
        for c in list("shareName") {
            #expect(ShareURL.shareName(s(c, "url")) == s(c, "name"))
        }
        for c in list("basicAuth") {
            #expect(ShareURL.basicAuth(user: s(c, "user"), password: s(c, "password")) == c["header"] as? String)
        }
        for c in list("fileUrl") {
            #expect(ShareURL.fileURL(base: s(c, "base"), path: s(c, "path"), folder: c["folder"] as? Bool ?? false)
                == s(c, "url"))
        }
        let propfind = e["propfind"] as? [String: Any] ?? [:]
        #expect(WebDAVPropfind.body == s(propfind, "body"))
        #expect(WebDAVPropfind.contentType == (propfind["headers"] as? [String: String])?["Content-Type"])
    }

    @Test func listingsSearchAndTitles() throws {
        for c in list("listings") {
            let entries = try WebDAVPropfind.entries(
                Fixtures.data("webdav/\(s(c, "file"))"),
                base: s(c, "base"),
                folder: s(c, "folder")
            )
            Self.same(entries.map(Self.dict), c["entries"], s(c, "file"))
        }
        for c in list("search") {
            let listing = list("listings").first { s($0, "file") == s(c, "file") } ?? [:]
            let entries = try WebDAVPropfind.entries(
                Fixtures.data("webdav/\(s(c, "file"))"),
                base: s(listing, "base"),
                folder: s(listing, "folder")
            )
            #expect(ShareListing.search(entries, s(c, "query")).map(\.name) == c["names"] as? [String], "\(c)")
        }
        for c in list("titles") {
            #expect(ShareListing.fileTitle(s(c, "name")) == s(c, "title"), "\(c)")
        }
        #expect(throws: (any Error).self) { try WebDAVPropfind.parse(Data("<html><body>Hi</body></html>".utf8)) }
    }

    @Test func clientListsWithAuthAndMapsErrors() async throws {
        let stream = e["stream"] as? [String: Any] ?? [:]
        let body = try Fixtures.data("webdav/\(s(stream, "file"))")
        let http = StubHTTP(status: 207, body: body)
        let client = WebDAVClient(http: http, base: s(stream, "base"), user: "sample-user", password: "not-a-real-pass")
        let entries = try await client.list(s(stream, "folder"))
        let sent = try #require(await http.requests.first)
        #expect(sent.method == .propfind)
        #expect(sent.url == s(stream, "base") + "/Movies/")
        #expect(sent.headers["Depth"] == "1")
        #expect(sent.headers["Authorization"] == "Basic c2FtcGxlLXVzZXI6bm90LWEtcmVhbC1wYXNz")
        #expect(!sent.url.contains("not-a-real-pass"))
        #expect(!client.description.contains("not-a-real-pass"))
        let video = try #require(entries.first { $0.name == s(stream, "name") })
        let played = client.stream(video)
        #expect(played.url == s(stream, "url"))
        #expect(played.headers["Authorization"] != nil)
        let subs = played.subtitles.map {
            ["url": $0.url, "format": $0.format ?? "", "lang": $0.lang ?? NSNull()] as [String: Any]
        }
        Self.same(subs, stream["subtitles"], "stream subtitles")

        for (status, text, want) in [
            (401, "", ShareError.unauthorized), (404, "", .notFound), (405, "", .notWebDAV),
            (200, "<html></html>", .notWebDAV), (500, "", .http(status: 500)),
        ] {
            let client = WebDAVClient(
                http: StubHTTP(status: status, body: Data(text.utf8)),
                base: "https://nas.example.invalid/dav",
                user: "",
                password: ""
            )
            await #expect(throws: want) { try await client.list("/") }
            #expect(client.headers.isEmpty)
        }
    }
}

/// Records requests and answers with one canned response.
private actor StubHTTP: MediaHTTP {
    struct Sent {
        var method: MediaHTTPMethod
        var url: String
        var headers: [String: String]
    }

    let status: Int
    let body: Data
    var requests: [Sent] = []

    init(status: Int, body: Data) {
        self.status = status
        self.body = body
    }

    nonisolated func get(_ url: String, headers: [String: String]) async throws -> MediaHTTPResponse {
        try await send(.get, url, headers: headers, body: nil)
    }

    func send(_ method: MediaHTTPMethod, _ url: String, headers: [String: String], body _: Data?) async throws
        -> MediaHTTPResponse {
        requests.append(Sent(method: method, url: url, headers: headers))
        return MediaHTTPResponse(status: status, body: body)
    }
}
