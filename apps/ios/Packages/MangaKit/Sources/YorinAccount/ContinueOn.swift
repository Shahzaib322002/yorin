import Foundation

/// One device's now-playing record (`contracts/fixtures/sync/README.md`, "Now playing (Continue on)"): the row's
/// `data` plus its `deviceId` and the device's name.
public struct NowPlayingRecord: Sendable, Equatable, Codable {
    public enum Kind: String, Sendable, Codable {
        case manga, media, novel
    }

    public enum State: String, Sendable, Codable {
        case playing, paused, finished
    }

    public struct Origin: Sendable, Equatable, Codable {
        public var id: String
        public var name: String

        public init(id: String, name: String) {
            self.id = id
            self.name = name
        }
    }

    public var deviceId: String
    public var deviceName: String
    public var kind: Kind
    public var itemKey: String
    public var title: String?
    public var cover: String?
    public var unitKey: String
    public var unitLabel: String?
    /// Media: milliseconds; reading: the 0-based page index.
    public var position: Int64
    /// Media: duration in ms; reading: page count; 0 when unknown.
    public var length: Int64
    public var source: Origin?
    /// Media only: the add-on or server that played it.
    public var provider: Origin?
    public var state: State
    /// When the device wrote it, ms since epoch.
    public var at: Int64

    public init(
        deviceId: String, deviceName: String, kind: Kind, itemKey: String, title: String? = nil, cover: String? = nil,
        unitKey: String, unitLabel: String? = nil, position: Int64, length: Int64, source: Origin? = nil,
        provider: Origin? = nil, state: State, at: Int64
    ) {
        self.deviceId = deviceId
        self.deviceName = deviceName
        self.kind = kind
        self.itemKey = itemKey
        self.title = title
        self.cover = cover
        self.unitKey = unitKey
        self.unitLabel = unitLabel
        self.position = position
        self.length = length
        self.source = source
        self.provider = provider
        self.state = state
        self.at = at
    }
}

/// This device's progress on a unit, to hide a card for something already continued here.
public struct ContinueOnLocalProgress: Sendable, Equatable {
    public var itemKey: String
    public var unitKey: String
    public var position: Int64
    public var updatedAt: Int64

    public init(itemKey: String, unitKey: String, position: Int64, updatedAt: Int64) {
        self.itemKey = itemKey
        self.unitKey = unitKey
        self.position = position
        self.updatedAt = updatedAt
    }
}

/// A dismissed card: hidden until that device publishes a newer record.
public struct ContinueOnDismissal: Sendable, Hashable, Codable {
    public var deviceId: String
    public var at: Int64

    public init(deviceId: String, at: Int64) {
        self.deviceId = deviceId
        self.at = at
    }
}

public struct ContinueOnCard: Sendable, Equatable {
    /// The record, its state `paused` when a playing device went silent.
    public var record: NowPlayingRecord

    public var deviceId: String {
        record.deviceId
    }

    public var isPlaying: Bool {
        record.state == .playing
    }

    /// The position to show at `nowMs` (the running clock for a playing video).
    public func position(at nowMs: Int64) -> Int64 {
        ContinueOn.estimatedPosition(record, nowMs: nowMs)
    }
}

/// The "Continue on" choice rules, the same on every platform (`continueOn` in `contracts/fixtures/logic-cases.json`).
public enum ContinueOn {
    /// A playing record without a heartbeat for longer than this counts as paused.
    public static let silentAfterMs: Int64 = 3 * 60 * 1000
    /// Paused records older than this are not shown.
    public static let staleAfterMs: Int64 = 7 * 24 * 60 * 60 * 1000
    public static let maxCards = 3

    /// Whether this device fetches and listens for other devices' rows: signed in, not held back, and "Show what my
    /// other devices are playing" on. Off means no Realtime socket, no polling and no cards or hints.
    public static func receives(showSetting: Bool, signedIn: Bool, held: Bool) -> Bool {
        showSetting && signedIn && !held
    }

    public static func pick(
        _ records: [NowPlayingRecord],
        thisDeviceId: String,
        nowMs: Int64,
        localProgress: [ContinueOnLocalProgress],
        dismissed: Set<ContinueOnDismissal>
    ) -> [ContinueOnCard] {
        var newest: [String: NowPlayingRecord] = [:]
        for record in records {
            if let kept = newest[record.deviceId], kept.at >= record.at {
                continue
            }
            newest[record.deviceId] = record
        }
        var cards: [ContinueOnCard] = []
        for var record in newest.values {
            if record.deviceId == thisDeviceId || record.state == .finished {
                continue
            }
            if record.state == .playing, nowMs - record.at > silentAfterMs {
                record.state = .paused
            }
            if record.state == .paused, nowMs - record.at > staleAfterMs {
                continue
            }
            let continuedHere = localProgress.contains {
                $0.itemKey == record.itemKey && $0.unitKey == record.unitKey
                    && $0.updatedAt > record.at && $0.position >= record.position
            }
            if continuedHere {
                continue
            }
            if dismissed.contains(ContinueOnDismissal(deviceId: record.deviceId, at: record.at)) {
                continue
            }
            cards.append(ContinueOnCard(record: record))
        }
        cards.sort { a, b in
            if a.isPlaying != b.isPlaying {
                return a.isPlaying
            }
            if a.record.at != b.record.at {
                return a.record.at > b.record.at
            }
            return a.deviceId < b.deviceId
        }
        return Array(cards.prefix(maxCards))
    }

    /// Where the other device is now: a playing video runs on from `at` (capped at its length when known); paused,
    /// finished and reading records stay at their position.
    public static func estimatedPosition(_ record: NowPlayingRecord, nowMs: Int64) -> Int64 {
        guard record.state == .playing, record.kind == .media else { return record.position }
        let running = record.position + max(0, nowMs - record.at)
        return record.length > 0 ? min(running, record.length) : running
    }
}
