import CommonCrypto
import Foundation
import MediaCore
import Testing
@testable import MediaRuntime

/// A Zangetsu-format test source: `getInfo` plus whatever `body` defines (it must define
/// `search`, `getDetail` and `getVideoSources` unless the test wants a load failure).
func testSource(_ body: String) -> String {
    """
    function getInfo() {
      return { name: "Test", lang: "en", baseUrl: "https://media.test", type: "anime", version: "1.0.0" };
    }
    \(body)
    """
}

let noopMethods = """
async function getDetail(url) { return { id: url, title: url, url: url, episodes: [] }; }
async function getVideoSources() { return []; }
"""

private func host(
    _ body: String,
    transport: any MediaHTTPTransport = ClosureTransport { _ in throw URLError(.notConnectedToInternet) },
    settings: [String: JSONValue] = [:],
    configuration: MediaSourceHost.Configuration = MediaSourceHost.Configuration()
) throws -> MediaSourceHost {
    try MediaSourceHost(
        script: testSource(body),
        scriptID: "test",
        settings: settings,
        transport: transport,
        configuration: configuration
    )
}

struct MediaPreludeTests {
    @Test func bundledPreludeMatchesItsPin() {
        #expect(MediaPrelude.source.hasPrefix("// Shiori media prelude, mediaApi 1."))
        #expect(MediaPrelude.pinnedSHA256.count == 64)
        #expect(MediaPrelude.sha256 == MediaPrelude.pinnedSHA256)
    }

    @Test func pinMatchesTheExtensionRepo() throws {
        guard let repo = MediaFixtures.extensionsRepo() else { return } // CI without the sibling checkout
        let pin = try String(contentsOf: repo.appendingPathComponent("sdk/media/media-prelude.sha256"), encoding: .utf8)
        #expect(pin.split(whereSeparator: \.isWhitespace).first.map(String.init) == MediaPrelude.pinnedSHA256)
    }
}

struct MediaBridgeTests {
    @Test func timersFireInOrderAndClear() async throws {
        let source = try host("""
        async function search() {
          var order = [];
          await new Promise(function (done) {
            setTimeout(function () { order.push("b"); }, 40);
            var cleared = setTimeout(function () { order.push("never"); }, 10);
            clearTimeout(cleared);
            setTimeout(function (tag) { order.push(tag); }, 5, "a");
            setTimeout(done, 80);
          });
          return order.map(function (t) { return { id: t, title: t, url: t }; });
        }
        \(noopMethods)
        """)
        let items = try await source.search(query: "x")
        #expect(items.map(\.title) == ["a", "b"])
    }

    @Test func httpBridgeShapesRequestsAndResponses() async throws {
        let transport = ClosureTransport { request in
            MediaHTTPExchange(
                status: 404,
                statusText: "Not Found",
                url: request.url + "?final",
                headers: ["content-type": "application/octet-stream", "x-thing": "1"],
                setCookie: ["a=1; Path=/", "b=2"],
                body: Data([0, 1, 2, 255])
            )
        }
        let source = try host("""
        async function search(q) {
          var r = await fetch("https://media.test/bin", {
            method: "post", headers: { Referer: "https://media.test/" }, body: { q: q },
            responseType: "base64", timeoutMs: 999999, redirect: "manual" });
          return [{ id: "1", title: [r.status, r.ok, r.body, r.headers["x-thing"], r.headers["set-cookie"],
            r.setCookie.length, r.url].join("|"), url: "u" }];
        }
        \(noopMethods)
        """, transport: transport)
        let items = try await source.search(query: "frieren")
        #expect(items.first?.title == "404|false|AAEC/w==|1|a=1; Path=/, b=2|2|https://media.test/bin?final")
        let request = try #require(transport.requests.first)
        #expect(request.method == "POST")
        #expect(request.timeoutMs == 60000)
        #expect(request.followRedirects == false)
        #expect(request.responseType == "base64")
        #expect(request.sourceId == "test")
        #expect(request.body == #"{"q":"frieren"}"#)
        #expect(request.header("content-type") == "application/json")
        #expect(request.header("referer") == "https://media.test/")
    }

