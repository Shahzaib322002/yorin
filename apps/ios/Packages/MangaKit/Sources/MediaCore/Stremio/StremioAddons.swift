import CryptoKit
import Foundation

/// An installed add-on as the rules see it. `manifestURL` is the real manifest URL (a `stremio-secret://`
/// placeholder when the secret is missing; set `needsSetup` then). Lower `position` = asked first.
public struct StremioAddonRef: Sendable, Hashable {
    public var manifestURL: String
    public var manifest: StremioManifest
    public var enabled: Bool
    public var needsSetup: Bool
    public var position: Int

    public init(manifestURL: String, manifest: StremioManifest, enabled: Bool, needsSetup: Bool, position: Int) {
        self.manifestURL = manifestURL
        self.manifest = manifest
        self.enabled = enabled
        self.needsSetup = needsSetup
        self.position = position
    }

    /// `needsSetup` defaults to whether `manifestURL` is a secret placeholder.
    public init(manifestURL: String, manifest: StremioManifest, enabled: Bool = true, position: Int) {
        self.init(
            manifestURL: manifestURL,
            manifest: manifest,
            enabled: enabled,
            needsSetup: StremioSecrets.isPlaceholder(manifestURL),
            position: position
        )
    }

    public var name: String {
        manifest.name
    }

    /// Enabled and not waiting to be set up again.
    public var isUsable: Bool {
        enabled && !needsSetup
    }

    /// One of the bundled defaults (Cinemeta, OpenSubtitles v3).
    public var isBuiltIn: Bool {
        StremioDefaults.isDefault(manifestURL)
    }
}

/// Which add-ons answer a request.
public enum StremioSelection {
    /// Enabled add-ons that don't need setting up, list `resource`, cover `type` (the resource's own types, else
    /// the manifest's; empty = any) and, when id prefixes are given, an id starting with one. In position order.
    public static func answering(
        _ addons: [StremioAddonRef],
        resource: String,
        type: String,
        id: String?
    ) -> [StremioAddonRef] {
        ordered(addons.filter { $0.isUsable && $0.manifest.answers(resource: resource, type: type, id: id) })
    }

    /// The add-on whose meta the show page uses first; callers fall back to the next of `answering` on failure.
    public static func metaAddon(_ addons: [StremioAddonRef], type: String, id: String) -> StremioAddonRef? {
        answering(addons, resource: "meta", type: type, id: id).first
    }

    /// Catalogs that can be Discover rows: no required extra.
    public static func discoverCatalogs(_ addon: StremioAddonRef) -> [StremioCatalog] {
        addon.manifest.catalogs.filter(\.isDiscoverable)
    }

    /// Every usable add-on's catalogs that take a search query, in position order.
    public static func searchCatalogs(_ addons: [StremioAddonRef]) -> [(
        addon: StremioAddonRef,
        catalog: StremioCatalog
    )] {
        ordered(addons.filter { $0.isUsable && $0.manifest.serves(resource: "catalog") }).flatMap { addon in
            addon.manifest.catalogs.filter(\.supportsSearch).map { (addon: addon, catalog: $0) }
        }
    }

    /// Stable sort by position.
    static func ordered(_ addons: [StremioAddonRef]) -> [StremioAddonRef] {
        addons.enumerated().sorted { lhs, rhs in
            lhs.element.position != rhs.element.position
                ? lhs.element.position < rhs.element.position
                : lhs.offset < rhs.offset
        }.map(\.element)
    }
}

/// Configured add-on URLs often carry keys or account tokens. Those URLs live in the Keychain; the database and
/// backups get a placeholder `stremio-secret://<host>/<hash>`.
public enum StremioSecrets {
    public static let scheme = "stremio-secret://"

    /// Whether `manifestURL` carries configuration: a query string, a path segment that looks like a token (24+
    /// URL-safe characters), or any path at all on an add-on that declares itself configurable.
    public static func isSecret(manifestURL: String, configurable: Bool) -> Bool {
        let withoutScheme = manifestURL.range(of: "://").map { String(manifestURL[$0.upperBound...]) } ?? manifestURL
        if withoutScheme.contains("?") {
            return true
        }
        var path = withoutScheme.firstIndex(of: "/").map { String(withoutScheme[withoutScheme.index(after: $0)...]) }
            ?? ""
        if path.hasSuffix("manifest.json") {
            path = String(path.dropLast("manifest.json".count))
        }
        let segments = path.split(separator: "/").map(String.init)
        if segments.contains(where: looksLikeToken) {
            return true
        }
        return !segments.isEmpty && configurable
    }

    private static func looksLikeToken(_ segment: String) -> Bool {
        segment.count >= 24 && segment.unicodeScalars.allSatisfy { scalar in
            scalar.isASCII && (CharacterSet.alphanumerics.contains(scalar) || "_-%=.".unicodeScalars.contains(scalar))
        }
    }

    /// `stremio-secret://<host>/<first 8 bytes of sha256(url) as hex>`, stored in place of `manifestURL`.
    public static func placeholderKey(for manifestURL: String) -> String {
        let digest = SHA256.hash(data: Data(manifestURL.utf8))
        let hex = digest.prefix(8).map { String(format: "%02x", $0) }.joined()
        return scheme + host(manifestURL) + "/" + hex
    }

    public static func isPlaceholder(_ url: String) -> Bool {
        url.hasPrefix(scheme)
    }

    /// The host a placeholder or URL points at, for display.
    public static func host(_ url: String) -> String {
        var rest = Substring(url)
        if let range = rest.range(of: "://") {
            rest = rest[range.upperBound...]
        }
        if let cut = rest.firstIndex(where: { $0 == "/" || $0 == "?" }) {
            rest = rest[..<cut]
        }
        return String(rest)
    }
}
