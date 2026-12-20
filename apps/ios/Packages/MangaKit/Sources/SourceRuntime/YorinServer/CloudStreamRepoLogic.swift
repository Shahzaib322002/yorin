import Foundation

/// Which Yorin server a CloudStream repository belongs to, and what an extension row shows. Pure, so the Browse
/// list, the repository page and the server page agree.
public enum CloudStreamRepoLogic {
    /// A server as far as routing needs it.
    public struct Host: Equatable, Sendable {
        public let serverID: Int64
        public let isOnThisIPhone: Bool
        public let isConnected: Bool
        public let repoURLs: [String]

        public init(serverID: Int64, isOnThisIPhone: Bool, isConnected: Bool, repoURLs: [String]) {
            self.serverID = serverID
            self.isOnThisIPhone = isOnThisIPhone
            self.isConnected = isConnected
            self.repoURLs = repoURLs
        }
    }

    /// A link compared without the scheme prefix, case, a trailing slash or a `cloudstreamrepo:` wrapper.
    public static func key(_ url: String) -> String {
        var text = url.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        for prefix in ["cloudstreamrepo://", "cloudstreamrepo:", "https://", "http://"] where text.hasPrefix(prefix) {
            text.removeFirst(prefix.count)
        }
        while text.hasSuffix("/") {
            text.removeLast()
        }
        return text
    }

    /// The server that hosts `url`: one that lists it, a connected one before a paused one, this iPhone first.
    public static func server(hosting url: String, in hosts: [Host]) -> Int64? {
        let wanted = key(url)
        let mine = hosts.filter { $0.repoURLs.contains { key($0) == wanted } }
        let ranked = mine.sorted { lhs, rhs in
            if lhs.isConnected != rhs.isConnected {
                return lhs.isConnected
            }
            if lhs.isOnThisIPhone != rhs.isOnThisIPhone {
                return lhs.isOnThisIPhone
            }
            return false
        }
        return ranked.first?.serverID
    }

    /// What one extension row offers.
    public enum Action: Equatable, Sendable {
        case install
        case update
        case remove
    }

    /// The state of one row: idle, working (installing, updating, removing) or failed with the engine's message.
    public enum Progress: Equatable, Sendable {
        case idle
        case working(Action)
        case failed(String)

        /// "Installing…", "Updating…", "Removing…"; nil when nothing runs.
        public var workingText: String? {
            guard case let .working(action) = self else { return nil }
            switch action {
            case .install: return "Installing…"
            case .update: return "Updating…"
            case .remove: return "Removing…"
            }
        }
    }

    /// Whether the repository offers a newer version than the installed one (numbers compare as numbers).
    public static func hasUpdate(_ ext: YorinServerExtension) -> Bool {
        guard let installed = ext.installedVersion, let latest = ext.version, installed != latest else { return false }
        if let a = Int(installed), let b = Int(latest) {
            return b > a
        }
        return latest.compare(installed, options: .numeric) == .orderedDescending
    }

    /// The buttons a row shows when nothing is running.
    public static func actions(for ext: YorinServerExtension) -> [Action] {
        guard ext.isInstalled else { return [.install] }
        return hasUpdate(ext) ? [.update, .remove] : [.remove]
    }

    /// Updates first, then installed, then the rest, each by name.
    public static func ordered(_ list: [YorinServerExtension]) -> [YorinServerExtension] {
        func rank(_ ext: YorinServerExtension) -> Int {
            hasUpdate(ext) ? 0 : ext.isInstalled ? 1 : 2
        }
        return list.sorted {
            rank($0) != rank($1) ? rank($0) < rank($1)
                : $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending
        }
    }

    /// "Installed · v4", "v4", "Update to v5 · installed v4".
    public static func versionLine(_ ext: YorinServerExtension) -> String {
        if hasUpdate(ext), let installed = ext.installedVersion, let latest = ext.version {
            return "Update to v\(latest) · installed v\(installed)"
        }
        if let installed = ext.installedVersion {
            return "Installed · v\(installed)"
        }
        return ext.version.map { "v\($0)" } ?? ""
    }

    /// What a paused engine says: this iPhone's engine starts with the app, a server may be off.
    public static func stateLine(isOnThisIPhone: Bool, isConnected: Bool, isChecking: Bool) -> String? {
        if isConnected {
            return nil
        }
        if isOnThisIPhone, isChecking {
            return "Starting extensions on this iPhone…"
        }
        return isOnThisIPhone ? "Extensions on this iPhone are paused." : "The server isn't answering."
    }

    /// Items split into the ones with no group and one list per group, groups in first-seen order; within a group
    /// the `isLead` item (the repository row) comes first.
    public static func grouped<T>(
        _ items: [T], group: (T) -> String?, isLead: (T) -> Bool
    ) -> (plain: [T], groups: [(name: String, items: [T])]) {
        var plain: [T] = []
        var names: [String] = []
        var buckets: [String: [T]] = [:]
        for item in items {
            guard let name = group(item) else { plain.append(item); continue }
            if buckets[name] == nil {
                names.append(name)
            }
            buckets[name, default: []].append(item)
        }
        return (plain, names.map { name in
            let list = buckets[name] ?? []
            return (name, list.filter(isLead) + list.filter { !isLead($0) })
        })
    }

    /// The saved form of the repositories each server listed (keys are server IDs as text).
    public static func encodeCache(_ cache: [Int64: [YorinServerRepo]]) -> Data? {
        try? JSONEncoder().encode(Dictionary(uniqueKeysWithValues: cache.map { (String($0.key), $0.value) }))
    }

    public static func decodeCache(_ data: Data) -> [Int64: [YorinServerRepo]] {
        guard let raw = try? JSONDecoder().decode([String: [YorinServerRepo]].self, from: data) else { return [:] }
        return Dictionary(uniqueKeysWithValues: raw.compactMap { key, value in Int64(key).map { ($0, value) } })
    }
}
