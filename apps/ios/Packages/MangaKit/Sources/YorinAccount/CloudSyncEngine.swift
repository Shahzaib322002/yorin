import Foundation
import MangaData

/// One page of `sync_pull`.
public struct CloudPullPage: Sendable, Equatable {
    public var rows: [CloudRow]
    public var cursor: Int64
    public var more: Bool
    /// The server's clock when it answered, for the clock offset.
    public var serverTime: Millis?
    /// The setup rows of the page; nil when the reply has no `setup` (a server without setup sync).
    public var setup: [SetupRow]?

    public init(rows: [CloudRow], cursor: Int64, more: Bool, serverTime: Millis?, setup: [SetupRow]? = nil) {
        self.rows = rows
        self.cursor = cursor
        self.more = more
        self.serverTime = serverTime
        self.setup = setup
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
            serverTime: object["server_time"]?.string.flatMap(CloudTime.parse),
            setup: object["setup"]?.array.map { $0.compactMap { $0.object.flatMap(SetupRow.init(json:)) } }
        )
    }
}

/// The server side of a sync (`AccountAPI`, or a fake in tests).
public protocol CloudSyncRemote: Sendable {
    func pull(cursor: Int64, limit: Int) async throws -> CloudPullPage
    @discardableResult func push(_ rows: [CloudRow]) async throws -> Int
    /// `sync_push` of setup rows (at most 2000).
    func pushSetup(_ rows: [SetupRow]) async throws
    /// `setup_pull`: only the setup rows, to catch up on an account whose `sync_pull` cursor is past older ones.
    func setupPull(cursor: Int64, limit: Int) async throws -> CloudPullPage
}

public extension CloudSyncRemote {
    func pushSetup(_: [SetupRow]) async throws {}

    func setupPull(cursor _: Int64, limit _: Int) async throws -> CloudPullPage {
        throw AccountError.invalidResponse
    }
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
    /// This device has read every setup row the account holds (from the first pull, or the `setup_pull` catch-up).
    /// False while the setting is off or the server has no setup sync yet.
    public var setupCaughtUp = false

    public init(cursor: Int64 = 0, pushedUntil: Millis? = nil, offset: Millis = 0, setupCaughtUp: Bool = false) {
        self.cursor = cursor
        self.pushedUntil = pushedUntil
        self.offset = offset
        self.setupCaughtUp = setupCaughtUp
    }

    enum CodingKeys: String, CodingKey { case cursor, pushedUntil, offset, setupCaughtUp }

    public init(from decoder: any Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        cursor = try values.decodeIfPresent(Int64.self, forKey: .cursor) ?? 0
        pushedUntil = try values.decodeIfPresent(Millis.self, forKey: .pushedUntil)
        offset = try values.decodeIfPresent(Millis.self, forKey: .offset) ?? 0
        setupCaughtUp = try values.decodeIfPresent(Bool.self, forKey: .setupCaughtUp) ?? false
    }
}

/// What one sync did.
public struct CloudSyncSummary: Sendable, Equatable {
    public var pulled = 0
    public var pushed = 0
    public var applied = CloudApplyReport()
    /// The library rows pushed (for the activity feed).
    public var pushedLibrary: [CloudRow] = []
    /// What setup sync did; nil when it is off or the server has no setup sync yet.
    public var setup: SetupSyncReport?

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
    /// Setup sync (Settings › Account › Sources and extensions); nil while it is off.
    let setup: SetupSyncHooks?

    public init(
        local: any CloudSyncLocal,
        remote: any CloudSyncRemote,
        setup: SetupSyncHooks? = nil,
        batchSize: Int = CloudSyncEngine.maxPushRows,
        pageSize: Int = CloudSyncEngine.pageSize,
        now: @escaping @Sendable () -> Millis = { Date().millis }
    ) {
        self.local = local
        self.remote = remote
        self.setup = setup
        self.batchSize = min(batchSize, Self.maxPushRows)
        self.pageSize = pageSize
        self.now = now
    }