    @Test func requestTimeoutFailsTheFetch() async throws {
        let transport = ClosureTransport { request in
            try await Task.sleep(for: .seconds(5))
            return MediaHTTPExchange(status: 200, url: request.url)
        }
        let source = try host("""
        async function search() {
          try { await fetch("https://media.test/slow", { timeoutMs: 100 }); return []; }
          catch (e) { return [{ id: "e", title: e.message, url: "e" }]; }
        }
        \(noopMethods)
        """, transport: transport)
        let items = try await source.search(query: "x")
        #expect(items.first?.title.hasPrefix("timeout after 100 ms") == true)
    }

    @Test func decodesTextByCharset() {
        let latin1 = Data([0x63, 0x61, 0x66, 0xE9]) // "café" in ISO-8859-1
        #expect(MediaBridgeJSON.decodeText(latin1, contentType: "text/html; charset=iso-8859-1") == "café")
        #expect(MediaBridgeJSON.decodeText(Data("café".utf8), contentType: "text/html") == "café")
    }

    @Test func settingsAreInjectedAndReplaced() async throws {
        let source = try host("""
        async function search() {
          var s = __settings[__SOURCE_ID] || {};
          return [{ id: "1", title: String(s.baseUrl) + "|" + String(s.token), url: "u" }];
        }
        function getSettings() { return [{ key: "baseUrl", label: "Site", type: "text", default: "" },
          { key: "token", label: "Token", type: "text", default: "", secret: true }]; }
        \(noopMethods)
        """, settings: ["baseUrl": "https://a.test"])
        #expect(try await source.search(query: "").first?.title == "https://a.test|undefined")
        await source.updateSettings(["token": "t0k"])
        #expect(try await source.search(query: "").first?.title == "undefined|t0k")
        let declared = try await source.getSettings()
        #expect(declared.map(\.key) == ["baseUrl", "token"])
        #expect(declared.last?.isSecret == true)
        #expect(source.description.settings.count == 2)
    }

    @Test func optionalMethodsHaveDefaults() async throws {
        let source = try host("""
        async function search() { return []; }
        async function getDetail(url) {
          return { id: url, title: "T", url: url, malId: "52991", episodes: [
            { id: "1", number: 1, url: "e1" }, { id: "2", number: "2", url: "e2", filler: true }] };
        }
        async function getVideoSources() {
          return [{ url: "https://cdn.test/v.m3u8", headers: { Referer: "https://media.test/" }, kind: "dub",
            subtitles: [{ url: "https://cdn.test/en.srt", lang: "en" }],
            skips: [{ type: "intro", start: 10, end: 99.5 }, { type: "outro", start: 1300, end: 1390 }] },
            { url: "https://cdn.test/file.mkv" }, { notAUrl: true }];
        }
        """)
        #expect(try await source.getHome().isEmpty)
        #expect(try await source.getHomePage(rowId: "x", page: 2).isEmpty)
        let episodes = try await source.getEpisodes(url: "show")
        #expect(episodes.map(\.number) == [1, 2])
        #expect(episodes.last?.filler == true)
        #expect(try await source.getDetail(url: "show").malId == 52991)
        let streams = try await source.getVideoSources(episodeUrl: "e1")
        #expect(streams.count == 2)
        #expect(streams[0].container == .hls && streams[0].kind == .dub && streams[0].quality == "auto")
        #expect(streams[0].subtitles.first?.format == "srt")
        #expect(streams[0].skips == [
            SkipSegment(type: .op, startMs: 10000, endMs: 99500),
            SkipSegment(type: .ed, startMs: 1_300_000, endMs: 1_390_000),
        ])
        #expect(streams[1].container == .mkv && streams[1].kind == .sub)
    }

    @Test func callTimeoutAndCancellation() async throws {
        let body = """
        function search() { return new Promise(function () {}); }
        \(noopMethods)
        """
        let slow = try host(body, configuration: .init(callTimeout: .milliseconds(150)))
        await #expect(throws: MediaRuntimeError.timeout(method: "search", seconds: 0.15)) {
            _ = try await slow.search(query: "x")
        }
        let source = try host(body)
        let task = Task { try await source.search(query: "x") }
        try await Task.sleep(for: .milliseconds(50))
        task.cancel()
        await #expect(throws: CancellationError.self) { _ = try await task.value }
    }

    @Test func loadFailures() {
        #expect(throws: MediaRuntimeError.self) { _ = try host("async function search() { return []; }") }
        #expect(throws: MediaRuntimeError.self) { _ = try host("function search( {") }
        let future = """
        var __mediaExtension = { mediaApi: 2, getInfo: function () { return {}; },
          search: function () {}, getDetail: function () {}, getVideoSources: function () {} };
        """
        #expect(throws: MediaRuntimeError.unsupportedAPI(required: 2, available: 1)) { _ = try host(future) }
    }
}

