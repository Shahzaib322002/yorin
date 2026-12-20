import Foundation
import Testing
@testable import MangaData
@testable import YorinAccount

/// A device with a fixed setup, and a record of what the plan applied.
actor FakeSetupDevice: SetupSyncDevice {
    var items: [SetupCollection.Item]
    var applied = 0
    var covers = true
    private(set) var collects = 0

    init(items: [SetupCollection.Item] = []) {
        self.items = items
    }

    func set(_ items: [SetupCollection.Item]) {
        self.items = items
    }

    func collect() async -> SetupCollection {
        collects += 1
        let covers = covers
        return SetupCollection(items: items, covers: { _ in covers })
    }

    func apply(mirror: SetupMirror) async -> SetupSyncReport {
        applied += 1
        var report = SetupSyncReport()
        for row in await mirror.toPlan() where !row.deleted {
            await mirror.record(key: row.key, status: .done)
            items.append(.init(key: row.key, data: row.data))
            report.installed += 1
        }
        return report
    }
}

/// A server with (or without) setup sync.
actor FakeSetupRemote: CloudSyncRemote {
    var ready: Bool
    var stored: [SetupRow]
    private(set) var pushedSetup: [[SetupRow]] = []
    private(set) var catchUps = 0

    init(ready: Bool, stored: [SetupRow] = []) {
        self.ready = ready
        self.stored = stored
    }

    func pull(cursor: Int64, limit _: Int) async throws -> CloudPullPage {
        CloudPullPage(rows: [], cursor: max(cursor, 5), more: false, serverTime: nil, setup: ready ? stored : nil)
    }

    func push(_: [CloudRow]) async throws -> Int {
        0
    }

    func pushSetup(_ rows: [SetupRow]) async throws {
        pushedSetup.append(rows)
        for row in rows where SetupMerge.incomingWins(local: stored.first { $0.key == row.key }, incoming: row) {
            stored.removeAll { $0.key == row.key }
            stored.append(row)
        }
    }

    func setupPull(cursor _: Int64, limit _: Int) async throws -> CloudPullPage {
        catchUps += 1
        return CloudPullPage(rows: [], cursor: 9, more: false, serverTime: nil, setup: stored)
    }
}

private func item(_ key: String, _ data: [String: CloudJSON] = [:]) -> SetupCollection.Item {
    .init(key: key, data: data)
}

private let repoKey = "repo:yorin-js:https://example.org/index.json"
private let extKey = "ext:yorin-js:en.example"
private let extData: [String: CloudJSON] = [
    "repo_url": .string("https://example.org/index.json"),
    "name": .string("Example"),
]

struct SetupMirrorTests {
    @Test func newLocalItemsAreStampedAndPushed() async {
        let mirror = SetupMirror(url: nil)
        let written = await mirror.collect(SetupCollection(items: [item(extKey, extData)]), now: 1000)
        #expect(written == 1)
        let rows = await mirror.dirtyRows()
        #expect(rows.map(\.key) == [extKey])
        #expect(rows.first?.updatedAt == 1000)
        #expect(rows.first?.kind == "ext")
        await mirror.recordPushed(rows)
        #expect(await mirror.dirtyRows().isEmpty)
        // Nothing changed: nothing is written again.
        #expect(await mirror.collect(SetupCollection(items: [item(extKey, extData)]), now: 2000) == 0)
    }

    @Test func aVersionBumpIsNotAChange() async {
        let mirror = SetupMirror(url: nil)
        await mirror.collect(
            SetupCollection(items: [item(extKey, extData.merging(["version": .string("1")]) { $1 })]),
            now: 1000
        )
        let again = SetupCollection(items: [item(extKey, extData.merging(["version": .string("2")]) { $1 })])
        #expect(await mirror.collect(again, now: 2000) == 0)
    }

    @Test func removingAHeldItemWritesATombstone() async throws {
        let mirror = SetupMirror(url: nil)
        await mirror.collect(SetupCollection(items: [item(extKey, extData)]), now: 1000)
        await mirror.recordPushed(mirror.dirtyRows())
        let written = await mirror.collect(SetupCollection(items: []), now: 3000)
        #expect(written == 1)
        let row = try #require(await mirror.dirtyRows().first)
        #expect(row.deleted)
        #expect(row.updatedAt == 3000)
    }

