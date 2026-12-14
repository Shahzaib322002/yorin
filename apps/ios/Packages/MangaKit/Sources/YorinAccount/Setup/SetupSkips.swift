import Foundation

/// "Don't set up here" (`docs/setup-sync.md`): the rules for which rows a skip covers. Skipping a repository skips
/// what depends on it (its extensions, sources and plugins) too, until the repository is set up again; the keys live
/// on this device only.
public enum SetupSkips {
    /// The address of the repository a `repo:<format>:<url>` key stands for.
    static func repoAddress(_ key: String) -> String? {
        if case let .key(.repo(_, url)) = SetupKey.parse(key) {
            return url
        }
        return nil
    }

    /// The address of the repository a row (`ext`, `media`, `plugin`, `nuvio`) comes from.
    static func parentAddress(_ row: SetupRow) -> String? {
        guard ["ext", "media", "plugin", "nuvio"].contains(row.kind),
              let url = row.data["repo_url"]?.string, !url.isEmpty else { return nil }
        return SetupURL.normalize(url) ?? url
    }

    /// Rows that depend on a skipped repository.
    public static func dependents(ofSkipped skipped: Set<String>, in rows: [SetupRow]) -> Set<String> {
        let repos = Set(skipped.compactMap(repoAddress))
        guard !repos.isEmpty else { return [] }
        return Set(rows.filter { !$0.deleted && parentAddress($0).map(repos.contains) == true }.map(\.key))
    }

    /// The rows that depend on the repository `key` (empty for any other key).
    public static func dependents(of key: String, in rows: [SetupRow]) -> Set<String> {
        dependents(ofSkipped: [key], in: rows)
    }

    /// `skipped` plus what waits on a skipped repository.
    public static func effective(_ skipped: Set<String>, in rows: [SetupRow]) -> Set<String> {
        skipped.union(dependents(ofSkipped: skipped, in: rows))
    }

    /// `skipped` without the keys whose row is deleted or gone.
    public static func pruned(_ skipped: Set<String>, in rows: [SetupRow]) -> Set<String> {
        let alive = Set(rows.filter { !$0.deleted }.map(\.key))
        return skipped.intersection(alive)
    }

    /// Which OPDS preset (`BookServer.Preset` raw value) a server row's sign-in opens: the row's own `preset`, else
    /// Standard Ebooks by its address, else `other` (the address and user filled in), never a guess between
    /// Kavita, Komga and Calibre-Web.
    public static func opdsPreset(fields: [String: String], keyURL: String) -> String {
        let known = ["calibreWeb", "kavita", "komga", "standardEbooks", "other"]
        if let preset = fields["preset"], known.contains(preset) {
            return preset
        }
        let url = (fields["url"].flatMap { $0.isEmpty ? nil : $0 } ?? keyURL).lowercased()
        if URL(string: url)?.host == "standardebooks.org" {
            return "standardEbooks"
        }
        return "other"
    }
}
