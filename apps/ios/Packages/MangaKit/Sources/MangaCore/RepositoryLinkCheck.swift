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
        /// Aniyomi anime extensions: Android code, which Yorin doesn't run.
        case aniyomi
        /// Mihon manga extensions: Android code, run on iOS through a Suwayomi server.
        case mihonManga
        /// Anything else: an error page, a web page, unknown JSON.
        case unusable
    }

    /// What the address alone shows, before anything is fetched: an Aniyomi repository (an `index.pb` index, or a
    /// code-hosting repository named after Aniyomi). Nil when the link has to be fetched to tell.
    public static func kind(url: String) -> Kind? {
        guard let components = URLComponents(string: url.trimmingCharacters(in: .whitespacesAndNewlines)) else {
            return nil
        }
        let path = components.path.lowercased()
        if path.hasSuffix("/index.pb") || path == "index.pb" { return .aniyomi }
        let parts = path.split(separator: "/")
        // owner/repository[/…]: the repository's name says Aniyomi.
        if parts.count >= 2, parts[1].contains("aniyomi") { return .aniyomi }
        return nil
    }

    /// Why a link couldn't be added, from its address and what it served (nil when nothing could be fetched).
    public static func kind(url: String, body: Data?) -> Kind {
        if let kind = kind(url: url) { return kind }
        guard let body else { return .unusable }
        // A gzip stream is a compressed protobuf index, which only Aniyomi publishes.
        if body.starts(with: [0x1F, 0x8B]) { return .aniyomi }
        guard let entries = try? JSONSerialization.jsonObject(with: body) as? [[String: Any]], !entries.isEmpty
        else { return .unusable }
        let packages = entries.compactMap { entry -> String? in
            guard let pkg = entry["pkg"] as? String, entry["apk"] != nil else { return nil }
            return (pkg + " " + (entry["apk"] as? String ?? "")).lowercased()
        }
        guard !packages.isEmpty else { return .unusable }
        if packages.contains(where: { $0.contains("animeextension") || $0.contains("aniyomi") || $0.contains("animiru") }) {
            return .aniyomi
        }
        if packages.contains(where: { $0.hasPrefix("eu.kanade.tachiyomi.extension") }) { return .mihonManga }
        return .unusable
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
