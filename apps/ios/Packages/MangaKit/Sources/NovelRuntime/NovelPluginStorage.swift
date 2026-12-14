import Foundation

/// The runtime's per-plugin key-value store (`@libs/storage`): JSON strings under string keys.
public protocol NovelPluginStorage: Sendable {
    func get(_ key: String, plugin: String) -> String?
    /// An empty `json` deletes the key.
    func set(_ key: String, json: String, plugin: String)
    func keys(plugin: String) -> [String]
    func clear(plugin: String)
}

/// A dedicated `UserDefaults` suite, one dictionary per plugin (the house pattern for small settings).
public final class UserDefaultsNovelPluginStorage: NovelPluginStorage, @unchecked Sendable {
    private let defaults: UserDefaults
    private let lock = NSLock()

    public init(suiteName: String = "novel.plugin-storage") {
        defaults = UserDefaults(suiteName: suiteName) ?? .standard
    }

    private func name(_ plugin: String) -> String {
        "plugin.\(plugin)"
    }

    public func get(_ key: String, plugin: String) -> String? {
        lock.withLock { (defaults.dictionary(forKey: name(plugin)) as? [String: String])?[key] }
    }

    public func set(_ key: String, json: String, plugin: String) {
        lock.withLock {
            var values = defaults.dictionary(forKey: name(plugin)) as? [String: String] ?? [:]
            values[key] = json.isEmpty ? nil : json
            defaults.set(values, forKey: name(plugin))
        }
    }

    public func keys(plugin: String) -> [String] {
        lock.withLock { ((defaults.dictionary(forKey: name(plugin)) as? [String: String]) ?? [:]).keys.sorted() }
    }

    public func clear(plugin: String) {
        lock.withLock { defaults.removeObject(forKey: name(plugin)) }
    }
}

/// Storage in memory, for tests and previews.
public final class InMemoryNovelPluginStorage: NovelPluginStorage, @unchecked Sendable {
    private let lock = NSLock()
    private var values: [String: [String: String]] = [:]

    public init() {}

    public func get(_ key: String, plugin: String) -> String? {
        lock.withLock { values[plugin]?[key] }
    }

    public func set(_ key: String, json: String, plugin: String) {
        lock.withLock { values[plugin, default: [:]][key] = json.isEmpty ? nil : json }
    }

    public func keys(plugin: String) -> [String] {
        lock.withLock { (values[plugin] ?? [:]).keys.sorted() }
    }

    public func clear(plugin: String) {
        lock.withLock { values[plugin] = nil }
    }
}
