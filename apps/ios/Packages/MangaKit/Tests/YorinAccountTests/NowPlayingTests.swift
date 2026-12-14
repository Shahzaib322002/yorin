import Foundation
import MangaData
import Testing
@testable import YorinAccount

struct NowPlayingTests {
    private func record() -> NowPlayingRecord {
        NowPlayingRecord(
            deviceId: "dev-1", deviceName: "", kind: .media, itemKey: "media:7:/show/1", title: "Frieren",
            cover: "https://img/c.jpg", unitKey: "ep:1:4", unitLabel: "S1 E4", position: 1_421_000, length: 1_450_000,
            source: .init(id: "7", name: "Source"), provider: .init(id: "p", name: "Add-on"), state: .playing,
            at: 1_800_000_000_000
        )
    }

    @Test func receivingNeedsTheShowSettingSignInAndNoHold() {
        #expect(ContinueOn.receives(showSetting: true, signedIn: true, held: false))
        #expect(!ContinueOn.receives(showSetting: false, signedIn: true, held: false))
        #expect(!ContinueOn.receives(showSetting: true, signedIn: false, held: false))
        #expect(!ContinueOn.receives(showSetting: true, signedIn: true, held: true))
    }

    @Test func recordRoundTripsThroughData() throws {
        let original = record()
        let data = try #require(original.dataJSON.object)
        let back = try #require(NowPlayingRecord(deviceId: "DEV-1", deviceName: "TV", data: data, at: nil))
        var expected = original
        expected.deviceName = "TV"
        #expect(back == expected)
        #expect(data["position"] == .number(1_421_000))
        #expect(data["unitKey"] == .string("ep:1:4"))
    }

    @Test func rowTimeWinsAndBadRowsAreDropped() throws {
        var data = try #require(record().dataJSON.object)
        let row = NowPlayingRow(deviceId: "A", data: data, at: 1_800_000_005_000)
        #expect(row.record(deviceName: "x")?.at == 1_800_000_005_000)
        data["state"] = .string("bogus")
        #expect(NowPlayingRow(deviceId: "a", data: data, at: 1).record(deviceName: "x") == nil)
    }

    @Test func restRowParsesTimestamp() throws {
        let data = try #require(record().dataJSON.object)
        let json: [String: CloudJSON] = [
            "device_id": .string("DEV-1"), "data": .object(data), "at": .string("2027-01-15T08:00:00.500+00:00"),
        ]
        let row = try #require(NowPlayingRow(rest: json))
        #expect(row.deviceId == "dev-1")
        #expect(row.at == 1_800_000_000_500)
    }

    private func signedIn(_ server: StubServer) -> AccountAPI {
        server.api(session: AccountSession(
            accessToken: "t", refreshToken: "r", expiresAt: .distantFuture, userID: "me"
        ))
    }

    @Test func apiSetClearAndList() async throws {
        let server = StubServer()
        let data = try #require(record().dataJSON.object)
        let listed = CloudJSON.array([.object(["device_id": .string("d2"), "data": .object(data), "at": .number(5)])])
        let listedText = try String(decoding: JSONEncoder().encode(listed), as: UTF8.self)
        server.handle { request in
            request.httpMethod == "GET" ? StubServer.json(listedText) : StubServer.json("", status: 204)
        }
        let api = signedIn(server)
        try await api.nowPlayingSet(device: "dev-1", record: record())
        try await api.nowPlayingClear(device: "dev-1")
        let rows = try await api.nowPlaying()
        #expect(server.requests[0].url?.path == "/rest/v1/rpc/now_playing_set")
        #expect(body(server.requests[0])?["p_device"] == .string("dev-1"))
        #expect(body(server.requests[0])?["p_data"]?["state"] == .string("playing"))
        #expect(server.requests[1].url?.path == "/rest/v1/rpc/now_playing_clear")
        #expect(server.requests[2].url?.path == "/rest/v1/now_playing")
        #expect(query(server.requests[2], "select") == "device_id,data,at")
        #expect(rows.count == 1)
        #expect(rows[0].deviceId == "d2")
    }
}

struct RealtimeProtocolTests {
    private let topic = "realtime:now_playing:u1"

    private func object(_ data: Data) throws -> [String: CloudJSON] {
        try #require(JSONDecoder().decode(CloudJSON.self, from: data).object)
    }

