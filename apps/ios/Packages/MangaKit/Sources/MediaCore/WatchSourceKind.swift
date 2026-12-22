import Foundation

/// What kind of source a "Watching from" choice is, shown as a small badge beside its name.
public enum WatchSourceKind: String, CaseIterable, Sendable {
    /// An Aniyomi extension running on this iPhone.
    case aniyomi
    /// A CloudStream extension (a managed add-on of a Yorin Server).
    case cloudStream
    /// The Stremio add-ons.
    case stremio
    /// A media source extension (script source) installed in Yorin.
    case extensionSource

    public var label: String {
        switch self {
        case .aniyomi: "Aniyomi"
        case .cloudStream: "CloudStream"
        case .stremio: "Stremio"
        case .extensionSource: "Extension"
        }
    }

    /// The kind of a choice by its key (`addons`, `addon:<row key>`, `source:<id>`); `isLocalSource` says whether a
    /// `source:` choice is an Aniyomi extension on this iPhone.
    public static func kind(forChoiceKey key: String, isLocalSource: Bool = false) -> WatchSourceKind? {
        if key == "addons" {
            return .stremio
        }
        if key.hasPrefix("addon:") {
            return .cloudStream
        }
        if key.hasPrefix("source:") {
            return isLocalSource ? .aniyomi : .extensionSource
        }
        return nil
    }

    /// The spoken form: "AnimeUnity, CloudStream".
    public static func spoken(name: String, kind: WatchSourceKind?) -> String {
        kind.map { "\(name), \($0.label)" } ?? name
    }
}
