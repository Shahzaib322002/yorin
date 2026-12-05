/// Whether the library's Default tab can hide because smart categories already show everything in it
/// (Settings › Library › Categories, "Hide Default when smart categories cover it"). Purely visual: no title's
/// categories change, and as soon as one title in Default matches no smart category, Default shows again.
public enum DefaultCategoryCoverage {
    /// - Parameters:
    ///   - enabled: the setting.
    ///   - defaultItems: the titles Default would show, after the library's filters and search.
    ///   - smartGroups: each visible smart category's titles, from the same items.
    public static func hidesDefault<ID: Hashable>(
        enabled: Bool,
        defaultItems: [ID],
        smartGroups: [[ID]]
    ) -> Bool {
        guard enabled, !smartGroups.isEmpty else { return false }
        let covered = Set(smartGroups.joined())
        return defaultItems.allSatisfy(covered.contains)
    }
}
