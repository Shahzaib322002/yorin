import Foundation
import MangaCore

/// The host's filter JSON (contracts/fixtures/extension-host/filters.json) to and from `Filter`.
enum LocalExtensionFilters {
    static func decode(_ data: Data) throws -> [Filter] {
        guard let array = try JSONSerialization.jsonObject(with: data) as? [[String: Any]] else { return [] }
        return array.compactMap(decode)
    }

    private static func decode(_ o: [String: Any]) -> Filter? {
        let name = o["name"] as? String ?? ""
        switch o["type"] as? String {
        case "header": return .header(name)
        case "separator": return .separator(name)
        case "text": return .text(name: name, state: o["state"] as? String ?? "")
        case "checkbox": return .checkBox(name: name, state: o["state"] as? Bool ?? false)
        case "tristate":
            return .triState(name: name, state: Filter.TriState(rawValue: o["state"] as? Int ?? 0) ?? .ignore)
        case "select":
            return .select(name: name, options: o["values"] as? [String] ?? [], state: o["state"] as? Int ?? 0)
        case "sort":
            let state = o["state"] as? [String: Any]
            let selection = (state?["index"] as? Int).map {
                Filter.SortSelection(index: $0, ascending: state?["ascending"] as? Bool ?? false)
            }
            return .sort(name: name, options: o["values"] as? [String] ?? [], selection: selection)
        case "group":
            let children = (o["state"] as? [[String: Any]] ?? []).compactMap(decode)
            return .group(name: name, filters: children)
        default: return nil
        }
    }

    /// The states, by position, as `search` takes them.
    static func encode(_ filters: [Filter]) -> [[String: Any]] {
        filters.map(encode)
    }

    private static func encode(_ filter: Filter) -> [String: Any] {
        switch filter {
        case let .header(name): ["type": "header", "name": name]
        case let .separator(name): ["type": "separator", "name": name]
        case let .text(name, state): ["type": "text", "name": name, "state": state]
        case let .checkBox(name, state): ["type": "checkbox", "name": name, "state": state]
        case let .triState(name, state): ["type": "tristate", "name": name, "state": state.rawValue]
        case let .select(name, options, state): ["type": "select", "name": name, "values": options, "state": state]
        case let .sort(name, options, selection):
            [
                "type": "sort", "name": name, "values": options,
                "state": selection.map { ["index": $0.index, "ascending": $0.ascending] as Any } ?? NSNull(),
            ]
        case let .group(name, filters): ["type": "group", "name": name, "state": encode(filters)]
        }
    }
}
