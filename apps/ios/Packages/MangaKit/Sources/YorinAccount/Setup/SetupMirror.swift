// swiftlint:disable cyclomatic_complexity function_body_length function_parameter_count type_name
import Foundation
import MangaData

/// What became of one setup row on this device, for the sheet.
public enum SetupStatus: String, Codable, Sendable, Equatable {
    /// Not looked at yet (a new or changed row).
    case pending
    /// Set up, or already here.
    case done
    case needsUser
    case failed
    /// This device can't run it (its format, or a kind it doesn't know).
    case unavailable
    /// A source's choices, waiting until the source is installed.
    case later
}

/// One mirror entry: the last row the account is known to hold (or this device wrote), and what this device did
/// with it.
public struct SetupMirrorEntry: Codable, Sendable, Equatable {
    public var row: SetupRow
    /// The device had the item at the last look: only then does removing it write a tombstone.
    public var held = false
    /// Changed here, still to push.
    public var dirty = false
    /// The row's `updated_at` this device has dealt with (installed, or looked at and listed).
    public var appliedAt: Millis?
    public var status: SetupStatus = .pending
    public var reason: String?
    /// Set once the "not on this device" group has been shown, after which it is folded into a count.
    public var noticed = false

    public init(row: SetupRow) {
        self.row = row
    }
}

extension SetupRow: Codable {
    enum CodingKeys: String, CodingKey { case key, kind, data, updatedAt, deleted }

    public init(from decoder: any Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        try self.init(
            key: values.decode(String.self, forKey: .key),
            kind: values.decode(String.self, forKey: .kind),
            data: values.decode([String: CloudJSON].self, forKey: .data),
            updatedAt: values.decode(Millis.self, forKey: .updatedAt),
            deleted: values.decode(Bool.self, forKey: .deleted)
        )
    }

    public func encode(to encoder: any Encoder) throws {
        var values = encoder.container(keyedBy: CodingKeys.self)
        try values.encode(key, forKey: .key)
        try values.encode(kind, forKey: .kind)
        try values.encode(data, forKey: .data)
        try values.encode(updatedAt, forKey: .updatedAt)
        try values.encode(deleted, forKey: .deleted)
    }
}

/// What a local collection found: the items this device has now, and which keys it looked at completely (a key
/// outside `covers` is never tombstoned: its source couldn't be read this time).
public struct SetupCollection: Sendable {
    public struct Item: Sendable, Equatable {
        public var key: String
        public var data: [String: CloudJSON]

        public init(key: String, data: [String: CloudJSON]) {
            self.key = key
            self.data = data
        }
    }

    public var items: [Item]
    public var covers: @Sendable (String) -> Bool
    /// Keys the device has but has no row to write for (an item it can't describe): never tombstoned either.
    public var present: Set<String>

    public init(items: [Item], present: Set<String> = [], covers: @escaping @Sendable (String) -> Bool = { _ in
        true
    }) {
        self.items = items
        self.present = present
        self.covers = covers
    }
}