struct MediaChallengeTests {
    private let fetchSearch = """
    async function search() { var r = await fetch("https://cf.test/search"); return [{ id: "1", title: r.body, url: "u" }]; }
    \(noopMethods)
    """

    @Test func cloudflarePageBecomesChallengeRequired() async throws {
        let transport = ClosureTransport { request in
            MediaHTTPExchange(
                status: 403,
                url: request.url,
                headers: ["content-type": "text/html", "server": "cloudflare"],
                body: Data("<title>Just a moment...</title>".utf8)
            )
        }
        let source = try host(fetchSearch, transport: transport)
        await #expect(throws: ChallengeRequired(host: "cf.test")) { _ = try await source.search(query: "x") }
        #expect(ChallengeRequired(host: "cf.test").url.absoluteString == "https://cf.test/")
        #expect(transport.requests.count == 1) // never retried or solved
    }

    @Test func cfMitigatedHeaderIsAChallenge() async throws {
        let transport = ClosureTransport { request in
            MediaHTTPExchange(status: 200, url: request.url, headers: ["cf-mitigated": "challenge"])
        }
        let source = try host(fetchSearch, transport: transport)
        await #expect(throws: ChallengeRequired(host: "cf.test")) { _ = try await source.search(query: "x") }
    }

    @Test func errorStringsMap() {
        let challenge = MediaErrorMapping.error(
            from: "challenge: media.example.test is showing a Cloudflare or captcha check", method: "search"
        )
        #expect(challenge as? ChallengeRequired == ChallengeRequired(host: "media.example.test"))
        let failure = MediaErrorMapping.error(
            from: "TestMedia getDetail failed: no anime id\nError: no anime id\n  at x", method: "getDetail"
        )
        #expect(failure as? SourceError == SourceError(
            method: "getDetail", message: "no anime id", details: "Error: no anime id\n  at x"
        ))
    }
}

struct MediaAESTests {
    private let key128 = "2b7e151628aed2a6abf7158809cf4f3c"
    private let plain = "6bc1bee22e409f96e93d7e117393172aae2d8a571e03ac9c9eb76fac45af8e51"

    private func decrypt(_ mode: MediaAES.Mode, key: String, iv: String, data: String, pkcs7: Bool = false) throws
        -> String {
        try MediaAES.decrypt(
            mode: mode, key: MediaAES.hex(key), iv: MediaAES.hex(iv), data: MediaAES.hex(data), pkcs7: pkcs7
        ).map { String(format: "%02x", $0) }.joined()
    }

