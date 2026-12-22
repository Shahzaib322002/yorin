import Foundation

/// The rows of the Play sheet ("Where to watch"): the same sources as the "Watching from" menu, each as its own row.
/// The plain Stremio add-ons stay behind the one "Add-ons & plugins" row, so they are not listed here.
public enum PlaySourceRows {
    public struct Choice: Sendable, Hashable {
        public var key: String
        public var name: String
        public var kind: WatchSourceKind?
        public var iconURL: String?

        public init(key: String, name: String, kind: WatchSourceKind?, iconURL: String? = nil) {
            self.key = key
            self.name = name
            self.kind = kind
            self.iconURL = iconURL
        }
    }

    public struct Row: Sendable, Hashable, Identifiable {
        public var choice: Choice
        public var isCurrent: Bool
        public var caption: String

        public var id: String {
            choice.key
        }
    }

    /// The `key` of the plain Stremio add-ons choice (`WatchChoice.addons`).
    public static let addonsKey = "addons"

    /// Every choice but the plain add-ons (and repeats of a key), the current one first, the rest in the menu's order.
    public static func rows(choices: [Choice], current: String?, anime: Bool = true) -> [Row] {
        var seen = Set<String>()
        let kept = choices.filter { $0.key != addonsKey && seen.insert($0.key).inserted }
        let ordered = kept.filter { $0.key == current } + kept.filter { $0.key != current }
        return ordered.map { choice in
            Row(
                choice: choice,
                isCurrent: choice.key == current,
                caption: caption(choice, isCurrent: choice.key == current, anime: anime)
            )
        }
    }

    public static func caption(_ choice: Choice, isCurrent: Bool, anime: Bool) -> String {
        if isCurrent {
            return "Current source"
        }
        if choice.kind == .cloudStream || choice.key.hasPrefix("addon:") {
            return "Found by title"
        }
        return anime ? "Matched through AniList" : "Searches for this title"
    }
}
