import Foundation
import MangaData

/// The `now_playing` row as a record (`contracts/fixtures/sync/README.md`, "Now playing (Continue on)"), and the
/// record as the JSON `now_playing_set` takes.
public extension NowPlayingRecord {
    /// From a row's `data`. `at` is the row's server-stamped time (ms); it wins over `data.at`. Nil without the
    /// required fields or with an unknown kind or state.
    init?(deviceId: String, deviceName: String, data: [String: CloudJSON], at: Int64?) {
        guard let kind = data["kind"]?.string.flatMap(Kind.init(rawValue:)),
              let itemKey = data["itemKey"]?.string, !itemKey.isEmpty,
              let unitKey = data["unitKey"]?.string, !unitKey.isEmpty,
              let state = data["state"]?.string.flatMap(State.init(rawValue:)),
              let time = at ?? data["at"]?.int64
        else { return nil }
        func origin(_ json: CloudJSON?) -> Origin? {
            guard let object = json?.object, let id = object["id"]?.string else { return nil }
            return Origin(id: id, name: object["name"]?.string ?? "")
        }
        self.init(
            deviceId: deviceId.lowercased(),
            deviceName: deviceName,
            kind: kind,
            itemKey: itemKey,
            title: data["title"]?.string,
            cover: data["cover"]?.string,
            unitKey: unitKey,
            unitLabel: data["unitLabel"]?.string,
            position: max(0, data["position"]?.int64 ?? 0),
            length: max(0, data["length"]?.int64 ?? 0),
            source: origin(data["source"]),
            provider: origin(data["provider"]),
            state: state,
            at: time
        )
    }

    /// The `data` JSON a device publishes.
    var dataJSON: CloudJSON {
        func origin(_ value: Origin) -> CloudJSON {
            .object(["id": .string(value.id), "name": .string(value.name)])
        }
        var object: [String: CloudJSON] = [
            "kind": .string(kind.rawValue),
            "itemKey": .string(itemKey),
            "title": .string(title ?? ""),
            "unitKey": .string(unitKey),
            "unitLabel": .string(unitLabel ?? ""),
            "position": .number(Double(position)),
            "length": .number(Double(length)),
            "state": .string(state.rawValue),
            "at": .number(Double(at)),
        ]
        if let cover, !cover.isEmpty {
            object["cover"] = .string(cover)
        }
        if let source {
            object["source"] = origin(source)
        }
        if let provider {
            object["provider"] = origin(provider)
        }
        return .object(object)
    }
}

/// A `now_playing` row as the REST read (`select=device_id,data,at`) or a Realtime `set` broadcast gives it.
public struct NowPlayingRow: Sendable, Equatable {
    public var deviceId: String
    public var data: [String: CloudJSON]
    /// Server-stamped, ms since epoch.
    public var at: Int64

    public init(deviceId: String, data: [String: CloudJSON], at: Int64) {
        self.deviceId = deviceId.lowercased()
        self.data = data
        self.at = at
    }

    /// A REST row: `at` is a timestamp string.
    init?(rest json: [String: CloudJSON]) {
        guard let id = json["device_id"]?.string, let data = json["data"]?.object else { return nil }
        let time = json["at"]?.string.flatMap(CloudTime.parse) ?? json["at"]?.int64 ?? data["at"]?.int64 ?? 0
        self.init(deviceId: id, data: data, at: time)
    }

    public func record(deviceName: String) -> NowPlayingRecord? {
        NowPlayingRecord(deviceId: deviceId, deviceName: deviceName, data: data, at: at > 0 ? at : nil)
    }
}
