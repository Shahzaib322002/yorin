import Foundation

/// A manga source repo in `ShioriExtras.mangaRepos` (field 7): a Yorin JS `index.json` or an Aidoku source list.
/// APK repos never go here (Android writes Mihon's in top-level 106), so Mihon and Aniyomi never see one they can't
/// install. All three fields are always written.
public struct BackupMangaSourceRepo: Equatable, Sendable {
    /// The repo's setup format (`contracts/fixtures/sync/README.md`, "Formats").
    public enum Kind {
        public static let yorinJS = "yorin-js"
        public static let aidoku = "aidoku"
    }

    public var url: String
    public var name = ""
    public var kind: String

    public init(url: String, name: String = "", kind: String) {
        self.url = url
        self.name = name
        self.kind = kind
    }

    init(protobuf data: Data) throws {
        typealias Field = BackupFieldPlan.MangaSourceRepo
        url = ""
        kind = ""
        var reader = Protobuf.Reader(data)
        for (field, value) in try reader.fields() {
            switch field {
            case Field.url: url = value.string
            case Field.name: name = value.string
            case Field.kind: kind = value.string
            default: break
            }
        }
    }

    func protobuf() -> Data {
        typealias Field = BackupFieldPlan.MangaSourceRepo
        var writer = Protobuf.Writer()
        writer.string(Field.url, url, always: true)
        writer.string(Field.name, name, always: true)
        writer.string(Field.kind, kind, always: true)
        return writer.data
    }

    /// The repos of `backup` to add to a device that has `local` (url and kind) and runs the kinds in `runs`, in
    /// backup order, with their URL trimmed. A repo is skipped when its kind isn't run here, its URL is empty, or its
    /// `key` (the normalised URL) matches one already there under any kind, or one added before it: one address is
    /// one repo. Nothing is removed (`contracts/fixtures/backup/manga_repos_cases.json`).
    public static func toRestore(
        _ backup: [BackupMangaSourceRepo],
        local: [(url: String, kind: String)],
        runs: Set<String>,
        key: (String) -> String
    ) -> [BackupMangaSourceRepo] {
        var seen = Set(local.map { key($0.url) })
        var added: [BackupMangaSourceRepo] = []
        for repo in backup where runs.contains(repo.kind) {
            let url = repo.url.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !url.isEmpty, seen.insert(key(url)).inserted else { continue }
            added.append(BackupMangaSourceRepo(url: url, name: repo.name, kind: repo.kind))
        }
        return added
    }
}
