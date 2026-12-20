import Foundation

/// When "Extensions on this iPhone updated" is shown: a download replaced an older installed runtime (not the first
/// install), and this version wasn't announced before.
public enum RuntimeUpdateNotice {
    public static func shouldAnnounce(old: Int?, new: Int, lastAnnounced: Int?) -> Bool {
        guard let old, old < new else { return false }
        return (lastAnnounced ?? 0) < new
    }

    public static let title = "Extensions on this iPhone updated"

    public static func message(version: Int) -> String {
        "Version \(version) is installed. Your extensions and CloudStream repositories are kept."
    }
}
