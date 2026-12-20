import Foundation

public extension StremioImportRules {
    struct InstalledAddon: Equatable, Sendable {
        public var url: String
        public var manifestId: String

        public init(url: String, manifestId: String) {
            self.url = url
            self.manifestId = manifestId
        }
    }

    struct AddonToAdd: Equatable, Sendable {
        public var url: String
        public var manifestId: String
        public var name: String
        public var secret: Bool
    }

    enum AddonSkip: String, Sendable {
        case malformed, protected, cinemeta, installed, duplicate
    }

    struct SkippedAddon: Equatable, Sendable {
        public var url: String?
        public var manifestId: String?
        public var reason: AddonSkip
    }

    struct AddonPlan: Equatable, Sendable {
        public var add: [AddonToAdd]
        public var skip: [SkippedAddon]
    }

    /// Which add-ons of an `addonCollectionGet` result to add.
    static func addons(collection: [String: Any], installed: [InstalledAddon]) -> AddonPlan {
        var add: [AddonToAdd] = []
        var skip: [SkippedAddon] = []
        for element in collection["addons"] as? [Any] ?? [] {
            let addon = element as? [String: Any]
            let manifest = addon?["manifest"] as? [String: Any]
            let url = Lenient.string(addon?["transportUrl"]).flatMap { $0.isEmpty ? nil : $0 }
            let id = Lenient.string(manifest?["id"]).flatMap { $0.isEmpty ? nil : $0 }
            let flags = addon?["flags"] as? [String: Any]
            guard let addon, let manifest, let url, let id, isHTTP(url) else {
                skip.append(SkippedAddon(url: url, manifestId: id, reason: .malformed))
                continue
            }
            let reason: AddonSkip? = if Lenient.bool(flags?["protected"]) {
                .protected
            } else if id == cinemetaId {
                .cinemeta
            } else if installed.contains(where: { $0.manifestId == id || $0.url == url }) {
                .installed
            } else if add.contains(where: { $0.manifestId == id || $0.url == url }) {
                .duplicate
            } else {
                nil
            }
            if let reason {
                skip.append(SkippedAddon(url: url, manifestId: id, reason: reason))
                continue
            }
            let hints = manifest["behaviorHints"] as? [String: Any]
            let name = Lenient.string(manifest["name"]).flatMap { $0.isEmpty ? nil : $0 }
                ?? Lenient.string(addon["transportName"]) ?? id
            add.append(AddonToAdd(
                url: url, manifestId: id, name: name,
                secret: StremioSecrets.isSecret(manifestURL: url, configurable: Lenient.bool(hints?["configurable"]))
            ))
        }
        return AddonPlan(add: add, skip: skip)
    }

    private static func isHTTP(_ url: String) -> Bool {
        let lower = url.lowercased()
        return lower.hasPrefix("http://") || lower.hasPrefix("https://")
    }
}
