import Foundation

/// The generated cover of a novel without one: its title in the book serif on a gradient whose hue comes from the
/// title, the same on every platform (desktop `titleHue` in `poster.ts`).
public enum NovelCoverStyle {
    /// A stable hue (0..359) from a title (FNV-1a over its lowercased, trimmed scalars).
    public static func hue(_ title: String?) -> Int {
        var hash: UInt32 = 0x811C_9DC5
        for scalar in (title ?? "").trimmingCharacters(in: .whitespacesAndNewlines).lowercased().unicodeScalars {
            hash ^= scalar.value
            hash = hash &* 0x0100_0193
        }
        return Int(hash % 360)
    }

    /// The title as set on the cover: single spaces, at most 70 characters.
    public static func title(_ title: String?) -> String {
        let text = (title ?? "").split(whereSeparator: \.isWhitespace).joined(separator: " ")
        guard text.count > 70 else { return text }
        return String(text.prefix(69)).trimmingCharacters(in: .whitespaces) + "…"
    }
}