    /// Applying a tombstone marks the row done and no longer held (it used to crash with a Swift exclusivity
    /// conflict on every sync that removed something).
    @Test func recordingARemovalMarksItDone() async throws {
        let mirror = SetupMirror(url: nil)
        await mirror.collect(SetupCollection(items: [item(extKey, extData)]), now: 1000)
        await mirror.recordRemoved(key: extKey)
        let entry = try #require(await mirror.entries[extKey])
        #expect(entry.held == false)
        #expect(entry.status == .done)
        #expect(entry.appliedAt == entry.row.updatedAt)
        await mirror.recordRemoved(key: "missing")
    }

    @Test func anItemThisDeviceNeverHadIsNeverTombstoned() async {
        let mirror = SetupMirror(url: nil)
        let row = SetupRow(key: extKey, data: extData, updatedAt: 1000)
        await mirror.merge([row], firstSync: false, now: 2000)
        #expect(await mirror.collect(SetupCollection(items: []), now: 3000) == 0)
        #expect(await mirror.dirtyRows().isEmpty)
    }

    @Test func aSourceThatCouldNotBeReadIsNotJudgedRemoved() async {
        let mirror = SetupMirror(url: nil)
        await mirror.collect(SetupCollection(items: [item(extKey, extData)]), now: 1000)
        let blind = SetupCollection(items: [], covers: { _ in false })
        #expect(await mirror.collect(blind, now: 3000) == 0)
    }

    @Test func firstSignInKeepsWhatTheDeviceHasAndPushesItBack() async throws {
        let mirror = SetupMirror(url: nil)
        await mirror.collect(SetupCollection(items: [item(extKey, extData)]), now: 1000)
        await mirror.recordPushed(mirror.dirtyRows())
        let tombstone = SetupRow(key: extKey, data: [:], updatedAt: 1000, deleted: true)
        await mirror.merge([tombstone], firstSync: true, now: 5000)
        let row = try #require(await mirror.dirtyRows().first)
        #expect(!row.deleted)
        #expect(row.updatedAt == 5000)
    }

    @Test func aPulledTombstoneIsPlannedForRemoval() async {
        let mirror = SetupMirror(url: nil)
        await mirror.collect(SetupCollection(items: [item(extKey, extData)]), now: 1000)
        await mirror.merge([SetupRow(key: extKey, updatedAt: 2000, deleted: true)], firstSync: false, now: 3000)
        let pending = await mirror.toPlan()
        #expect(pending.map(\.key) == [extKey])
        #expect(pending.first?.deleted == true)
        // The removal failed, and the device still has it: that is not a reinstall.
        #expect(await mirror.collect(SetupCollection(items: [item(extKey, extData)]), now: 4000) == 0)
    }

    @Test func savesAndLoadsFromAFile() async {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString)/mirror.json")
        let mirror = SetupMirror(url: url)
        await mirror.collect(
            SetupCollection(items: [item(repoKey, ["url": .string("https://example.org/index.json")])]),
            now: 1000
        )
        let loaded = SetupMirror(url: url)
        #expect(await loaded.entries[repoKey]?.row.updatedAt == 1000)
        #expect(await loaded.entries[repoKey]?.dirty == true)
    }

    @Test func overviewCountsAndLines() {
        var entries: [String: SetupMirrorEntry] = [:]
        func add(_ key: String, _ status: SetupStatus, _ reason: String? = nil) {
            var entry = SetupMirrorEntry(row: SetupRow(key: key, data: ["name": .string(key)], updatedAt: 1))
            entry.status = status
            entry.reason = reason
            entries[key] = entry
        }
        add(repoKey, .done)
        add(extKey, .done)
        add("addon:stremio:stremio-secret://s.example.org/00", .needsUser, "secret")
        add("ext:yorin-js:en.bad", .failed, "Download didn't match its checksum")
        add("ext:mihon-apk:eu.example", .unavailable, "platform")
        add("source:1", .later)
        let overview = SetupOverview.build(entries)
        #expect(overview.ready == 2)
        #expect(overview.total == 4)
        #expect(overview.subtitle == "2 of 4 ready · 1 needs you · 1 failed")
        #expect(overview.unavailableLine == "1 Android extension")
        #expect(overview.doneLine == "1 repo, 1 source")
        #expect(overview.needsYou.first?.action == "Add link")
    }

    @Test func skippedRowsLeaveGroupsAndCounts() async {
        var entries: [String: SetupMirrorEntry] = [:]
        func add(_ key: String, _ status: SetupStatus, _ reason: String? = nil) {
            var entry = SetupMirrorEntry(row: SetupRow(key: key, data: ["name": .string(key)], updatedAt: 1))
            entry.status = status
            entry.reason = reason
            entries[key] = entry
        }
        add(repoKey, .done)
        add("server:jellyfin:https://media.example.org|ann", .needsUser, "sign_in")
        add("addon:stremio:https://addon.example.org/manifest.json", .failed, "error sending request")
        add("ext:mihon-apk:eu.example", .unavailable, "platform")
        let skipped: Set<String> = [
            "server:jellyfin:https://media.example.org|ann",
            "addon:stremio:https://addon.example.org/manifest.json",
            "ext:mihon-apk:eu.example",
            repoKey,
        ]
        let overview = SetupOverview.build(entries, skipped: skipped)
        #expect(overview.skipped.count == 3)
        #expect(overview.needsYou.isEmpty && overview.failed.isEmpty && overview.unavailable.isEmpty)
        #expect(overview.newUnavailable == 0)
        #expect(overview.ready == 1 && overview.total == 1)
        #expect(overview.subtitle == "1 of 1 ready")
        // Undone: back in the groups.
        let undone = SetupOverview.build(entries, skipped: [])
        #expect(undone.skipped.isEmpty && undone.total == 3)

        let mirror = SetupMirror(url: nil)
        await mirror.debugFill(Array(entries.values))
        let planned = await mirror.toPlan(
            including: ["addon:stremio:https://addon.example.org/manifest.json"],
            skipping: skipped
        )
        #expect(planned.isEmpty)
    }
}

