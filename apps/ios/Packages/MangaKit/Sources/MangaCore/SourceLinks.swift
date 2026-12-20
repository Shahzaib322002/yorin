import Foundation

/// What a link pasted into the Sources page is. The raw values are the names the shared fixtures
/// (`contracts/fixtures/sources/detect-cases.json`) use, so every app answers the same.
public enum SourceLinkKind: String, Sendable, Equatable, CaseIterable {
    /// A JavaScript extension repository: `index.json`, an array of packages (`pkg`, `file`, `sha256`).
    case mangaRepo
    /// An Aidoku source list: `{"sources": [{"downloadURL": …}]}` (`index.min.json`).
    case aidokuList
    /// A media source repository: `media.json` (entries with `kind: "media"`) or a Zangetsu `{"sources": […]}`.
    case mediaRepo
    /// A novel plugin repository: an LNReader `plugins.json` (entries with `id`, `url`, `site`).
    case novelRepo
    /// A Nuvio provider repository: `manifest.json` with `scrapers`.
    case nuvioRepo
    /// A SkyStream or CloudStream repository (`repo.json` with `pluginLists`), or one of its plugin lists.
    case skystreamRepo
    /// A Stremio-compatible add-on manifest.
    case stremioAddon
    /// A Jellyfin or Emby server.
    case jellyfinServer
    /// An OPDS book catalogue.
    case opdsServer
    /// A Suwayomi server.
    case suwayomiServer
    /// A repository Yorin cannot run (Aniyomi or Mihon extensions).
    case unsupported
    case unknown

    /// Kinds that are a repository of installable sources.
    public var isRepository: Bool {
        switch self {
        case .mangaRepo, .aidokuList, .mediaRepo, .novelRepo, .nuvioRepo, .skystreamRepo: true
        default: false
        }
    }

    /// Kinds that are a server the user signs in to.
    public var isServer: Bool {
        switch self {
        case .jellyfinServer, .opdsServer, .suwayomiServer: true
        default: false
        }
    }
}

/// `detectLink`: tells what a pasted link is, from the address alone or, when the app fetched it, from what
/// it answered. Pure: no network, so desktop and Android port it as is.
public enum SourceLinks {
    /// - Parameters:
    ///   - url: the pasted text.
    ///   - fetched: the answer's body as text (JSON or XML), when the app fetched the link; nil otherwise.
    ///
    /// The body wins over the address. Without a body the address decides where it can (`manifest.json`,
    /// `index.min.json`, `media.json`, `repo.json`, `plugins.json`, `index.json`, `stremio://`, `/opds`, the usual
    /// server ports) and is otherwise `.unknown`.
    public static func detectLink(_ url: String, fetched: String? = nil) -> SourceLinkKind {
        let text = url.trimmingCharacters(in: .whitespacesAndNewlines)
        let lower = text.lowercased()
        if lower.hasPrefix("stremio://") {
            return .stremioAddon
        }
        if lower.hasPrefix("cloudstreamrepo:") {
            return .skystreamRepo
        }
        guard let components = URLComponents(string: text), let scheme = components.scheme?.lowercased(),
              scheme == "http" || scheme == "https", let host = components.host, host.contains(".") || host == "localhost"
        else { return .unknown }
        if RepositoryLinkCheck.kind(url: text) != nil {
            return .unsupported
        }
        if let body = fetched?.trimmingCharacters(in: .whitespacesAndNewlines), !body.isEmpty,
           let kind = detect(body: body, path: components.path.lowercased()) {
            return kind
        }
        return detect(address: components, host: host.lowercased())
    }

    // MARK: Body

    private static func detect(body: String, path: String) -> SourceLinkKind? {
        if body.hasPrefix("<") {
            let head = body.prefix(4000).lowercased()
            return head.contains("<feed") && (head.contains("opds") || head.contains("atom")) ? .opdsServer : nil
        }
        guard let data = body.data(using: .utf8),
              let root = try? JSONSerialization.jsonObject(with: data) else { return nil }
        if let array = root as? [[String: Any]] {
            return detect(array: array)
        }
        if let object = root as? [String: Any] {
            return detect(object: object)
        }
        return nil
    }

    private static func detect(array: [[String: Any]]) -> SourceLinkKind? {
        if array.contains(where: { $0["pkg"] != nil && $0["apk"] != nil }) {
            return .unsupported
        }
        if array.contains(where: { ($0["kind"] as? String) == "media" }) {
            return .mediaRepo
        }
        if array.contains(where: { $0["pkg"] != nil && $0["file"] != nil }) {
            return .mangaRepo
        }
        if array.contains(where: { $0["internalName"] != nil || $0["packageName"] != nil || $0["apiVersion"] != nil }) {
            return .skystreamRepo
        }
        if array.contains(where: { $0["id"] != nil && $0["url"] != nil && $0["site"] != nil }) {
            return .novelRepo
        }
        return nil
    }

    private static func detect(object: [String: Any]) -> SourceLinkKind? {
        if object["scrapers"] is [Any] {
            return .nuvioRepo
        }
        if RepositoryLinkCheck.isMihonRepository(object) {
            return .unsupported
        }
        if object["pluginLists"] is [Any] {
            return .skystreamRepo
        }
        if let sources = object["sources"] as? [Any] {
            let entries = sources.compactMap { $0 as? [String: Any] }
            if entries.contains(where: { $0["downloadURL"] != nil || $0["downloadUrl"] != nil }) {
                return .aidokuList
            }
            let scripted = entries.contains { entry in
                ["script", "scriptUrl", "scriptURL", "file", "url"].contains { entry[$0] != nil }
            }
            return scripted ? .mediaRepo : .aidokuList
        }
        if object["id"] is String, object["version"] != nil, object["name"] is String,
           object["resources"] is [Any] || object["catalogs"] is [Any] {
            return .stremioAddon
        }
        if let product = object["ProductName"] as? String {
            let name = product.lowercased()
            if name.contains("jellyfin") || name.contains("emby") {
                return .jellyfinServer
            }
        }
        if object["ServerName"] != nil, object["Id"] != nil, object["Version"] != nil {
            return .jellyfinServer
        }
        if object["publications"] != nil || object["navigation"] != nil
            || (object["metadata"] != nil && object["links"] != nil) {
            return .opdsServer
        }
        if let name = object["name"] as? String, name.lowercased().contains("suwayomi") {
            return .suwayomiServer
        }
        return nil
    }

    // MARK: Address

    private static func detect(address components: URLComponents, host: String) -> SourceLinkKind {
        let path = components.path.lowercased()
        let name = path.split(separator: "/").last.map(String.init) ?? ""
        switch name {
        case "manifest.json": return .stremioAddon
        case "index.min.json": return .aidokuList
        case "media.json": return .mediaRepo
        case "repo.json": return .skystreamRepo
        case "plugins.json", "plugins.min.json": return .novelRepo
        case "index.json": return .mangaRepo
        default: break
        }
        if path.hasSuffix(".cs3") || path.hasSuffix(".sky") {
            return .skystreamRepo
        }
        if path.contains("/opds") || host.hasPrefix("opds.") {
            return .opdsServer
        }
        if components.port == 4567 || path.hasSuffix("/api/graphql") || host.contains("suwayomi") {
            return .suwayomiServer
        }
        if components.port == 8096 || components.port == 8920 || host.contains("jellyfin") || host.contains("emby") {
            return .jellyfinServer
        }
        return .unknown
    }
}
