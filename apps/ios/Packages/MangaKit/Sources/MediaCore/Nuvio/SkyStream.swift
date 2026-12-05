import Foundation

/// SkyStream-format plugins (`docs/CLOUDSTREAM_SKYSTREAM.md`): repositories (`repo.json` with plugin lists of `.sky`
/// files) read into the **Yorin form**, a Nuvio manifest whose providers are `.sky` files, so storage, switches and
/// runs are the Nuvio path. CloudStream repositories, which share the `repo.json` shape, are recognised and refused:
/// their `.cs3` extensions are Android code Yorin can't run. The desktop's `yorin-nuvio/src/skystream.rs` is the
/// reference; the `.sky` reader and the adapter are in MediaRuntime.
public enum SkyStream {
    /// The Yorin form's `format`.
    public static let format = "skystream"
    /// Largest `.sky` file the app downloads, and largest `plugin.js` in it.
    public static let maxSkyBytes = 4 * 1024 * 1024
    /// Plugin lists read from one repository.
    public static let maxLists = 10

    /// What a repository link points at, once read.
    public enum Source: Sendable, Equatable {
        /// A Nuvio `manifest.json`.
        case nuvio
        /// A `repo.json` (SkyStream or CloudStream): its name, description and plugin list URLs (resolved).
        case repository(name: String?, description: String?, lists: [String])
        /// A plugin list (`plugins.json`) on its own: its entries.
        case list(count: Int)
    }

    /// A repository read from a link: its URL, the manifest text to store (the Yorin form for SkyStream) and the
    /// parsed manifest.
    public struct Repository: Sendable {
        public var url: String
        public var text: String
        public var manifest: NuvioManifest
    }

    /// Downloads a URL's body (the app's guarded client, at most `NuvioManifest.maxManifestBytes`); a thrown error's
    /// description is the message shown.
    public typealias Fetch = @Sendable (String) async throws -> Data

    // MARK: Reading

    /// A `cloudstreamrepo://` link.
    public static func isCloudStreamLink(_ link: String) -> Bool {
        link.trimmingCharacters(in: .whitespacesAndNewlines).lowercased().hasPrefix("cloudstreamrepo:")
    }

    /// Reads what the repository URL answered: a SkyStream/CloudStream repository, a plugin list, or (anything else)
    /// a Nuvio manifest.
    public static func classify(url: String, body: Data) -> Source {
        switch read(url: url, body: body) {
        case .nuvio: .nuvio
        case let .repository(name, description, lists): .repository(name: name, description: description, lists: lists)
        case let .list(entries): .list(count: entries.count)
        }
    }

    private enum Read {
        case nuvio
        case repository(String?, String?, [String])
        case list([Any])
    }

    private static func read(url: String, body: Data) -> Read {
        guard let root = try? JSONSerialization.jsonObject(with: body, options: [.fragmentsAllowed]) else {
            return .nuvio
        }
        if let object = root as? [String: Any] {
            guard let lists = object["pluginLists"] as? [Any] else { return .nuvio }
            let base = URL(string: url)
            let resolved = lists.compactMap { $0 as? String }
                .compactMap { link -> String? in
                    let trimmed = link.trimmingCharacters(in: .whitespacesAndNewlines)
                    guard let base else { return trimmed }
                    return URL(string: trimmed, relativeTo: base)?.absoluteURL.absoluteString
                }
                .filter(isHTTP)
                .prefix(maxLists)
            return .repository(text(object, "name"), text(object, "description"), Array(resolved))
        }
        if let list = root as? [Any], list.contains(where: looksLikePluginEntry) {
            return .list(list)
        }
        return .nuvio
    }

    static func isHTTP(_ url: String) -> Bool {
        guard let components = URLComponents(string: url), let scheme = components.scheme?.lowercased(),
              scheme == "http" || scheme == "https", components.host?.isEmpty == false else { return false }
        return true
    }

    private static func urlPathEnds(_ url: String, with suffix: String) -> Bool {
        let path = url.split(whereSeparator: { $0 == "?" || $0 == "#" }).first.map(String.init) ?? url
        return path.lowercased().hasSuffix(suffix)
    }

