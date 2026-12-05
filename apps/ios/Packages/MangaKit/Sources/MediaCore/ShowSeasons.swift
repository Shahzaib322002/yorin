import Foundation

/// A series page's seasons (Nuvio's season row): the regular seasons in order with Specials (season 0) last.
public enum ShowSeasons {
    /// The distinct seasons of `numbers`, ascending, season 0 last; empty when there is only one, as one season
    /// needs no picker.
    public static func ordered(_ numbers: some Sequence<Double>) -> [Double] {
        let all = Set(numbers.filter { $0 >= 0 })
        guard all.count > 1 else { return [] }
        return all.filter { $0 > 0 }.sorted() + (all.contains(0) ? [0] : [])
    }

    /// How many of `numbers` (one per episode) are in each season.
    public static func episodeCounts(_ numbers: some Sequence<Double>) -> [Double: Int] {
        numbers.reduce(into: [:]) { $0[$1, default: 0] += 1 }
    }
}
