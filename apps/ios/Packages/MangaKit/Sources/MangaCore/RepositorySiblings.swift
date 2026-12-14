import Foundation

/// A repository link often has siblings: a repo that publishes `index.json` for manga extensions usually also
/// publishes `index.min.json` (Aidoku), `media.json` and `plugins.json` beside it. These are the addresses worth
/// probing so one paste can add them all. Pure: the app does the probing.
public enum RepositorySiblings {
    /// One kind of repository to look for, with the addresses to try in order (the first that answers wins).
    public struct Candidate: Equatable, Sendable {
        public let kind: SourceLinkKind
        public let urls: [URL]

        public init(kind: SourceLinkKind, urls: [URL]) {
            self.kind = kind
            self.urls = urls
        }
    }

    /// A `github.com/<owner>/<repo>` page link.
    public struct GitHubRepo: Equatable, Sendable {
        public let owner: String
        public let repo: String
        /// The branch of a `/tree/<branch>` or `/blob/<branch>/…` link; nil for the repository's front page.
        public let branch: String?
        /// The folder (or file) under the branch, without slashes at the ends.
        public let path: String
    }

    /// The index file names of each repository kind, preferred first, in the order kinds are offered.
    public static let indexFiles: [(kind: SourceLinkKind, names: [String])] = [
        (.mangaRepo, ["index.json"]),
        (.aidokuList, ["index.min.json"]),
        (.mediaRepo, ["media.json"]),
        (.novelRepo, ["plugins.json", "plugins.min.json"]),
    ]

    /// The default branch is `HEAD` in a raw link; a branch named `repo` is where many index-only repos keep theirs.
    static let rawBranches = ["HEAD", "repo"]

    /// The kinds whose index file is `name` (case-insensitive).
    public static func kind(ofIndexFile name: String) -> SourceLinkKind? {
        let lower = name.lowercased()
        return indexFiles.first { $0.names.contains(lower) }?.kind
    }

    /// The other kinds' index files in the same folder as `url`, when `url` itself is an index file; empty
    /// otherwise. The kind of `url` is left out, whichever of its names it used.
    public static func siblings(of url: URL) -> [Candidate] {
        guard let kind = kind(ofIndexFile: url.lastPathComponent) else { return [] }
        let folder = url.deletingLastPathComponent()
        return indexFiles.filter { $0.kind != kind }.map { entry in
            Candidate(kind: entry.kind, urls: entry.names.map { folder.appendingPathComponent($0) })
        }
    }

    /// Every kind's index files for a GitHub repository page: on its default branch (`HEAD`) and on a branch named
    /// `repo`, or on the branch and folder the link names. Empty when `url` is not such a page.
    public static func candidates(forGitHubPage url: URL) -> [Candidate] {
        guard let repo = githubRepo(url) else { return [] }
        let bases: [String] = if let branch = repo.branch {
            [rawBase(repo, branch: branch)]
        } else {
            rawBranches.map { rawBase(repo, branch: $0) }
        }
        return indexFiles.map { entry in
            Candidate(kind: entry.kind, urls: bases.flatMap { base in
                entry.names.compactMap { URL(string: base + $0) }
            })
        }
    }

    /// `github.com/<owner>/<repo>[/tree/<branch>[/folder]]` as its parts; nil for other addresses, a file link
    /// (`/blob/…`, see `rawURL(forGitHubBlob:)`) or GitHub's own pages.
    public static func githubRepo(_ url: URL) -> GitHubRepo? {
        guard let host = url.host?.lowercased(), host == "github.com" || host == "www.github.com" else { return nil }
        let parts = url.path.split(separator: "/").map(String.init)
        guard parts.count >= 2, !reservedOwners.contains(parts[0].lowercased()) else { return nil }
        let repo = parts[1].hasSuffix(".git") ? String(parts[1].dropLast(4)) : parts[1]
        guard !repo.isEmpty else { return nil }
        if parts.count == 2 {
            return GitHubRepo(owner: parts[0], repo: repo, branch: nil, path: "")
        }
        guard parts[2] == "tree", parts.count >= 4 else { return nil }
        return GitHubRepo(
            owner: parts[0],
            repo: repo,
            branch: parts[3],
            path: parts.dropFirst(4).joined(separator: "/")
        )
    }

    /// The raw file behind a `github.com/<owner>/<repo>/blob/<branch>/<path>` link, so the file link can be read.
    public static func rawURL(forGitHubBlob url: URL) -> URL? {
        guard let host = url.host?.lowercased(), host == "github.com" || host == "www.github.com" else { return nil }
        let parts = url.path.split(separator: "/").map(String.init)
        guard parts.count >= 5, parts[2] == "blob", !reservedOwners.contains(parts[0].lowercased()) else { return nil }
        return URL(string: "https://raw.githubusercontent.com/\(parts[0])/\(parts[1])/\(parts[3])/"
            + parts.dropFirst(4).joined(separator: "/"))
    }

    private static func rawBase(_ repo: GitHubRepo, branch: String) -> String {
        var base = "https://raw.githubusercontent.com/\(repo.owner)/\(repo.repo)/\(branch)/"
        if !repo.path.isEmpty {
            base += repo.path + "/"
        }
        return base
    }

    private static let reservedOwners: Set<String> = [
        "orgs", "settings", "marketplace", "topics", "sponsors", "features", "about", "login", "pricing", "search",
        "explore", "notifications", "pulls", "issues", "apps",
    ]
}
