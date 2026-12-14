import Foundation
import Testing
@testable import MangaCore

struct TVTransferReceiverTests {
    @Test func inviteRoundTripsThroughTheSendersParser() {
        let session = TVTransferSession()
        let invite = session.invite(host: "192.168.1.20", port: 41234)
        #expect(TVTransferInvite(invite.uri) == invite)
        #expect(invite.uri.hasPrefix("yorin-transfer://192.168.1.20:41234?t="))
        #expect(invite.uri.hasSuffix("&v=1"))
    }

    @Test func acceptsTheSendersBodyExactlyOnce() throws {
        let session = TVTransferSession()
        let invite = session.invite(host: "10.0.0.2", port: 1234)
        let body = try invite.seal(Data("hello".utf8))
        #expect(session.receive(tokenHeader: session.token, body: body) == .accepted(Data("hello".utf8)))
        #expect(!session.isOpen)
        #expect(session.receive(tokenHeader: session.token, body: body) == .rejected(
            status: 410,
            reason: "Already used"
        ))
    }

    @Test func badTokenAndBadBodyCountAsFailures() throws {
        let session = TVTransferSession()
        let good = try session.invite(host: "10.0.0.2", port: 1).seal(Data("x".utf8))
        #expect(session.receive(tokenHeader: "nope", body: good) == .rejected(status: 403, reason: "Bad token"))
        #expect(session.receive(tokenHeader: nil, body: good) == .rejected(status: 403, reason: "Bad token"))
        let other = try TVTransferCrypto.seal(Data("x".utf8), key: session.key, token: "other-token")
        #expect(session.receive(tokenHeader: session.token, body: other) == .rejected(
            status: 400,
            reason: "Bad payload"
        ))
        #expect(session.receive(tokenHeader: session.token, body: Data(count: 10)) == .rejected(
            status: 400,
            reason: "Bad payload"
        ))
        #expect(session.receive(tokenHeader: "nope", body: good) == .rejected(status: 403, reason: "Bad token"))
        #expect(!session.isOpen)
        #expect(session.receive(tokenHeader: session.token, body: good) == .rejected(
            status: 429,
            reason: "Too many attempts"
        ))
    }

    @Test func expiresAfterFiveMinutes() throws {
        final class Clock: @unchecked Sendable { var date = Date(timeIntervalSince1970: 1000) }
        let clock = Clock()
        let session = TVTransferSession(now: { clock.date })
        let body = try session.invite(host: "10.0.0.2", port: 1).seal(Data("x".utf8))
        clock.date = clock.date.addingTimeInterval(301)
        #expect(!session.isOpen)
        #expect(session.receive(tokenHeader: session.token, body: body) == .rejected(status: 410, reason: "Expired"))
    }

    @Test func parsesTheSendersRequest() throws {
        let request = "POST /transfer HTTP/1.1\r\nHost: 192.168.1.20:41234\r\nX-Yorin-Token: abc\r\n"
            + "Content-Type: application/octet-stream\r\nContent-Length: 42\r\n\r\nBODY"
        let data = Data(request.utf8)
        let end = try #require(TVTransferHTTP.headEnd(in: data))
        #expect(String(decoding: data[end...], as: UTF8.self) == "BODY")
        let head = try #require(TVTransferHTTP.parseHead(data.prefix(end)))
        #expect(head.method == "POST" && head.path == "/transfer")
        #expect(head.headers["x-yorin-token"] == "abc")
        #expect(TVTransferHTTP.verdict(for: head, sessionIsOpen: true) == .proceed(length: 42, expectContinue: false))
        #expect(TVTransferHTTP.verdict(for: head, sessionIsOpen: false) == .reply(status: 410, reason: "Closed"))
        #expect(TVTransferHTTP.headEnd(in: Data("POST /transfer HTTP/1.1\r\nHost".utf8)) == nil)
    }

    @Test func refusesOtherRequests() throws {
        func head(_ text: String) throws -> TVTransferHTTP.Head {
            try #require(TVTransferHTTP.parseHead(Data(text.utf8)))
        }
        let get = try head("GET /transfer HTTP/1.1\r\n\r\n")
        #expect(TVTransferHTTP.verdict(for: get, sessionIsOpen: true) == .reply(status: 404, reason: "Not found"))
        let noLength = try head("POST /transfer HTTP/1.1\r\n\r\n")
        #expect(TVTransferHTTP.verdict(for: noLength, sessionIsOpen: true) == .reply(
            status: 411,
            reason: "Length required"
        ))
        let huge = try head("POST /transfer HTTP/1.1\r\nContent-Length: 999999999\r\n\r\n")
        #expect(TVTransferHTTP.verdict(for: huge, sessionIsOpen: true) == .reply(status: 413, reason: "Too large"))
        let expect = try head("POST /transfer HTTP/1.1\r\nContent-Length: 5\r\nExpect: 100-continue\r\n\r\n")
        #expect(TVTransferHTTP.verdict(for: expect, sessionIsOpen: true) == .proceed(length: 5, expectContinue: true))
        let ok = String(decoding: TVTransferHTTP.response(status: 200, error: nil), as: UTF8.self)
        #expect(ok.hasSuffix("\r\n\r\n{\"ok\":true}") && ok.hasPrefix("HTTP/1.1 200 OK"))
    }

    @Test func onlyLocalPeersMayPost() {
        #expect(TVTransferLAN.isLocalPeer([192, 168, 1, 5]))
        #expect(TVTransferLAN.isLocalPeer([10, 1, 2, 3]))
        #expect(TVTransferLAN.isLocalPeer([172, 20, 0, 1]))
        #expect(TVTransferLAN.isLocalPeer([169, 254, 1, 1]))
        #expect(TVTransferLAN.isLocalPeer([100, 100, 0, 1]))
        #expect(!TVTransferLAN.isLocalPeer([8, 8, 8, 8]))
        #expect(!TVTransferLAN.isLocalPeer([172, 32, 0, 1]))
        #expect(TVTransferLAN.isLocalPeer([0xFE, 0x80] + [UInt8](repeating: 0, count: 13) + [1]))
        #expect(TVTransferLAN.isLocalPeer([0xFD] + [UInt8](repeating: 1, count: 15)))
        #expect(TVTransferLAN.isLocalPeer([UInt8](repeating: 0, count: 10) + [0xFF, 0xFF, 192, 168, 0, 9]))
        #expect(!TVTransferLAN.isLocalPeer([0x20, 0x01] + [UInt8](repeating: 0, count: 14)))
    }
}
