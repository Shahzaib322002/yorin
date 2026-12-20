import Foundation

/// A Mihon source's setting, as the host's `preferences` call lists it (its screen, built by the source each time).
public struct LocalSourcePreference: Sendable, Hashable, Identifiable {
    public enum Kind: Sendable, Hashable {
        case toggle(Bool)
        case list(entries: [String], values: [String], value: String?)
        case multiSelect(entries: [String], values: [String], selected: Set<String>)
        case text(String, dialogTitle: String?, dialogMessage: String?)
        case category([LocalSourcePreference])
        /// Only shown (a plain `Preference`).
        case info
    }

    public var key: String
    public var title: String
    public var summary: String?
    public var enabled: Bool
    public var kind: Kind

    public var id: String {
        key.isEmpty ? "\(title)#\(summary ?? "")" : key
    }

    /// The preferences of a `preferences` answer (`{preferences, rejected}`), hidden ones left out.
    static func decode(_ data: Data) throws -> (preferences: [LocalSourcePreference], rejected: [String]) {
        let object = try JSONSerialization.jsonObject(with: data) as? [String: Any] ?? [:]
        let list = (object["preferences"] as? [[String: Any]] ?? []).compactMap(decode)
        return (list, object["rejected"] as? [String] ?? [])
    }

    private static func decode(_ o: [String: Any]) -> LocalSourcePreference? {
        if o["visible"] as? Bool == false { return nil }
        let strings = { (key: String) in o[key] as? [String] ?? [] }
        let kind: Kind
        switch o["type"] as? String {
        case "switch", "checkBox": kind = .toggle(o["value"] as? Bool ?? false)
        case "list": kind = .list(entries: strings("entries"), values: strings("entryValues"), value: o["value"] as? String)
        case "multiSelectList":
            kind = .multiSelect(entries: strings("entries"), values: strings("entryValues"), selected: Set(strings("values")))
        case "editText":
            kind = .text(o["value"] as? String ?? "", dialogTitle: o["dialogTitle"] as? String,
                         dialogMessage: o["dialogMessage"] as? String)
        case "category": kind = .category((o["preferences"] as? [[String: Any]] ?? []).compactMap(decode))
        default: kind = .info
        }
        return LocalSourcePreference(
            key: o["key"] as? String ?? "",
            title: o["title"] as? String ?? "",
            summary: o["summary"] as? String,
            enabled: o["enabled"] as? Bool ?? true,
            kind: kind
        )
    }
}

public extension LocalExtensionSource {
    /// The source's settings screen, as the source builds it now.
    func loadPreferences() async throws -> [LocalSourcePreference] {
        let data = try await host.call("preferences", json: Self.json(["source": info.id]))
        return try LocalSourcePreference.decode(data).preferences
    }

    /// Sets one value (`Bool`, `String` or `[String]`) the way the settings screen would: the source may refuse it.
    /// Returns the screen afterwards, and whether the value was kept.
    func setPreference(key: String, value: any Sendable) async throws -> (preferences: [LocalSourcePreference], accepted: Bool) {
        let data = try await host.call("preferences", json: Self.json(["source": info.id, "set": [key: value]]))
        let answer = try LocalSourcePreference.decode(data)
        return (answer.preferences, !answer.rejected.contains(key))
    }
}