    /// NIST SP 800-38A, F.2.2 / F.5.2 / F.1.2 / F.2.4 / F.2.6 (first blocks).
    @Test func nistVectors() throws {
        let iv = "000102030405060708090a0b0c0d0e0f"
        #expect(try decrypt(
            .cbc,
            key: key128,
            iv: iv,
            data: "7649abac8119b246cee98e9b12e9197d5086cb9b507219ee95db113a917678b2"
        ) == plain)
        #expect(try decrypt(
            .ctr,
            key: key128,
            iv: "f0f1f2f3f4f5f6f7f8f9fafbfcfdfeff",
            data: "874d6191b620e3261bef6864990db6ce9806f66b7970fdff8617187bb9fffdff"
        ) == plain)
        #expect(try decrypt(.ecb, key: key128, iv: "", data: "3ad77bb40d7a3660a89ecaf32466ef97") ==
            String(plain.prefix(32)))
        #expect(try decrypt(
            .cbc,
            key: "8e73b0f7da0e6452c810f32b809079e562f8ead2522c6b7b",
            iv: iv,
            data: "4f021db243bc633d7178183a9fa071e8"
        ) == String(plain.prefix(32)))
        #expect(try decrypt(
            .cbc,
            key: "603deb1015ca71be2b73aef0857d77811f352c073b6108d72d9810a30914dff4",
            iv: iv,
            data: "f58c4c04d6e5f1ba779eabfb5f7bfbd6"
        ) == String(plain.prefix(32)))
    }

    @Test func pkcs7RoundTripAndErrors() throws {
        let key = try MediaAES.hex("000102030405060708090a0b0c0d0e0f")
        let iv = try MediaAES.hex("0f0e0d0c0b0a09080706050403020100")
        let encrypted = try encrypt(Data("hello media".utf8), key: key, iv: iv)
        let reply = try JSONValue.parse(MediaAES.handle(JSONValue.object([
            "op": "decrypt", "mode": "cbc", "keyHex": "000102030405060708090a0b0c0d0e0f",
            "ivHex": "0f0e0d0c0b0a09080706050403020100", "dataB64": .string(encrypted.base64EncodedString()),
            "padding": "pkcs7",
        ]).jsonString))
        #expect(reply["dataB64"]?.string.flatMap { Data(base64Encoded: $0) } == Data("hello media".utf8))
        #expect(throws: MediaAES.Failure.self) {
            _ = try decrypt(
                .cbc,
                key: key128,
                iv: "000102030405060708090a0b0c0d0e0f",
                data: "7649abac8119b246cee98e9b12e9197d",
                pkcs7: true
            )
        }
        let badKey = try JSONValue
            .parse(MediaAES.handle(#"{"op":"decrypt","mode":"cbc","keyHex":"00ff","ivHex":"","dataB64":""}"#))
        #expect(badKey["error"]?.string?.contains("key length") == true)
        let badLength = try JSONValue.parse(MediaAES.handle(
            #"{"op":"decrypt","mode":"ecb","keyHex":"\#(key128)","ivHex":"","dataB64":"AAEC"}"#
        ))
        #expect(badLength["error"]?.string?.contains("multiple of 16") == true)
    }

    @Test func preludeAESUsesTheBridge() async throws {
        let source = try host("""
        async function search() {
          var out = await aesDecrypt({ mode: "ecb", keyHex: "\(key128)", dataB64: "Otd7tA16NmConsrzJGbvlw==",
            padding: "none", output: "hex" });
          return [{ id: "1", title: out, url: "u" }];
        }
        \(noopMethods)
        """)
        #expect(try await source.search(query: "").first?.title == String(plain.prefix(32)))
    }

    private func encrypt(_ data: Data, key: Data, iv: Data) throws -> Data {
        var out = Data(count: data.count + 16)
        var moved = 0
        let outCount = out.count
        let status = out.withUnsafeMutableBytes { output in
            data.withUnsafeBytes { input in
                key.withUnsafeBytes { keyBytes in
                    iv.withUnsafeBytes { ivBytes in
                        CCCrypt(
                            CCOperation(kCCEncrypt), CCAlgorithm(kCCAlgorithmAES), CCOptions(kCCOptionPKCS7Padding),
                            keyBytes.baseAddress, key.count, ivBytes.baseAddress, input.baseAddress, data.count,
                            output.baseAddress, outCount, &moved
                        )
                    }
                }
            }
        }
        try #require(status == kCCSuccess)
        return out.prefix(moved)
    }
}