    @Test func socketURL() throws {
        let url = try RealtimeProtocol.socketURL(base: #require(URL(string: "https://abc.supabase.co")), key: "K")
        #expect(url?.absoluteString == "wss://abc.supabase.co/realtime/v1/websocket?apikey=K&vsn=1.0.0")
    }

    @Test func joinFrame() throws {
        let frame = try object(RealtimeProtocol.join(topic: topic, accessToken: "jwt", ref: 1))
        #expect(frame["topic"] == .string(topic))
        #expect(frame["event"] == .string("phx_join"))
        #expect(frame["ref"] == .string("1"))
        #expect(frame["join_ref"] == .string("1"))
        let payload = try #require(frame["payload"]?.object)
        #expect(payload["access_token"] == .string("jwt"))
        #expect(payload["config"]?["private"] == .bool(true))
        #expect(payload["config"]?["broadcast"]?["self"] == .bool(false))
    }

    @Test func heartbeatAndTokenFrames() throws {
        let beat = try object(RealtimeProtocol.heartbeat(ref: 7))
        #expect(beat["topic"] == .string("phoenix"))
        #expect(beat["event"] == .string("heartbeat"))
        let token = try object(RealtimeProtocol.accessToken(topic: topic, token: "new", ref: 8, joinRef: 1))
        #expect(token["event"] == .string("access_token"))
        #expect(token["payload"]?["access_token"] == .string("new"))
        #expect(token["join_ref"] == .string("1"))
    }

    @Test func decodesBroadcasts() {
        let set = """
        {"topic":"\(topic)","event":"broadcast","ref":null,"payload":{"event":"set","type":"broadcast",
         "payload":{"device_id":"D1","at":1800000000000,
          "data":{"kind":"manga","itemKey":"manga:1:/a","unitKey":"ch:/1","state":"paused","position":3}}}}
        """
        guard case let .nowPlayingSet(row) = RealtimeProtocol.decode(Data(set.utf8), topic: topic) else {
            Issue.record("expected set")
            return
        }
        #expect(row.deviceId == "d1")
        #expect(row.at == 1_800_000_000_000)
        #expect(row.record(deviceName: "iPad")?.position == 3)
        let clear = """
        {"topic":"\(topic)","event":"broadcast","payload":{"event":"clear","payload":{"device_id":"D1"}},"ref":null}
        """
        #expect(RealtimeProtocol.decode(Data(clear.utf8), topic: topic) == .nowPlayingClear(deviceId: "d1"))
    }

    @Test func decodesRepliesAndIgnoresNoise() {
        let joined = #"{"topic":"\#(topic)","event":"phx_reply","ref":"1","#
            + #""payload":{"status":"ok","response":{"postgres_changes":[]}}}"#
        #expect(RealtimeProtocol.decode(Data(joined.utf8), topic: topic) == .joined(ok: true))
        let refused = #"{"topic":"\#(topic)","event":"phx_reply","ref":"1","#
            + #""payload":{"status":"error","response":{"reason":"x"}}}"#
        #expect(RealtimeProtocol.decode(Data(refused.utf8), topic: topic) == .joined(ok: false))
        let heartbeat = #"{"topic":"phoenix","event":"phx_reply","ref":"2","payload":{"status":"ok","response":{}}}"#
        #expect(RealtimeProtocol.decode(Data(heartbeat.utf8), topic: topic) == .other)
        let closed = #"{"topic":"\#(topic)","event":"phx_close","payload":{},"ref":null}"#
        #expect(RealtimeProtocol.decode(Data(closed.utf8), topic: topic) == .channelClosed)
        #expect(RealtimeProtocol.decode(Data("nope".utf8), topic: topic) == .other)
    }

    @Test func backoffGrowsAndCaps() {
        #expect(RealtimeProtocol.backoff(attempt: 0) == 1)
        #expect(RealtimeProtocol.backoff(attempt: 1) == 2)
        #expect(RealtimeProtocol.backoff(attempt: 4) == 16)
        #expect(RealtimeProtocol.backoff(attempt: 9) == 30)
        #expect(RealtimeProtocol.backoff(attempt: 0, jitter: 1) == 1.25)
    }
}
