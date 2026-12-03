/// A search filter a source offers, with its current state. Mirrors the `Filter` sealed class.
///
/// Upstream sources subclass `Filter.Select`, `Filter.CheckBox` and so on and find their
/// filters again by type. Here each filter is a value and sources find theirs by `name`,
/// which is unique within one source's `filterList()`.
public indirect enum Filter: Sendable, Hashable {
    /// A label with no state.
    case header(String)
    /// A visual divider, optionally labelled.
    case separator(String = "")
    /// Pick one of `options`; `state` is the selected index.
    case select(name: String, options: [String], state: Int = 0)
    case text(name: String, state: String = "")
    case checkBox(name: String, state: Bool = false)
    case triState(name: String, state: TriState = .ignore)
    /// A named group of child filters, usually check boxes or tri-states (genres, tags).
    case group(name: String, filters: [Filter])
    /// Pick a sort key and direction; `nil` means the source's default order.
    case sort(name: String, options: [String], selection: SortSelection? = nil)

    /// Raw values match `Filter.TriState.STATE_*`.
    public enum TriState: Int, Sendable, Hashable, CaseIterable {
        case ignore = 0
        case include = 1
        case exclude = 2
    }

    public struct SortSelection: Sendable, Hashable {
        public var index: Int
        public var ascending: Bool

        public init(index: Int, ascending: Bool) {
            self.index = index
            self.ascending = ascending
        }
    }

    public var name: String {
        switch self {
        case let .header(name), let .separator(name): name
        case let .select(name, _, _), let .text(name, _), let .checkBox(name, _),
             let .triState(name, _), let .group(name, _), let .sort(name, _, _): name
        }
    }
}

public extension [Filter] {
    /// The first top-level filter called `name`.
    func first(named name: String) -> Filter? {
        first { $0.name == name }
    }

    /// Selected index of the `select` filter called `name`, or `nil` if there is none.
    func selectState(_ name: String) -> Int? {
        if case let .select(_, _, state) = first(named: name) {
            return state
        }
        return nil
    }

    /// Text of the `text` filter called `name`, or `nil` if there is none.
    func textState(_ name: String) -> String? {
        if case let .text(_, state) = first(named: name) {
            return state
        }
        return nil
    }

    /// Children of the `group` filter called `name`, or an empty list if there is none.
    func groupFilters(_ name: String) -> [Filter] {
        if case let .group(_, filters) = first(named: name) {
            return filters
        }
        return []
    }

    /// Selection of the `sort` filter called `name`, or `nil` if it has none.
    func sortSelection(_ name: String) -> Filter.SortSelection? {
        if case let .sort(_, _, selection) = first(named: name) {
            return selection
        }
        return nil
    }
}
