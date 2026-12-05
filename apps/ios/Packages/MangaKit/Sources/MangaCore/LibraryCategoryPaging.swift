/// The library's one-category-at-a-time layouts (Settings › Library › Category layout, Tabs or Title only):
/// which categories show, which one is selected, and where a swipe goes. Generic over the category ID so the
/// app's `Int64` IDs (smart categories negative) and tests share it.
public enum LibraryCategoryPaging {
    /// The categories the library shows, in order, without the ones hidden in Settings › Library › Categories.
    /// When every category would be hidden, all of them show, so the library never goes blank.
    public static func visible<ID: Hashable>(_ ids: [ID], hidden: Set<ID>) -> [ID] {
        let shown = ids.filter { !hidden.contains($0) }
        return shown.isEmpty ? ids : shown
    }

    /// The selected category in `current`. A selection that disappeared (hidden, deleted, Default covered by
    /// smart categories) moves to the next category that is still there, else the one before; no selection,
    /// or one never seen, is the first.
    /// - Parameter previous: the categories shown before, where the selection was found.
    public static func selection<ID: Hashable>(_ selected: ID?, previous: [ID] = [], current: [ID]) -> ID? {
        guard !current.isEmpty else { return nil }
        guard let selected else { return current.first }
        if current.contains(selected) { return selected }
        guard let old = previous.firstIndex(of: selected) else { return current.first }
        if let after = previous[(old + 1)...].first(where: current.contains) { return after }
        return previous[..<old].last(where: current.contains) ?? current.first
    }

    /// The category a swipe lands on: `step` +1 is the next one (swipe left), -1 the previous; nil at either end,
    /// as the layouts don't wrap around.
    public static func neighbor<ID: Hashable>(of selected: ID?, in ids: [ID], step: Int) -> ID? {
        guard let current = selection(selected, current: ids), let index = ids.firstIndex(of: current) else {
            return nil
        }
        let target = index + step
        return ids.indices.contains(target) ? ids[target] : nil
    }
}