    public func sync(_ start: CloudSyncState) async throws -> (CloudSyncState, CloudSyncSummary) {
        var state = start
        var summary = CloudSyncSummary()
        summary.applied = try await local.retryPending(offset: state.offset)
        var setupRun = SetupRun(firstSync: !state.setupCaughtUp && state.cursor == 0)
        if setup == nil {
            state.setupCaughtUp = false
        } else if let setup {
            // Changes made here since the last sync get their time before anything is pulled, so a newer change
            // elsewhere wins and an older one does not.
            let collected = await setup.mirror.collect(setup.device.collect(), now: now() + state.offset)
            setupRun.report.collected = collected
        }
        try await pullAll(&state, &summary, &setupRun)
        await catchUpSetup(&state, &setupRun)
        if let setup, setupRun.ready {
            await applySetup(setup, &setupRun, state)
        }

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
        if let setup, setupRun.ready {
            await pushSetup(setup, &setupRun)
        }

        // Changes other devices made meanwhile (and the server's view of this push).
        let before = setupRun.report.pulled
        try await pullAll(&state, &summary, &setupRun)
        if let setup, setupRun.ready, setupRun.report.pulled > before {
            await applySetup(setup, &setupRun, state)
        }
        setupRun.report.error = setupRun.failure
        summary.setup = setup == nil || !setupRun.ready ? nil : setupRun.report
        return (state, summary)
    }

    /// Where setup sync stands during one sync.
    private struct SetupRun {
        /// The first sign-in on this account: incoming tombstones never remove what the device has.
        var firstSync: Bool
        /// A reply carried `setup`, so the server has setup sync.
        var ready = false
        var report = SetupSyncReport()
        var failure: String?
    }

    private func applySetup(_ setup: SetupSyncHooks, _ run: inout SetupRun, _ state: CloudSyncState) async {
        let report = await setup.device.apply(mirror: setup.mirror)
        run.report.installed += report.installed
        run.report.removed += report.removed
        run.report.needsUser = report.needsUser
        run.report.failed = report.failed
        // What the device has after applying, so the items just installed count as held.
        run.report.collected += await setup.mirror.collect(setup.device.collect(), now: now() + state.offset)
    }

    private func pushSetup(_ setup: SetupSyncHooks, _ run: inout SetupRun) async {
        let rows = await setup.mirror.dirtyRows()
        do {
            for start in stride(from: 0, to: rows.count, by: batchSize) {
                try Task.checkCancellation()
                let batch = Array(rows[start ..< min(start + batchSize, rows.count)])
                try await remote.pushSetup(batch)
                await setup.mirror.recordPushed(batch)
                run.report.pushed += batch.count
            }
        } catch {
            // The library has been pushed; setup rows stay dirty and go next time (a full account, a server hiccup).
            run.failure = error.localizedDescription
        }
    }

    /// An account this device already syncs, on the first build with setup sync (or the setting turned back on): its
    /// cursor is past older setup rows, so they are read once with `setup_pull`.
    private func catchUpSetup(_ state: inout CloudSyncState, _ run: inout SetupRun) async {
        guard let setup, run.ready, !state.setupCaughtUp else { return }
        var cursor: Int64 = 0
        do {
            while true {
                try Task.checkCancellation()
                let page = try await remote.setupPull(cursor: cursor, limit: pageSize)
                let pulled = page.setup ?? []
                if !pulled.isEmpty {
                    run.report.pulled += await setup.mirror.merge(pulled, firstSync: true, now: now() + state.offset)
                }
                let advanced = page.cursor > cursor
                cursor = max(cursor, page.cursor)
                guard page.more, advanced else { break }
            }
            state.setupCaughtUp = true
        } catch {
            run.failure = error.localizedDescription
        }
    }

    private func pullAll(
        _ state: inout CloudSyncState,
        _ summary: inout CloudSyncSummary,
        _ setupRun: inout SetupRun
    ) async throws {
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
            if let setup, let rows = page.setup {
                setupRun.ready = true
                if !rows.isEmpty {
                    setupRun.report.pulled += await setup.mirror.merge(
                        rows,
                        firstSync: setupRun.firstSync,
                        now: now() + state.offset
                    )
                }
                // A pull that began at cursor 0 has seen every setup row.
                if setupRun.firstSync {
                    state.setupCaughtUp = true
                }
            }
            let advanced = page.cursor > state.cursor
            state.cursor = max(state.cursor, page.cursor)
            // A server that says "more" without moving the cursor would loop forever.
            guard page.more, advanced else { return }
        }
    }
}