    private static func isCloudStreamEntry(_ value: Any) -> Bool {
        guard let e = value as? [String: Any] else { return false }
        return e["internalName"] != nil || e["apiVersion"] != nil
            || text(e, "url").map { urlPathEnds($0, with: ".cs3") } == true
    }

    private static func looksLikePluginEntry(_ value: Any) -> Bool {
        guard let e = value as? [String: Any] else { return false }
        return e["packageName"] != nil || isCloudStreamEntry(e)
            || text(e, "url").map { urlPathEnds($0, with: ".sky") } == true
    }

    /// `movie` / `tv` from SkyStream categories (case and `-`, `_`, spaces ignored); nil when the categories name
    /// neither (anime, live TV…). No categories means both.
    public static func types(categories: [String]) -> [NuvioMediaType]? {
        if categories.isEmpty {
            return [.movie, .tv]
        }
        var movie = false
        var tv = false
        for category in categories {
            let key = String(category.filter { $0 != " " && $0 != "-" && $0 != "_" }).lowercased()
            switch key {
            case "movie", "movies", "film":
                movie = true
            case "tvseries", "tv", "series", "tvshow", "tvshows", "show", "asiandrama", "drama", "kdrama", "cartoon",
                 "documentary":
                tv = true
            default:
                break
            }
        }
        let out: [NuvioMediaType] = (movie ? [.movie] : []) + (tv ? [.tv] : [])
        return out.isEmpty ? nil : out
    }

    /// Only `[A-Za-z0-9._-]`, at most 100 characters.
    public static func safeID(_ raw: String) -> String {
        let kept = raw.unicodeScalars.filter { scalar in
            scalar.isASCII && (CharacterSet.alphanumerics.contains(scalar) || "-_.".unicodeScalars.contains(scalar))
        }
        return String(String.UnicodeScalarView(kept.prefix(100)))
    }

    // MARK: The Yorin form

    /// The Yorin form of a SkyStream repository (`docs/CLOUDSTREAM_SKYSTREAM.md`, "Adding a repository"): the
    /// manifest text Yorin stores. `entries` are the plugin lists' entries in order.
    public static func yorinForm(
        repoURL: String,
        name: String?,
        description: String?,
        entries: [Any]
    ) throws -> String {
        var scrapers: [[String: Any]] = []
        var ids: Set<String> = []
        var cloudStream = 0
        var otherMedia = 0
        for item in entries {
            guard let e = item as? [String: Any] else { continue }
            if isCloudStreamEntry(e) {
                cloudStream += 1
                continue
            }
            guard let package = text(e, "packageName"), let url = text(e, "url"), isHTTP(url) else { continue }
            guard let kinds = types(categories: strings(e, "categories")) else {
                otherMedia += 1
                continue
            }
            var base = e
            base["url"] = nil
            let pluginName = text(e, "name") ?? package
            func add(_ id: String, _ name: String, _ injected: [String: Any]) {
                guard !id.isEmpty, !ids.contains(id) else { return }
                ids.insert(id)
                var scraper: [String: Any] = [
                    "id": id,
                    "name": name,
                    "supportedTypes": kinds.map(\.rawValue),
                    "filename": url,
                    "contentLanguage": strings(e, "languages"),
                    "skystream": injected,
                ]
                scraper["description"] = text(e, "description")
                scraper["version"] = text(e, "version")
                let authors = strings(e, "authors")
                if !authors.isEmpty {
                    scraper["author"] = authors.joined(separator: ", ")
                }
                scraper["logo"] = text(e, "iconUrl").flatMap { isHTTP($0) ? $0 : nil }
                scrapers.append(scraper)
            }
            let subs = (e["providers"] as? [Any] ?? []).compactMap { $0 as? [String: Any] }
                .filter { text($0, "id") != nil }
            if subs.isEmpty {
                add(safeID(package), pluginName, base)
                continue
            }
            for sub in subs {
                let subID = text(sub, "id") ?? ""
                var injected = base
                if let subURL = text(sub, "baseUrl") {
                    injected["baseUrl"] = subURL
                } else {
                    injected["providerId"] = subID
                }
                add(safeID("\(package).\(safeID(subID))"), text(sub, "name") ?? subID, injected)
            }
        }
        if scrapers.isEmpty {
            if cloudStream > 0 {
                throw NuvioManifestError.cloudStream
            }
            if otherMedia > 0 {
                throw NuvioManifestError.noMediaPlugins
            }
            throw NuvioManifestError.invalid("the repository lists no plugins")
        }
        var form: [String: Any] = [
            "name": name ?? URLComponents(string: repoURL)?.host ?? "SkyStream repository",
            "format": format,
            "scrapers": scrapers,
        ]
        form["description"] = description
        return jsonText(form) ?? "{}"
    }