struct SetupSkipTests {
    private let repo = "repo:mihon-apk:https://repo.example.org/index.min.json"
    private let ext = "ext:mihon-apk:eu.example.one"

    private func rows() -> [SetupRow] {
        [
            SetupRow(key: repo, data: ["name": .string("Repo")], updatedAt: 1),
            SetupRow(key: ext, data: ["repo_url": .string("https://repo.example.org/index.min.json")], updatedAt: 1),
            SetupRow(
                key: "ext:mihon-apk:eu.example.two",
                data: ["repo_url": .string("https://other.example.org/i.json")],
                updatedAt: 1
            ),
        ]
    }

    @Test func aTombstoneForASkippedKeyIsPlannedAndThePruneDropsTheKey() async {
        let mirror = SetupMirror(url: nil)
        await mirror.collect(SetupCollection(items: [.init(key: ext, data: [:])]), now: 1000)
        await mirror.merge([SetupRow(key: ext, updatedAt: 2000, deleted: true)], firstSync: false, now: 3000)
        let planned = await mirror.toPlan(skipping: [ext])
        #expect(planned.map(\.key) == [ext])
        #expect(planned.first?.deleted == true)
        #expect(await mirror.prunedSkips([ext, "gone"]).isEmpty)
    }

    @Test func skippingARepoHidesItsDependentsAndUnskippingReturnsThem() async {
        var entries: [String: SetupMirrorEntry] = [:]
        for row in rows() {
            var entry = SetupMirrorEntry(row: row)
            entry.status = .needsUser
            entry.reason = "sign_in"
            entries[row.key] = entry
        }
        let skipped = SetupOverview.build(entries, skipped: [repo])
        #expect(skipped.needsYou.map(\.key) == ["ext:mihon-apk:eu.example.two"])
        #expect(skipped.skipped.map(\.key) == [repo])
        #expect(SetupOverview.build(entries, skipped: []).needsYou.count == 3)

        let mirror = SetupMirror(url: nil)
        await mirror.debugFill(Array(entries.values))
        #expect(await mirror.toPlan(skipping: [repo]).map(\.key) == ["ext:mihon-apk:eu.example.two"])
        #expect(await mirror.toPlan(skipping: []).count == 3)
        #expect(await mirror.keysWithDependents(repo) == [repo, ext])
        #expect(await mirror.toPlan(skipping: [], only: [repo, ext]).count == 2)
    }

    @Test func theOpdsPresetComesFromTheRow() {
        let url = "https://books.example.org/opds"
        #expect(SetupSkips.opdsPreset(fields: ["preset": "komga"], keyURL: url) == "komga")
        #expect(SetupSkips.opdsPreset(fields: ["preset": "calibreWeb"], keyURL: url) == "calibreWeb")
        #expect(SetupSkips.opdsPreset(fields: [:], keyURL: url) == "other")
        #expect(SetupSkips.opdsPreset(fields: ["preset": "nope"], keyURL: url) == "other")
        #expect(SetupSkips
            .opdsPreset(fields: ["url": "https://standardebooks.org/feeds/opds"], keyURL: url) == "standardEbooks")
    }
}

