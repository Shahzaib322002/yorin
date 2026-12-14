import CryptoKit
import Foundation
import NovelCore

/// What `plugin.json` records about an installed plugin.
public struct InstalledNovelPlugin: Sendable, Hashable, Codable, Identifiable {
    public var pluginID: String
    public var name: String
    public var site: String
    public var lang: String
    public var version: String
    public var repository: String
    public var iconURL: String?
    /// SHA-256 of `plugin.js` as installed; re-checked at launch.
    public var sha256: String
    public var installedAt: Int64

    public var id: Int64 {
        NovelIDs.lnreaderSourceID(pluginID: pluginID)
    }
}

/// The installed plugins: `<AppSupport>/novel-plugins/<sourceId>/{plugin.js,plugin.json}`. Each launch re-hashes
/// `plugin.js` against the hash recorded at install time; a plugin whose file changed is reported, not run.
public struct NovelPluginStore: Sendable {
    public let directory: URL

    public init(directory: URL) {
        self.directory = directory
    }

    /// `Application Support/novel-plugins`.
    public static func defaultDirectory() throws -> URL {
        try FileManager.default
            .url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
            .appendingPathComponent("novel-plugins", isDirectory: true)
    }

    public struct Scan: Sendable {
        /// Plugins whose file matches its recorded hash.
        public var valid: [InstalledNovelPlugin]
        /// Plugins whose `plugin.js` is missing or changed.
        public var corrupt: [InstalledNovelPlugin]
    }

    /// Writes the plugin and its record, replacing an older version.
    @discardableResult
    public func install(_ entry: NovelRepoEntry, script: Data, now: Date = Date()) throws -> InstalledNovelPlugin {
        let record = InstalledNovelPlugin(
            pluginID: entry.pluginID,
            name: entry.name,
            site: entry.site,
            lang: entry.lang,
            version: entry.version,
            repository: entry.repository.absoluteString,
            iconURL: entry.iconURL?.absoluteString,
            sha256: Self.sha256(script),
            installedAt: Int64(now.timeIntervalSince1970 * 1000)
        )
        let folder = folder(for: record.id)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try script.write(to: folder.appendingPathComponent("plugin.js"), options: .atomic)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(record).write(to: folder.appendingPathComponent("plugin.json"), options: .atomic)
        return record
    }

    /// Re-hashes every installed plugin.
    public func scan() -> Scan {
        var scan = Scan(valid: [], corrupt: [])
        let folders = (try? FileManager.default.contentsOfDirectory(
            at: directory,
            includingPropertiesForKeys: nil
        )) ?? []
        for folder in folders.sorted(by: { $0.lastPathComponent < $1.lastPathComponent }) {
            guard let data = try? Data(contentsOf: folder.appendingPathComponent("plugin.json")),
                  let record = try? JSONDecoder().decode(InstalledNovelPlugin.self, from: data)
            else { continue }
            let script = try? Data(contentsOf: folder.appendingPathComponent("plugin.js"))
            if let script, Self.sha256(script) == record.sha256 {
                scan.valid.append(record)
            } else {
                scan.corrupt.append(record)
            }
        }
        return scan
    }

    public func installed() -> [InstalledNovelPlugin] {
        scan().valid
    }

    /// The plugin's script, checked against its recorded hash.
    public func script(for plugin: InstalledNovelPlugin) throws -> String {
        let data = try Data(contentsOf: folder(for: plugin.id).appendingPathComponent("plugin.js"))
        guard Self.sha256(data) == plugin.sha256 else { throw NovelRuntimeError.integrity(pluginID: plugin.pluginID) }
        return String(bytes: data, encoding: .utf8) ?? ""
    }

    public func remove(_ plugin: InstalledNovelPlugin) throws {
        try FileManager.default.removeItem(at: folder(for: plugin.id))
    }

    func folder(for sourceID: Int64) -> URL {
        directory.appendingPathComponent(String(sourceID), isDirectory: true)
    }

    static func sha256(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    /// Entries of `indexes` that are newer than the installed plugin of the same id.
    public static func updates(
        installed: [InstalledNovelPlugin],
        indexes: [NovelRepoIndex]
    ) -> [(installed: InstalledNovelPlugin, available: NovelRepoEntry)] {
        installed.compactMap { plugin in
            let candidates = indexes.flatMap(\.entries)
                .filter { $0.pluginID == plugin.pluginID && $0.isNewer(than: plugin.version) }
            let newest = candidates.max { NovelVersion($0.version) < NovelVersion($1.version) }
            return newest.map { (plugin, $0) }
        }
    }
}
