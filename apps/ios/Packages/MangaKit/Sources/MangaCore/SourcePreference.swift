/// One setting a source offers. Replaces the androidx.preference widgets upstream builds in
/// `setupPreferenceScreen`; the app renders these as a SwiftUI form.
///
/// Keys are the upstream keys, unchanged, so a value in an Android backup could one day be
/// mapped across.
public enum SourcePreference: Sendable, Hashable, Identifiable {
    /// `SwitchPreferenceCompat`.
    case toggle(key: String, title: String, summary: String = "", defaultValue: Bool)
    /// `ListPreference`: pick one value.
    case list(key: String, title: String, entries: [Entry], defaultValue: String)
    /// `MultiSelectListPreference`: pick any number of values.
    case multiSelect(key: String, title: String, summary: String = "", entries: [Entry], defaultValue: Set<String>)
    /// `EditTextPreference`.
    case text(key: String, title: String, summary: String = "", defaultValue: String = "")

    /// A choice in a list: what the user sees, and what is stored.
    public struct Entry: Sendable, Hashable {
        public let title: String
        public let value: String

        public init(_ title: String, value: String) {
            self.title = title
            self.value = value
        }
    }

    public var key: String {
        switch self {
        case let .toggle(key, _, _, _), let .list(key, _, _, _), let .multiSelect(key, _, _, _, _),
             let .text(key, _, _, _): key
        }
    }

    public var title: String {
        switch self {
        case let .toggle(_, title, _, _), let .list(_, title, _, _), let .multiSelect(_, title, _, _, _),
             let .text(_, title, _, _): title
        }
    }

    public var id: String {
        key
    }
}

/// A source with settings. Mirrors `ConfigurableSource`.
public protocol ConfigurableSource: Source {
    /// The settings, in display order.
    var preferenceDefinitions: [SourcePreference] { get }
}