struct SetupSyncEngineTests {
    private func engine(
        _ device: FakeSetupDevice,
        _ remote: FakeSetupRemote,
        _ mirror: SetupMirror
    ) -> CloudSyncEngine {
        CloudSyncEngine(
            local: FakeLocal(changed: []),
            remote: remote,
            setup: SetupSyncHooks(mirror: mirror, device: device),
            now: { 1_800_000_000_000 }
        )
    }

    @Test func aServerWithoutSetupSyncIsLeftAlone() async throws {
        let mirror = SetupMirror(url: nil)
        let device = FakeSetupDevice(items: [item(extKey, extData)])
        let remote = FakeSetupRemote(ready: false)
        let (state, summary) = try await engine(device, remote, mirror).sync(CloudSyncState())
        #expect(await remote.pushedSetup.isEmpty)
        #expect(summary.setup == nil)
        #expect(!state.setupCaughtUp)
        // The change waits, still to push, for a server that has setup.
        #expect(await mirror.dirtyRows().count == 1)
    }

    @Test func pushesWhatChangedHereAndAppliesWhatArrived() async throws {
        let mirror = SetupMirror(url: nil)
        let device = FakeSetupDevice(items: [item(extKey, extData)])
        let other = SetupRow(
            key: repoKey,
            data: ["url": .string("https://example.org/index.json")],
            updatedAt: 1_700_000_000_000
        )
        let remote = FakeSetupRemote(ready: true, stored: [other])
        let (state, summary) = try await engine(device, remote, mirror).sync(CloudSyncState())
        let pushed = await remote.pushedSetup.flatMap(\.self).map(\.key)
        #expect(pushed == [extKey])
        #expect(summary.setup?.pulled == 1)
        #expect(summary.setup?.installed == 1)
        #expect(summary.setup?.pushed == 1)
        // Pulled from cursor 0, so this device has seen everything.
        #expect(state.setupCaughtUp)
        #expect(await remote.catchUps == 0)
    }

    @Test func anAccountAlreadySyncedCatchesUpWithSetupPull() async throws {
        let mirror = SetupMirror(url: nil)
        let device = FakeSetupDevice()
        let old = SetupRow(
            key: repoKey,
            data: ["url": .string("https://example.org/index.json")],
            updatedAt: 1_700_000_000_000
        )
        let remote = FakeSetupRemote(ready: true)
        await remote.setStored([old])
        // The cursor is past the old rows, as for an account synced before setup sync existed.
        let (state, _) = try await CloudSyncEngine(
            local: FakeLocal(changed: []),
            remote: remote,
            setup: SetupSyncHooks(mirror: mirror, device: device),
            now: { 1_800_000_000_000 }
        ).sync(CloudSyncState(cursor: 3, pushedUntil: 1))
        #expect(await remote.catchUps == 1)
        #expect(state.setupCaughtUp)
        #expect(await mirror.entries[repoKey] != nil)
    }

    @Test func settingOffTouchesNothing() async throws {
        let remote = FakeSetupRemote(ready: true, stored: [SetupRow(key: repoKey, updatedAt: 1)])
        let engine = CloudSyncEngine(local: FakeLocal(changed: []), remote: remote, now: { 1_800_000_000_000 })
        let (state, summary) = try await engine.sync(CloudSyncState(cursor: 1, pushedUntil: 1, setupCaughtUp: true))
        #expect(summary.setup == nil)
        #expect(!state.setupCaughtUp)
        #expect(await remote.pushedSetup.isEmpty)
    }

    @Test func oldSavedStateStillDecodes() throws {
        let data = Data(#"{"cursor":7,"offset":12}"#.utf8)
        let state = try JSONDecoder().decode(CloudSyncState.self, from: data)
        #expect(state.cursor == 7)
        #expect(state.offset == 12)
        #expect(state.pushedUntil == nil)
        #expect(!state.setupCaughtUp)
    }

    @Test func pullPageKeepsMissingSetupApart() throws {
        let without = try CloudPullPage(json: JSONDecoder().decode(
            CloudJSON.self,
            from: Data(#"{"cursor":1,"more":false}"#.utf8)
        ))
        #expect(without.setup == nil)
        let json = #"{"cursor":1,"more":false,"setup":[{"setup_key":"langs","kind":"langs","data":{"codes":["en"]},"updated_at":"2026-12-01T10:00:00.000Z","deleted":false,"rev":3}]}"#
        let with = try CloudPullPage(json: JSONDecoder().decode(CloudJSON.self, from: Data(json.utf8)))
        #expect(with.setup?.map(\.key) == ["langs"])
    }
}

extension FakeSetupRemote {
    func setStored(_ rows: [SetupRow]) {
        stored = rows
    }
}
