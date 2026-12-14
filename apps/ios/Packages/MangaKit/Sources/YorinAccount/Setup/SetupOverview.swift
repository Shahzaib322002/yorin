import Foundation
import MangaData

/// What the sheet and the Account row show, worked out from the mirror (`docs/setup-sync.md`, "The notice").
public struct SetupOverview: Equatable, Sendable {
    public struct Item: Identifiable, Equatable, Sendable {
        public var key: String
        public var kind: String
        public var name: String
        public var status: SetupStatus
        /// The plan's or the install's reason (`secret`, `sign_in`, `system_installer`, `platform`, or an error text).
        public var reason: String
        /// The row's text fields without secrets (name, url, user, preset...), to prefill a sign-in form.
        public var fields: [String: String] = [:]

        public var id: String {
            key
        }

        public var monogram: String {
            name.first.map { String($0).uppercased() } ?? "?"
        }

        /// The second line under the name.
        public var why: String {
            switch reason {
            case "secret": "Needs its private link on this device"
            case "sign_in": "Sign in to use it here"
            case "system_installer": "Android asks once for each"
            case "platform": "This device can't run it"
            case "unknown": "Made for a newer version of Yorin"
            default: reason.isEmpty ? "Didn't finish" : reason
            }
        }

        /// The button on a Needs you row.
        public var action: String {
            reason == "secret" ? "Add link" : "Sign in"
        }
    }

    /// Items on this device and everything that wants it.
    public var ready = 0
    public var total = 0
    public var needsYou: [Item] = []
    public var failed: [Item] = []
    /// "Not on this device": this device can't run them; the account keeps them for the ones that can.
    public var unavailable: [Item] = []
    public var done: [Item] = []
    /// Rows the user chose not to set up on this device ("Don't set up here"). They are in no other group and in no
    /// count, and the applier leaves them alone. The keys live on this device only.
    public var skipped: [Item] = []
    /// Not on this device and not yet shown once.
    public var newUnavailable = 0
    public var lastChange: Millis?

    public init() {}

    public var isEmpty: Bool {
        total == 0 && unavailable.isEmpty && skipped.isEmpty
    }

    /// "14 of 17 ready · 2 need you".
    public var subtitle: String {
        var parts = ["\(ready) of \(total) ready"]
        if !needsYou.isEmpty {
            parts.append("\(needsYou.count) need\(needsYou.count == 1 ? "s" : "") you")
        }
        if !failed.isEmpty {
            parts.append("\(failed.count) failed")
        }
        return parts.joined(separator: " · ")
    }

    /// "6 Android extensions, 1 server".
    public var unavailableLine: String {
        var android = 0, servers = 0, other = 0
        for item in unavailable {
            if item.key.hasPrefix("ext:mihon-apk:") || item.key.hasPrefix("ext:aniyomi-apk:")
                || item.key.hasPrefix("repo:mihon-apk:") || item.key.hasPrefix("repo:aniyomi-apk:") {
                android += 1
            } else if item.kind == "server" {
                servers += 1
            } else {
                other += 1
            }
        }
        var parts: [String] = []
        if android > 0 {
            parts.append("\(android) Android extension\(android == 1 ? "" : "s")")
        }
        if servers > 0 {
            parts.append("\(servers) server\(servers == 1 ? "" : "s")")
        }
        if other > 0 {
            parts.append("\(other) other item\(other == 1 ? "" : "s")")
        }
        return parts.joined(separator: ", ")
    }

    /// "3 repos, 8 sources, 2 plugins, 1 add-on".
    public var doneLine: String {
        var counts: [String: Int] = [:]
        for item in done {
            counts[Self.noun(item.kind), default: 0] += 1
        }
        let order = ["repo", "source", "plugin", "add-on", "server", "setting"]
        return order.compactMap { noun in
            counts[noun].map { "\($0) \($0 == 1 ? noun : Self.plural(noun))" }
        }.joined(separator: ", ")
    }

    private static func noun(_ kind: String) -> String {
        switch kind {
        case "repo": "repo"
        case "ext", "media": "source"
        case "plugin", "nuvio": "plugin"
        case "addon": "add-on"
        case "server": "server"
        default: "setting"
        }
    }

    private static func plural(_ noun: String) -> String {
        noun + "s"
    }

    /// Builds the overview. Tombstones and rows waiting for their source are not listed. A key in `skipped` that is
    /// Failed, Needs you or Not on this device moves to `skipped` and leaves the groups and the counts.
    public static func build(
        _ entries: [String: SetupMirrorEntry],
        lastChange: Millis? = nil,
        skipped: Set<String> = []
    ) -> SetupOverview {
        var overview = SetupOverview()
        overview.lastChange = lastChange
        // What depends on a skipped repository is skipped with it, out of sight.
        let dependents = SetupSkips.dependents(ofSkipped: skipped, in: entries.values.map(\.row))
        for entry in entries.values.sorted(by: { $0.row.key < $1.row.key }) where !entry.row.deleted {
            let row = entry.row
            let item = Item(
                key: row.key,
                kind: row.kind,
                name: displayName(row),
                status: entry.status,
                reason: entry.reason ?? "",
                fields: row.data.reduce(into: [:]) { fields, pair in
                    if let text = pair.value.string, !SetupSecrets.isSecretKey(pair.key) {
                        fields[pair.key] = text
                    }
                }
            )
            if dependents.contains(row.key), !skipped.contains(row.key), entry.status != .done {
                continue
            }
            if skipped.contains(row.key), entry.status != .done {
                if entry.status == .needsUser || entry.status == .failed || entry.status == .unavailable {
                    overview.skipped.append(item)
                }
                continue
            }
            switch entry.status {
            case .done: overview.done.append(item)
            case .needsUser: overview.needsYou.append(item)
            case .failed: overview.failed.append(item)
            case .unavailable:
                overview.unavailable.append(item)
                if !entry.noticed {
                    overview.newUnavailable += 1
                }
            case .pending, .later: break
            }
        }
        overview.ready = overview.done.count
        overview.total = overview.done.count + overview.needsYou.count + overview.failed.count
        return overview
    }

    static func displayName(_ row: SetupRow) -> String {
        for field in ["name", "title"] {
            if let text = row.data[field]?.string, !text.isEmpty {
                return text
            }
        }
        switch SetupKey.parse(row.key) {
        case let .key(key):
            switch key {
            case let .repo(_, url), let .addon(_, url), let .server(_, url, _):
                return URL(string: url)?.host ?? url
            case let .ext(_, pkg): return pkg
            case let .media(_, id), let .nuvio(_, id), let .plugin(_, id): return id
            case let .source(id): return "Source \(id)"
            case .langs: return "Languages"
            }
        default:
            return row.key
        }
    }
}