/// This device's copy of the account's setup rows (`contracts/fixtures/sync/README.md`, "Setup"), saved as one JSON
/// file, plus the bookkeeping the sheet shows.
///
/// Changes made on the device are found by comparing what it has now with the mirror when a sync runs, not by
/// hooking every add and remove: the install, uninstall and settings paths of seven stores stay untouched, and a
/// change made while the app was killed is never missed. A row is written only when its material fields differ
/// (`SetupMaterial`), so a version bump or a renamed repo doesn't ping-pong between devices.
public actor SetupMirror {
    public struct Snapshot: Codable, Sendable, Equatable {
        public var entries: [String: SetupMirrorEntry] = [:]
        /// When the last sync that touched setup finished, and how many rows it set up.
        public var lastChange: Millis?
        public init() {}
    }

    private let url: URL?
    private(set) var snapshot = Snapshot()

    public init(url: URL?) {
        self.url = url
        if let url, let data = try? Data(contentsOf: url),
           let saved = try? JSONDecoder().decode(Snapshot.self, from: data) {
            snapshot = saved
        }
    }

    public var entries: [String: SetupMirrorEntry] {
        snapshot.entries
    }

    /// When a sync last set something up on this device.
    public var lastChange: Millis? {
        snapshot.lastChange
    }

    public func forget() {
        snapshot = Snapshot()
        if let url {
            try? FileManager.default.removeItem(at: url)
        }
    }

    private func save() {
        guard let url else { return }
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? JSONEncoder().encode(snapshot).write(to: url, options: .atomic)
    }

    // MARK: Pull

    /// Merges pulled rows by the contract's rule. Returns how many rows changed here.
    @discardableResult
    public func merge(_ rows: [SetupRow], firstSync: Bool, now: Millis) -> Int {
        var changed = 0
        for incoming in rows {
            let local = snapshot.entries[incoming.key]
            switch SetupMerge.resolve(local: local?.row, incoming: incoming, firstSync: firstSync) {
            case .takeIncoming:
                var entry = local ?? SetupMirrorEntry(row: incoming)
                entry.row = incoming
                entry.dirty = false
                entry.appliedAt = nil
                entry.status = .pending
                entry.reason = nil
                snapshot.entries[incoming.key] = entry
                changed += 1
            case .keepAndRestamp:
                snapshot.entries[incoming.key]?.row.updatedAt = now
                snapshot.entries[incoming.key]?.dirty = true
            case .keepLocal:
                break
            }
        }
        save()
        return changed
    }

    // MARK: Collect

    /// Compares the device with the mirror and stamps what changed (`now` is on the server's clock). Returns how many
    /// rows it wrote.
    @discardableResult
    public func collect(_ collection: SetupCollection, now: Millis) -> Int {
        var written = 0
        var seen = Set<String>()
        for item in collection.items {
            seen.insert(item.key)
            guard var entry = snapshot.entries[item.key] else {
                var entry = SetupMirrorEntry(row: SetupRow(key: item.key, data: item.data, updatedAt: now))
                entry.held = true
                entry.dirty = true
                entry.appliedAt = now
                entry.status = .done
                snapshot.entries[item.key] = entry
                written += 1
                continue
            }
            entry.held = true
            if entry.row.deleted {
                // A tombstone still waiting to be applied here is not a reinstall; anything else is.
                guard entry.appliedAt == entry.row.updatedAt else {
                    snapshot.entries[item.key] = entry
                    continue
                }
                entry.row = SetupRow(key: item.key, data: item.data, updatedAt: now)
                entry.dirty = true
                entry.appliedAt = now
                entry.status = .done
                written += 1
            } else if entry.appliedAt == entry.row.updatedAt,
                      SetupMaterial.differs(kind: entry.row.kind, entry.row.data, item.data) {
                // Unknown fields travel on; the device's fields overwrite theirs.
                entry.row.data.merge(item.data) { _, new in new }
                entry.row.updatedAt = now
                entry.dirty = true
                entry.appliedAt = now
                written += 1
            } else if entry.appliedAt == entry.row.updatedAt, entry.status != .done {
                entry.status = .done
                entry.reason = nil
            }
            snapshot.entries[item.key] = entry
        }
        for (key, var entry) in snapshot.entries where !seen.contains(key) {
            guard entry.held, !entry.row.deleted, !collection.present.contains(key),
                  collection.covers(key) else { continue }
            // Held and gone: the user removed it here.
            entry.row = SetupRow(key: key, kind: entry.row.kind, data: [:], updatedAt: now, deleted: true)
            entry.held = false
            entry.dirty = true
            entry.appliedAt = now
            entry.status = .done
            snapshot.entries[key] = entry
            written += 1
        }
        save()
        return written
    }

    // MARK: Push

    public func dirtyRows() -> [SetupRow] {
        snapshot.entries.values.filter(\.dirty).map(\.row).sorted { $0.updatedAt < $1.updatedAt }
    }

    /// Marks rows pushed, unless they changed again meanwhile.
    public func recordPushed(_ rows: [SetupRow]) {
        for row in rows where snapshot.entries[row.key]?.row.updatedAt == row.updatedAt {
            snapshot.entries[row.key]?.dirty = false
        }
        save()
    }

    // MARK: Apply

    /// The rows the plan looks at: new or changed ones, and the ones still waiting on the user or a source.
    /// Keys in `skipping` (the user's "Don't set up here"), and what depends on a skipped repository, are never
    /// planned, even when listed in `keys`; a tombstone is, so a removal made elsewhere still lands. `only` limits
    /// the plan to those keys.
    public func toPlan(
        including keys: Set<String> = [],
        skipping: Set<String> = [],
        only: Set<String>? = nil
    ) -> [SetupRow] {
        let hidden = SetupSkips.effective(skipping, in: snapshot.entries.values.map(\.row))
        return snapshot.entries.values.filter {
            $0.row.deleted || !hidden.contains($0.row.key)
        }.filter {
            only?.contains($0.row.key) ?? true
        }.filter {
            $0.appliedAt != $0.row.updatedAt || $0.status == .later || $0.status == .needsUser || keys
                .contains($0.row.key)
        }.map(\.row)
    }

    /// `skipped` without the keys whose row is deleted or gone.
    public func prunedSkips(_ skipped: Set<String>) -> Set<String> {
        SetupSkips.pruned(skipped, in: snapshot.entries.values.map(\.row))
    }

    /// `key` and, when it is a repository, the rows that depend on it.
    public func keysWithDependents(_ key: String) -> Set<String> {
        SetupSkips.dependents(of: key, in: snapshot.entries.values.map(\.row)).union([key])
    }

    public func record(key: String, status: SetupStatus, reason: String? = nil, applied: Bool = true) {
        guard var entry = snapshot.entries[key] else { return }
        entry.status = status
        entry.reason = reason
        if applied {
            entry.appliedAt = entry.row.updatedAt
        }
        snapshot.entries[key] = entry
    }

    /// A row's tombstone applied here: the device no longer holds it.
    public func recordRemoved(key: String) {
        // One read, then one write: `entries[key]?.x = entries[key]?.y` reads `snapshot` while it is being
        // modified, which Swift stops with an exclusivity crash.
        guard var entry = snapshot.entries[key] else { return }
        entry.held = false
        entry.status = .done
        entry.appliedAt = entry.row.updatedAt
        snapshot.entries[key] = entry
    }

    public func markNoticed() {
        for (key, entry) in snapshot.entries where entry.status == .unavailable && !entry.noticed {
            snapshot.entries[key]?.noticed = true
        }
        save()
    }

    public func setLastChange(_ time: Millis?) {
        snapshot.lastChange = time
        save()
    }

    #if DEBUG
        /// Replaces the mirror with `entries` (the debug seed's sample setup).
        public func debugFill(_ entries: [SetupMirrorEntry]) {
            snapshot.entries = Dictionary(entries.map { ($0.row.key, $0) }, uniquingKeysWith: { first, _ in first })
            snapshot.lastChange = Date().millis - 120_000
        }
    #endif

    public func commit() {
        save()
    }
}