    // MARK: Loading

    /// Reads the repository behind `link`, Nuvio or SkyStream, with `fetch`. A CloudStream repository is
    /// `NuvioManifestError.cloudStream`.
    public static func loadRepository(_ link: String, fetch: Fetch) async throws -> Repository {
        if isCloudStreamLink(link) {
            throw NuvioManifestError.cloudStream
        }
        let url = try NuvioManifest.manifestURL(link)
        let body: Data
        do {
            body = try await fetch(url)
        } catch {
            throw NuvioManifestError.fetch(error.localizedDescription)
        }
        return try await readRepository(url: url, body: body, fetch: fetch)
    }

    /// Files tried, in order, in a GitHub repository given by its page (`https://github.com/<owner>/<repo>`).
    public static let repositoryFiles = ["repo.json", "manifest.json", "mega_repo.json"]
    /// Repositories read from one bundle.
    public static let maxBundled = 30

    /// The raw file URLs to try for a GitHub repository page (`github.com/<owner>/<repo>`, optionally
    /// `/tree/<ref>`): `repositoryFiles` on its default branch (`HEAD`) or that ref. Nil for any other link.
    public static func gitHubCandidates(_ link: String) -> [String]? {
        let trimmed = link.trimmingCharacters(in: .whitespacesAndNewlines)
        let withScheme = trimmed.contains("://") ? trimmed : "https://\(trimmed)"
        guard let components = URLComponents(string: withScheme),
              let host = components.host?.lowercased(), host == "github.com" || host == "www.github.com"
        else { return nil }
        let parts = components.path.split(separator: "/", omittingEmptySubsequences: true).map(String.init)
        let ref: String
        switch parts.count {
        case 2: ref = "HEAD"
        case 4... where parts[2] == "tree": ref = parts[3...].joined(separator: "/")
        default: return nil
        }
        let repo = parts[1].hasSuffix(".git") ? String(parts[1].dropLast(4)) : parts[1]
        return repositoryFiles.map { "https://raw.githubusercontent.com/\(parts[0])/\(repo)/\(ref)/\($0)" }
    }

    /// A bundle of repositories: `{"repos": ["<repo.json or manifest.json URL>", …]}` (like SkyStream's
    /// `mega_repo.json`), resolved against `url`; nil for anything else.
    public static func bundledRepositories(url: String, body: Data) -> [String]? {
        guard let object = try? JSONSerialization.jsonObject(with: body) as? [String: Any],
              object["scrapers"] == nil, object["pluginLists"] == nil,
              let repos = object["repos"] as? [Any] else { return nil }
        let base = URL(string: url)
        var seen = Set<String>()
        return repos.compactMap { $0 as? String }
            .compactMap { link -> String? in
                let trimmed = link.trimmingCharacters(in: .whitespacesAndNewlines)
                guard let base else { return trimmed }
                return URL(string: trimmed, relativeTo: base)?.absoluteURL.absoluteString
            }
            .filter { isHTTP($0) && seen.insert($0).inserted }
            .prefix(maxBundled)
            .map { $0 }
    }

