import Foundation
import MangaData

/// What a Supabase Realtime socket says to us, after `RealtimeProtocol.decode`.
public enum RealtimeEvent: Sendable, Equatable {
    /// `phx_reply` to the join: the channel is open (`ok`) or refused.
    case joined(ok: Bool)
    /// A `set` broadcast: a device wrote its now-playing row.
    case nowPlayingSet(NowPlayingRow)
    /// A `clear` broadcast: a device's row was deleted.
    case nowPlayingClear(deviceId: String)
    /// `phx_error` or `phx_close` on the channel.
    case channelClosed
    /// The socket dropped or could not connect; the client is retrying with backoff.
    case disconnected
    /// Replies to heartbeats and access-token pushes, system messages, anything else.
    case other
}

/// The Phoenix channel protocol (vsn 1.0.0: one JSON object per frame) as Supabase Realtime speaks it, as pure
/// encode and decode functions. Tokens are only ever put into frames, never into logs or errors.
public enum RealtimeProtocol {
    public static let heartbeatInterval: Duration = .seconds(25)

    /// `<supabase url>/realtime/v1/websocket?apikey=<key>&vsn=1.0.0` over wss.
    public static func socketURL(base: URL, key: String) -> URL? {
        guard var components = URLComponents(url: base, resolvingAgainstBaseURL: false) else { return nil }
        components.scheme = components.scheme == "http" ? "ws" : "wss"
        components.path = (components.path.hasSuffix("/") ? String(components.path.dropLast()) : components.path)
            + "/realtime/v1/websocket"
        components.queryItems = [URLQueryItem(name: "apikey", value: key), URLQueryItem(name: "vsn", value: "1.0.0")]
        return components.url
    }

    /// The channel topic for the user's now-playing rows.
    public static func nowPlayingTopic(userID: String) -> String {
        "realtime:now_playing:\(userID.lowercased())"
    }

    public static func join(topic: String, accessToken: String, ref: Int) -> Data {
        encode(topic: topic, event: "phx_join", ref: ref, joinRef: ref, payload: [
            "config": .object([
                "broadcast": .object(["self": .bool(false)]),
                "presence": .object(["enabled": .bool(false)]),
                "private": .bool(true),
            ]),
            "access_token": .string(accessToken),
        ])
    }

    public static func heartbeat(ref: Int) -> Data {
        encode(topic: "phoenix", event: "heartbeat", ref: ref, joinRef: nil, payload: [:])
    }

    /// Sent when the access token was refreshed, so the channel keeps authorising.
    public static func accessToken(topic: String, token: String, ref: Int, joinRef: Int?) -> Data {
        let payload: [String: CloudJSON] = ["access_token": .string(token)]
        return encode(topic: topic, event: "access_token", ref: ref, joinRef: joinRef, payload: payload)
    }

    public static func leave(topic: String, ref: Int, joinRef: Int?) -> Data {
        encode(topic: topic, event: "phx_leave", ref: ref, joinRef: joinRef, payload: [:])
    }

    static func encode(topic: String, event: String, ref: Int, joinRef: Int?, payload: [String: CloudJSON]) -> Data {
        var frame: [String: CloudJSON] = [
            "topic": .string(topic),
            "event": .string(event),
            "payload": .object(payload),
            "ref": .string(String(ref)),
        ]
        if let joinRef {
            frame["join_ref"] = .string(String(joinRef))
        }
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        return (try? encoder.encode(CloudJSON.object(frame))) ?? Data()
    }

    /// One incoming frame for `topic`. Frames for other topics, malformed frames and unknown broadcasts are `.other`.
    // swiftlint:disable:next cyclomatic_complexity
    public static func decode(_ data: Data, topic: String) -> RealtimeEvent {
        guard let frame = try? JSONDecoder().decode(CloudJSON.self, from: data).object,
              frame["topic"]?.string == topic,
              let event = frame["event"]?.string
        else { return .other }
        let payload = frame["payload"]?.object ?? [:]
        switch event {
        case "phx_reply":
            // Heartbeat and token replies come on other refs; a join reply carries the channel's `response`.
            guard payload["response"]?.object != nil || payload["status"]?.string == "error" else { return .other }
            return .joined(ok: payload["status"]?.string == "ok")
        case "phx_error", "phx_close":
            return .channelClosed
        case "broadcast":
            let inner = payload["payload"]?.object ?? [:]
            switch payload["event"]?.string {
            case "set":
                guard let id = inner["device_id"]?.string, let data = inner["data"]?.object else { return .other }
                let at = inner["at"]?.int64 ?? data["at"]?.int64 ?? 0
                return .nowPlayingSet(NowPlayingRow(deviceId: id, data: data, at: at))
            case "clear":
                guard let id = inner["device_id"]?.string else { return .other }
                return .nowPlayingClear(deviceId: id.lowercased())
            default:
                return .other
            }
        default:
            return .other
        }
    }

    /// Seconds to wait before reconnect number `attempt` (0 = first retry): 1, 2, 4 … capped at 30, plus up to a
    /// quarter as jitter (`jitter` 0 ... 1).
    public static func backoff(attempt: Int, jitter: Double = 0) -> Double {
        let base = min(30.0, Double(1 << min(max(attempt, 0), 5)))
        return base * (1 + 0.25 * min(max(jitter, 0), 1))
    }
}
