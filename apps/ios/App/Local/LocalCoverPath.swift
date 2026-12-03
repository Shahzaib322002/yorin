import Foundation

/// Where a local manga's cover is, stored relative to the local source's folder. iOS moves the
/// app's container on reinstall (and restores from backups land in a new one), so an absolute
/// `file:` URL saved earlier points at a folder that no longer exists; a reference relative to
/// `Documents/local` keeps working. Absolute paths stored by older builds (or by J2K on
/// Android, `…/Tachiyomi/local/<manga>/cover.jpg`) are moved onto the current folder when read.
enum LocalCoverPath {
    /// The stored form: `local://` and the path under the local folder, percent-encoded.
    static let scheme = "local://"

    /// The reference to store for a file inside `root`, or nil when it lies outside.
    static func reference(for file: URL, root: URL = LocalSource.defaultRoot) -> String? {
        let base = root.standardizedFileURL.resolvingSymlinksInPath().pathComponents
        let parts = file.standardizedFileURL.resolvingSymlinksInPath().pathComponents
        guard parts.count > base.count, Array(parts.prefix(base.count)) == base else { return nil }
        return encode(parts.dropFirst(base.count).joined(separator: "/"))
    }

    /// The file a stored cover string points at today: a `local://` reference, or an absolute
    /// path into a `local` folder from an old container. Nil for anything else (web covers).
    static func fileURL(for stored: String, root: URL = LocalSource.defaultRoot) -> URL? {
        if stored.hasPrefix(scheme) {
            let relative = String(stored.dropFirst(scheme.count))
            return root.appendingPathComponent(relative.removingPercentEncoding ?? relative)
        }
        guard let relative = relativePath(ofAbsolute: stored) else { return nil }
        return root.appendingPathComponent(relative)
    }

    /// The stored string, as a URL string to load: references and stale absolute paths are
    /// rebased onto the current local folder; anything else is returned unchanged.
    static func resolve(_ stored: String, root: URL = LocalSource.defaultRoot) -> String {
        fileURL(for: stored, root: root)?.absoluteString ?? stored
    }

    /// The new form of an older absolute path, so it can be written back; nil when the string
    /// needs no migration.
    static func migrated(_ stored: String) -> String? {
        relativePath(ofAbsolute: stored).map(encode)
    }

    /// The part after the `local` folder of an absolute `file:` URL or path: after
    /// `Documents/local/` when present, else after the first `local` folder.
    private static func relativePath(ofAbsolute stored: String) -> String? {
        let path: String
        if stored.hasPrefix("file:") {
            guard let url = URL(string: stored) else { return nil }
            path = url.path
        } else if stored.hasPrefix("/") {
            path = stored
        } else {
            return nil
        }
        let parts = path.split(separator: "/").map(String.init)
        let documents = parts.indices.dropLast().first { parts[$0] == "Documents" && parts[$0 + 1] == "local" }
        guard let local = documents.map({ $0 + 1 }) ?? parts.firstIndex(of: "local"),
              local + 1 < parts.count else { return nil }
        return parts[(local + 1)...].joined(separator: "/")
    }

    private static func encode(_ relative: String) -> String {
        scheme + (relative.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? relative)
    }
}