    /// Every repository behind what the user pasted: one repository, each repository of a bundle (one that can't be
    /// read is a failure in its place), or the repository file found in a GitHub repository page. Throws when nothing
    /// can be read at all.
    public static func loadRepositories(
        _ link: String,
        fetch: Fetch
    ) async throws -> [(link: String, result: Result<Repository, any Error>)] {
        if isCloudStreamLink(link) {
            throw NuvioManifestError.cloudStream
        }
        let url: String
        let body: Data
        if let candidates = gitHubCandidates(link) {
            var found: (String, Data)?
            for candidate in candidates {
                if let data = try? await fetch(candidate),
                   (try? JSONSerialization.jsonObject(with: data)) != nil {
                    found = (candidate, data)
                    break
                }
            }
            guard let found else {
                throw NuvioManifestError.fetch(
                    "This GitHub repository has no \(repositoryFiles.joined(separator: ", ")) on its main branch. "
                        + "Paste the link to the repository file instead"
                )
            }
            (url, body) = found
        } else {
            url = try NuvioManifest.manifestURL(link)
            do {
                body = try await fetch(url)
            } catch {
                throw NuvioManifestError.fetch(error.localizedDescription)
            }
        }
        guard let bundled = bundledRepositories(url: url, body: body) else {
            return try await [(url, .success(readRepository(url: url, body: body, fetch: fetch)))]
        }
        guard !bundled.isEmpty else { throw NuvioManifestError.invalid("the bundle lists no repositories") }
        var results: [(link: String, result: Result<Repository, any Error>)] = []
        for repo in bundled {
            do {
                try await results.append((repo, .success(loadRepository(repo, fetch: fetch))))
            } catch {
                results.append((repo, .failure(error)))
            }
        }
        if !results.contains(where: { (try? $0.result.get()) != nil }),
           case let .failure(first)? = results.first?.result {
            throw first
        }
        return results
    }

    /// `loadRepository` for a URL already fetched (Update).
    public static func readRepository(url: String, body: Data, fetch: Fetch) async throws -> Repository {
        let name: String?
        let description: String?
        var entries: [Any] = []
        switch read(url: url, body: body) {
        case .nuvio:
            let manifest = try NuvioManifest.parse(body)
            return Repository(url: url, text: String(decoding: body, as: UTF8.self), manifest: manifest)
        case let .list(list):
            name = nil
            description = nil
            entries = list
        case let .repository(repoName, repoDescription, lists):
            name = repoName
            description = repoDescription
            var firstError: String?
            var any = false
            for list in lists {
                do {
                    let data = try await fetch(list)
                    let parsed = try? JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed])
                    if let items = parsed as? [Any] {
                        any = true
                        entries += items
                    } else if firstError == nil {
                        firstError = "\(list) is not a plugin list"
                    }
                } catch {
                    if firstError == nil {
                        firstError = error.localizedDescription
                    }
                }
            }
            if !any {
                if let firstError {
                    throw NuvioManifestError.fetch(firstError)
                }
                throw NuvioManifestError.invalid("the repository lists no plugins")
            }
        }
        let text = try yorinForm(repoURL: url, name: name, description: description, entries: entries)
        return try Repository(url: url, text: text, manifest: NuvioManifest.parse(text))
    }

    // MARK: JSON

    /// Compact JSON text with sorted keys (slashes unescaped).
    static func jsonText(_ object: [String: Any]) -> String? {
        guard JSONSerialization.isValidJSONObject(object),
              let data = try? JSONSerialization.data(
                  withJSONObject: object,
                  options: [.sortedKeys, .withoutEscapingSlashes]
              ) else { return nil }
        return String(decoding: data, as: UTF8.self)
    }

    private static func text(_ obj: [String: Any], _ key: String) -> String? {
        NuvioManifest.text(obj, key)
    }

    private static func strings(_ obj: [String: Any], _ key: String) -> [String] {
        NuvioManifest.strings(obj, key)
    }
}

/// The title a SkyStream provider searches for: the run global `YORIN_TITLE` (`docs/CLOUDSTREAM_SKYSTREAM.md`,
/// "Running"). Only `title` is required.
public struct SkyStreamTitle: Sendable, Hashable, Codable {
    public var title: String
    public var originalTitle: String?
    public var year: Int?
    public var tmdbId: String?
    public var imdbId: String?

    public init(
        title: String,
        originalTitle: String? = nil,
        year: Int? = nil,
        tmdbId: String? = nil,
        imdbId: String? = nil
    ) {
        self.title = title
        self.originalTitle = originalTitle
        self.year = year
        self.tmdbId = tmdbId
        self.imdbId = imdbId
    }

    /// Whether it has a name to search for.
    public var isUsable: Bool {
        !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }
}
