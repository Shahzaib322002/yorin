import Foundation

/// Which Browse modes a CloudStream extension belongs to, from its `tvTypes`. One rule for Browse, Customize Browse,
/// the Sources page and search (`UnifiedSearch.section(forCatalogType:extensionTypes:)`).
public enum CloudStreamModes {
    public struct Serves: Equatable, Sendable {
        public var anime: Bool
        public var moviesTV: Bool
    }

    /// Anime, AnimeMovie and OVA are anime types.
    public static func isAnimeType(_ type: String) -> Bool {
        let lowered = type.lowercased()
        return lowered.contains("anime") || lowered == "ova"
    }

    /// All types anime: Anime only. Some anime, some not: both. Without anime types, or with unknown types (nil or
    /// empty): Movies & TV only, as before.
    public static func serves(extensionTypes: [String]?) -> Serves {
        guard let types = extensionTypes, !types.isEmpty else { return Serves(anime: false, moviesTV: true) }
        let anime = types.contains(where: isAnimeType)
        let other = types.contains { !isAnimeType($0) }
        return Serves(anime: anime, moviesTV: other || !anime)
    }
}
