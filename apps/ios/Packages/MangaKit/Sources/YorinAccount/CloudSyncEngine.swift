import Foundation
import MangaData

/// One page of `sync_pull`.
public struct CloudPullPage: Sendable, Equatable {
    public var rows: [CloudRow]
    public var cursor: Int64
    public var more: Bool
    /// The server's clock when it answered, for the clock offset.
    public var serverTime: Millis?

    public init(rows: [CloudRow], cursor: Int64, more: Bool, serverTime: Millis?) {
        self.rows = rows
        self.cursor = cursor
        self.more = more
        self.serverTime = serverTime
    }

    init(json: CloudJSON) throws {
        guard let object = json.object, let cursor = object["cursor"]?.int64 else { throw AccountError.invalidResponse }
        var rows: [CloudRow] = []
        for table in CloudTable.allCases {
            for row in object[table.rawValue]?.array ?? [] {
                if let fields = row.object, let parsed = CloudRow(table: table, json: fields) {
                    rows.append(parsed)
                }
            }
        }
        self.init(
            rows: rows,
            cursor: cursor,
            more: object["more"]?.bool ?? false,
            serverTime: object["server_time"]?.string.flatMap(CloudTime.parse)
        )
    }
}

/// The server side of a sync (`AccountAPI`, or a fake in tests).
public protocol CloudSyncRemote: Sendable {
    func pull(cursor: Int64, limit: Int) async throws -> CloudPullPage
    @discardableResult func push(_ rows: [CloudRow]) async throws -> Int
}

/// This device's side of a sync (`AppDatabase`, or a fake in tests).
public protocol CloudSyncLocal: Sendable {
    func changedRows(since: Millis?, offset: Millis) async throws -> [CloudRow]
    func recordPushed(_ rows: [CloudRow]) async throws
    func apply(_ rows: [CloudRow], offset: Millis) async throws -> CloudApplyReport
    func retryPending(offset: Millis) async throws -> CloudApplyReport
}

extension AppDatabase: CloudSyncLocal {
    public func changedRows(since: Millis?, offset: Millis) async throws -> [CloudRow] {
        try await cloudChangedRows(since: since, offset: offset)
    }

    public func recordPushed(_ rows: [CloudRow]) async throws {
        try await cloudRecordPushed(rows)
    }

    public func apply(_ rows: [CloudRow], offset: Millis) async throws -> CloudApplyReport {
        try await cloudApply(rows, offset: offset)
    }

    public func retryPending(offset: Millis) async throws -> CloudApplyReport {
        try await cloudRetryPending(offset: offset)
    }
}

/// What a device remembers between syncs. Forgotten on sign-out.
public struct CloudSyncState: Codable, Sendable, Equatable {
    /// `sync_pull`'s cursor (0 before the first pull).
    public var cursor: Int64 = 0
    /// Local rows changed after this (server clock) still need pushing; nil until the first push, which sends
    /// everything (the first sign-in merges, never replaces).
    public var pushedUntil: Millis?
    /// Server clock minus this device's clock, from the last pull.
    public var offset: Millis = 0

    public init(cursor: Int64 = 0, pushedUntil: Millis? = nil, offset: Millis = 0) {
        self.cursor = cursor
        self.pushedUntil = pushedUntil
        self.offset = offset
    }
}

/// What one sync did.
public struct CloudSyncSummary: Sendable, Equatable {
    public var pulled = 0
    public var pushed = 0
    public var applied = CloudApplyReport()
    /// The library rows pushed (for the activity feed).
    public var pushedLibrary: [CloudRow] = []

    public init() {}
}

/// Runs a sync as the contract orders it: pull to the end, push what changed here since the last push (in batches
/// of at most 2000 rows), pull once more.
public struct CloudSyncEngine: Sendable {
    public static let maxPushRows = 2000
    public static let pageSize = 1000

    let local: any CloudSyncLocal
    let remote: any CloudSyncRemote
    let batchSize: Int
    let pageSize: Int
    let now: @Sendable () -> Millis

    public init(
        local: any CloudSyncLocal,
        remote: any CloudSyncRemote,
        batchSize: Int = CloudSyncEngine.maxPushRows,
        pageSize: Int = CloudSyncEngine.pageSize,
        now: @escaping @Sendable () -> Millis = { Date().millis }
    ) {
        self.local = local
        self.remote = remote
        self.batchSize = min(batchSize, Self.maxPushRows)
        self.pageSize = pageSize
        self.now = now
    }

    public func sync(_ start: CloudSyncState) async throws -> (CloudSyncState, CloudSyncSummary) {
        var state = start
        var summary = CloudSyncSummary()
        summary.applied = try await local.retryPending(offset: state.offset)
        try await pullAll(&state, &summary)

        // A little before the moment the rows were read, so a change made while reading is pushed next time.
        let readAt = now() + state.offset - 1000
        let rows = try await local.changedRows(since: state.pushedUntil, offset: state.offset)
        for start in stride(from: 0, to: rows.count, by: batchSize) {
            try Task.checkCancellation()
            let batch = Array(rows[start ..< min(start + batchSize, rows.count)])
            try await remote.push(batch)
            try await local.recordPushed(batch)
            summary.pushed += batch.count
        }
        summary.pushedLibrary = rows.filter { $0.table == .library }
        state.pushedUntil = max(readAt, state.pushedUntil ?? Millis.min)

        // Changes other devices made meanwhile (and the server's view of this push).
        try await pullAll(&state, &summary)
        return (state, summary)
    }

    private func pullAll(_ state: inout CloudSyncState, _ summary: inout CloudSyncSummary) async throws {
        while true {
            try Task.checkCancellation()
            let page = try await remote.pull(cursor: state.cursor, limit: pageSize)
            if let serverTime = page.serverTime {
                state.offset = serverTime - now()
            }
            if !page.rows.isEmpty {
                summary.applied = try await summary.applied + local.apply(page.rows, offset: state.offset)
                summary.pulled += page.rows.count
            }
            let advanced = page.cursor > state.cursor
            state.cursor = max(state.cursor, page.cursor)
            // A server that says "more" without moving the cursor would loop forever.
            guard page.more, advanced else { return }
        }
    }
}
