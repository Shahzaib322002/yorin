import CryptoKit
import Foundation
import Testing
@testable import MangaCore

struct TVTransferTests {
    private let key = Data(0 ..< 32)

    @Test func parsesTheTVsCode() throws {
        // As the Android TV app writes it (TransferInvite.toUri)
        let text = "yorin-transfer://192.168.1.20:41234?t=abc_-1&k=AAECAwQFBgcICQoLDA0ODxAREhMUFRYXGBkaGxwdHh8&v=1"
        let invite = try #require(TVTransferInvite(text))
        #expect(invite == TVTransferInvite(host: "192.168.1.20", port: 41234, token: "abc_-1", key: key))
        #expect(invite.endpoint?.absoluteString == "http://192.168.1.20:41234/transfer")
        #expect(TVTransferInvite(text.replacingOccurrences(of: "v=1", with: "v=2")) == nil)
        #expect(TVTransferInvite("https://example.com") == nil)
        #expect(TVTransferInvite("yorin-transfer://1.2.3.4:80?t=a&k=AAEC&v=1") == nil)
    }

    /// The same vector is opened by the Android app's TransferTest.
    @Test func sealsLikeTheAndroidApp() throws {
        let nonce = try AES.GCM.Nonce(data: Data(100 ..< 112))
        let sealed = try TVTransferCrypto.seal(Data(#"{"v":1,"from":"ios"}"#.utf8), key: key, token: "test-token", nonce: nonce)
        #expect(sealed.base64EncodedString() == "ZGVmZ2hpamtsbW5vMzmoREPYerxYEDCF+F9IlC2xJHeyvJSh66cNKmm923MxH5cq")
        let opened = try TVTransferCrypto.open(sealed, key: key, token: "test-token")
        #expect(String(decoding: opened, as: UTF8.self) == #"{"v":1,"from":"ios"}"#)
        #expect(throws: (any Error).self) { try TVTransferCrypto.open(sealed, key: key, token: "other") }
    }

    @Test func payloadUsesTheAndroidNames() throws {
        let payload = TVTransferPayload(
            device: "iPhone",
            backup: Data([1, 2, 3]),
            trackers: [TVTransferTracker(id: "anilist", accessToken: "t", userId: "42")],
            addons: [TVTransferAddon(url: "https://a.example/x/manifest.json", manifest: "{}", enabled: false)],
            needsLogin: ["MyAnimeList"]
        )
        let json = String(decoding: try payload.encoded(), as: UTF8.self)
        #expect(json == #"{"addons":[{"enabled":false,"manifest":"{}","url":"https:\/\/a.example\/x\/manifest.json"}],"#
            + #""backup":"AQID","device":"iPhone","from":"ios","mangaSources":[],"mediaSourceRepos":[],"mediaSources":[],"#
            + #""needsLogin":["MyAnimeList"],"settings":false,"skipped":[],"#
            + #""trackers":[{"accessToken":"t","id":"anilist","userId":"42"}],"v":1}"#)
    }
}