/// The fields of a row's `data` that count as a change made on this device. Everything else (a version, a display
/// name, a language) follows whoever wrote the row, so devices on different index versions don't keep re-writing it.
public enum SetupMaterial {
    public static func fields(kind: String) -> [String] {
        switch kind {
        case "repo": ["url", "kind", "signing_key"]
        case "ext", "plugin": ["repo_url"]
        case "media": ["repo_url", "key", "settings"]
        case "nuvio": ["repo_url", "id", "enabled"]
        case "addon": ["transport_url", "enabled", "needs_secret"]
        case "server": ["url", "user"]
        case "source": ["pinned", "hidden", "settings"]
        case "langs": ["codes"]
        default: []
        }
    }

    public static func differs(kind: String, _ old: [String: CloudJSON], _ new: [String: CloudJSON]) -> Bool {
        fields(kind: kind).contains { normalized(old[$0]) != normalized(new[$0]) }
    }

    /// Missing, null and "empty" compare equal: a writer that leaves out `settings` and one that sends `{}` agree.
    private static func normalized(_ value: CloudJSON?) -> CloudJSON? {
        switch value {
        case nil, .some(.null): nil
        case let .some(.object(object)) where object.isEmpty: nil
        case let .some(.array(array)) where array.isEmpty: nil
        case let .some(.string(string)) where string.isEmpty: nil
        case let .some(.bool(flag)) where flag == false: nil
        default: value
        }
    }
}

/// Which settings never leave the device (`README`, "Setup › Secrets never appear").
public enum SetupSecrets {
    static let words = ["password", "passwd", "token", "secret", "apikey", "api_key", "cookie", "session"]

    /// For formats that don't mark secrets: any key that contains one of the contract's words.
    public static func isSecretKey(_ key: String) -> Bool {
        let lowered = key.lowercased()
        return words.contains { lowered.contains($0) }
    }

    /// `settings` without the secret ones.
    public static func filter(_ settings: [String: CloudJSON]) -> [String: CloudJSON] {
        settings.filter { !isSecretKey($0.key) }
    }
}
