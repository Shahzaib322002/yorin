import Foundation
import MangaData

/// One setup row (`{setup_key, kind, data, updated_at, deleted}`), pushed as `p_changes.setup` and pulled as
/// `setup`. `data` keeps fields this app doesn't know, which go back unchanged.
public struct SetupRow: Hashable, Sendable {
    public var key: String
    public var kind: String
    public var data: [String: CloudJSON]
    public var updatedAt: Millis
    public var deleted: Bool

    public init(
        key: String,
        kind: String? = nil,
        data: [String: CloudJSON] = [:],
        updatedAt: Millis = 0,
        deleted: Bool = false
    ) {
        self.key = key
        self.kind = kind ?? key.split(separator: ":", maxSplits: 1, omittingEmptySubsequences: false).first
            .map(String.init) ?? ""
        self.data = data
        self.updatedAt = updatedAt
        self.deleted = deleted
    }

    /// A row as the server sends it; nil without its key or time.
    public init?(json: [String: CloudJSON]) {
        guard let key = json["setup_key"]?.string, !key.isEmpty,
              let time = json["updated_at"]?.string.flatMap(CloudTime.parse) else { return nil }
        self.init(
            key: key,
            kind: json["kind"]?.string,
            data: json["data"]?.object ?? [:],
            updatedAt: time,
            deleted: json["deleted"]?.bool ?? false
        )
    }

    public var json: [String: CloudJSON] {
        [
            "setup_key": .string(key),
            "kind": .string(kind),
            "data": .object(data),
            "updated_at": .string(CloudTime.format(updatedAt)),
            "deleted": .bool(deleted),
        ]
    }

    /// The row's `data` string at `field`, "" when missing.
    public func text(_ field: String) -> String {
        data[field]?.string ?? ""
    }
}

/// How an incoming row meets the local one (`README`, "Setup › Merge").
public enum SetupMerge {
    public enum Outcome: Equatable, Sendable {
        case takeIncoming
        case keepLocal
        /// First sign-in: a tombstone at least as new as the live local row. The device keeps the row, gives it the
        /// current server-offset time and pushes it, so the account gets it back.
        case keepAndRestamp
    }

    /// The library rule: newer wins, equal keeps local, a tombstone without a local row is ignored.
    public static func incomingWins(local: SetupRow?, incoming: SetupRow) -> Bool {
        guard let local else { return !incoming.deleted }
        return incoming.updatedAt > local.updatedAt
    }

    public static func resolve(local: SetupRow?, incoming: SetupRow, firstSync: Bool) -> Outcome {
        if firstSync, incoming.deleted, let local, !local.deleted, incoming.updatedAt >= local.updatedAt {
            return .keepAndRestamp
        }
        return incomingWins(local: local, incoming: incoming) ? .takeIncoming : .keepLocal
    }
}
