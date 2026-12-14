// swiftlint:disable cyclomatic_complexity function_body_length function_parameter_count type_name
import Foundation
import MangaData

public struct SetupPlatform: Sendable, Equatable {
    public enum OS: String, Sendable { case ios, android, desktop }

    public var os: OS
    /// Android and TV: `private`, `shizuku`, `packageinstaller` or `legacy`; nil counts as the system installer.
    public var installer: String?

    public init(os: OS, installer: String? = nil) {
        self.os = os
        self.installer = installer
    }

    public static let ios = SetupPlatform(os: .ios)

    /// The formats this platform runs (`README`, "Setup › Formats per platform").
    public var formats: Set<String> {
        switch os {
        case .ios, .desktop: ["yorin-js", "aidoku", "shiori", "zangetsu", "lnreader", "nuvio"]
        case .android: ["mihon-apk", "aniyomi-apk", "yorin-js", "shiori", "zangetsu", "lnreader", "nuvio"]
        }
    }
}

/// What this device has: the setup keys of its installed items and the ids of its installed sources.
public struct SetupLocal: Sendable, Equatable {
    public var installed: Set<String>
    public var sources: Set<String>

    public init(installed: Set<String> = [], sources: Set<String> = []) {
        self.installed = installed
        self.sources = sources
    }
}

public struct SetupPlanEntry: Hashable, Sendable {
    public var key: String
    public var reason: String

    public init(key: String, reason: String) {
        self.key = key
        self.reason = reason
    }
}

public struct SetupPlanResult: Equatable, Sendable {
    public var install: [String] = []
    public var update: [String] = []
    public var remove: [String] = []
    public var needsUser: [SetupPlanEntry] = []
    public var unavailable: [SetupPlanEntry] = []
    public var failed: [SetupPlanEntry] = []
    public var later: [String] = []

    public init() {}
}

/// `plan(rows, local, platform)`: pure, the same on every app (`README`, "Setup › Apply plan").
public enum SetupPlan {
    public static let repoFormats: Set<String> = [
        "mihon-apk", "aniyomi-apk", "yorin-js", "aidoku", "shiori", "zangetsu", "lnreader", "nuvio",
    ]
    public static let extFormats: Set<String> = ["mihon-apk", "aniyomi-apk", "yorin-js", "aidoku"]
    public static let servers: Set<String> = ["opds", "jellyfin", "suwayomi"]

    public static func plan(rows: [SetupRow], local: SetupLocal, platform: SetupPlatform) -> SetupPlanResult {
        var out = SetupPlanResult()
        for row in rows {
            place(row, local: local, platform: platform, into: &out)
        }
        out.install.sort(by: codePointOrder)
        out.update.sort(by: codePointOrder)
        out.remove.sort(by: codePointOrder)
        out.later.sort(by: codePointOrder)
        for path in [\SetupPlanResult.needsUser, \.unavailable, \.failed] {
            out[keyPath: path].sort { codePointOrder($0.key, $1.key) }
        }
        return out
    }

    private static func codePointOrder(_ lhs: String, _ rhs: String) -> Bool {
        lhs.utf8.lexicographicallyPrecedes(rhs.utf8)
    }

    private static func place(
        _ row: SetupRow,
        local: SetupLocal,
        platform: SetupPlatform,
        into out: inout SetupPlanResult
    ) {
        let key = row.key
        // 1. Tombstones remove what this device has, and are never shown.
        if row.deleted {
            if local.installed.contains(key) {
                out.remove.append(key)
            }
            return
        }
        // 2. Invalid keys, and rows whose kind isn't the key's first segment.
        let parsed = SetupKey.parse(key)
        let firstSegment = key.split(separator: ":", maxSplits: 1, omittingEmptySubsequences: false).first
            .map(String.init)
        if parsed == .invalid || row.kind != firstSegment {
            out.failed.append(.init(key: key, reason: "invalid"))
            return
        }
        // 3. Unknown kinds, formats and servers.
        guard case let .key(item) = parsed, isKnown(item) else {
            out.unavailable.append(.init(key: key, reason: "unknown"))
            return
        }
        // 4. Formats this platform can't run.
        if let format = runnableFormat(item), !platform.formats.contains(format) {
            out.unavailable.append(.init(key: key, reason: "platform"))
            return
        }
        // 5. Already here: apply the row's state.
        if local.installed.contains(key) {
            out.update.append(key)
            return
        }
        // 6. Required fields.
        if let field = requiredField(item), row.text(field).isEmpty {
            out.failed.append(.init(key: key, reason: "invalid"))
            return
        }
        switch item {
        case .addon where row.data["needs_secret"]?.bool == true:
            out.needsUser.append(.init(key: key, reason: "secret"))
        case let .server(server, _, user):
            if server == "jellyfin" || !user.isEmpty {
                out.needsUser.append(.init(key: key, reason: "sign_in"))
            } else {
                out.install.append(key)
            }
        case let .ext(format, _) where format == "mihon-apk" || format == "aniyomi-apk":
            let installer = platform.installer ?? "packageinstaller"
            let silent = format == "mihon-apk" ? (installer == "private" || installer == "shizuku") : installer == "shizuku"
            if silent {
                out.install.append(key)
            } else {
                out.needsUser.append(.init(key: key, reason: "system_installer"))
            }
        case let .source(id):
            if local.sources.contains(id) {
                out.install.append(key)
            } else {
                out.later.append(key)
            }
        default:
            out.install.append(key)
        }
    }

    private static func isKnown(_ item: SetupKey) -> Bool {
        switch item {
        case let .repo(format, _): repoFormats.contains(format)
        case let .ext(format, _): extFormats.contains(format)
        case let .plugin(format, _): format == "lnreader"
        case let .addon(format, _): format == "stremio"
        case let .server(server, _, _): servers.contains(server)
        default: true
        }
    }

    private static func runnableFormat(_ item: SetupKey) -> String? {
        switch item {
        case let .repo(format, _), let .ext(format, _): format
        default: nil
        }
    }

    private static func requiredField(_ item: SetupKey) -> String? {
        switch item {
        case .ext, .media, .plugin, .nuvio: "repo_url"
        case .addon: "transport_url"
        case .server: "url"
        default: nil
        }
    }
}
