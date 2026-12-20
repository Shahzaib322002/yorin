import Foundation

/// Explains a repository link that an "Add a repository" field can't use, so adding never fails silently.
public enum RepositoryLinkCheck {
    /// Which field the link was pasted into.
    public enum Field: Sendable {
        /// Manga sources (Aidoku lists, JavaScript extension repositories).
        case manga
        /// Media sources (media.json and Zangetsu repositories).
        case media
        /// Stream plugins (Nuvio and SkyStream repositories).
        case plugins
    }

    public enum Kind: Equatable, Sendable {
        /// Aniyomi anime extensions: Android code, which Yorin doesn't run on iOS.
        case aniyomi
        /// Mihon manga extensions: Android code, run on iOS through a Suwayomi server.
        case mihonManga
        /// Anything else: an error page, a web page, unknown JSON.
        case unusable
    }

    /// What the address alone shows, before anything is fetched: a code-hosting repository named after Aniyomi, or
    /// Mihon's store index `index.pb` (`index_v2`, since Mihon 0.20.1; `contracts/fixtures/sources`, `apk`). Nil when
    /// the link has to be fetched to tell.
    public static func kind(url: String) -> Kind? {
        guard let components = URLComponents(string: url.trimmingCharacters(in: .whitespacesAndNewlines)) else {
            return nil
        }
        let path = components.path.lowercased()
        let parts = path.split(separator: "/")
        // owner/repository[/…]: the repository's name says Aniyomi.
        if parts.count >= 2, parts[1].contains("aniyomi") { return .aniyomi }
        if path.hasSuffix("/index.pb") || path == "index.pb" { return .mihonManga }
        return nil
    }

    /// Why a link couldn't be added, from its address and what it served (nil when nothing could be fetched).
    /// Aniyomi only by its own signs (its name, an anime extension package); other APK repositories are Mihon's.
    public static func kind(url: String, body: Data?) -> Kind {
        if kind(url: url) == .aniyomi { return .aniyomi }
        guard let body else { return kind(url: url) ?? .unusable }
        // A gzip stream is a compressed protobuf store index (index_v2).
        if body.starts(with: [0x1F, 0x8B]) { return .mihonManga }
        let text = String(decoding: body.prefix(1 << 20), as: UTF8.self).lowercased()
        let anime = ["animeextension", "aniyomi", "animiru"].contains { text.contains($0) }
        if let object = try? JSONSerialization.jsonObject(with: body) as? [String: Any] {
            guard isMihonRepository(object) else { return kind(url: url) ?? .unusable }
            return anime ? .aniyomi : .mihonManga
        }
        guard let entries = try? JSONSerialization.jsonObject(with: body) as? [[String: Any]],
              entries.contains(where: { $0["pkg"] is String && $0["apk"] != nil })
        else { return kind(url: url) ?? .unusable }
        return anime ? .aniyomi : .mihonManga
    }

    /// A Mihon `repo.json` (`index_v2`, or `meta` with a signing key) or a store index in JSON.
    public static func isMihonRepository(_ object: [String: Any]) -> Bool {
        if object["index_v2"] != nil { return true }
        if let meta = object["meta"] as? [String: Any], meta["signingKeyFingerprint"] != nil { return true }
        return object["signingKey"] != nil && (object["extensionList"] != nil || object["extensionListUrl"] != nil)
    }

    /// The message shown under the field.
    public static func message(_ kind: Kind, field: Field) -> String {
        switch kind {
        case .aniyomi:
            "This is an Aniyomi anime extension repository. Yorin can't run Aniyomi extensions. "
                + "For anime, add Stremio add-ons or plugins in Sources."
        case .mihonManga:
            "This is a Mihon manga extension repository. Mihon extensions are Android apps: on iOS they run through "
                + "a Suwayomi server. Connect one under Browse › Sources (guide: yorin.app/guides/suwayomi)."
        case .unusable:
            "This link isn't a repository Yorin can use. " + hint(field)
        }
    }

    /// What does work in that field.
    public static func hint(_ field: Field) -> String {
        switch field {
        case .manga: "Paste an Aidoku source list (index.min.json) or a JavaScript extension repository (index.json)."
        case .media: "Paste a media source repository (media.json or a Zangetsu index.json)."
        case .plugins: "Paste a Nuvio manifest.json, a SkyStream repo.json or a bundle of repositories."
        }
    }
}
