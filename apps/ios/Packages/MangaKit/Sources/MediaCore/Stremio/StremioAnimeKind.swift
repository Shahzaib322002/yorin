import Foundation

/// Whether a Stremio or add-on title is anime from what the add-on itself says, before any lookup. Signals, in order:
/// the CloudStream extension's types (all anime), the meta id prefix (`kitsu:`, `mal:`, `anilist:`, `anidb:`), the
/// genres (`Anime`).
public enum StremioAnimeKind {
    public static let animeTypes: Set<String> = ["anime", "animemovie", "ova"]
    public static let animeIDPrefixes = ["kitsu:", "mal:", "anilist:", "anidb:"]

    /// `extensionTypes` is the types of the Yorin Server CloudStream extension the title came from, nil when it did
    /// not come from one. An extension that mixes anime with other types decides nothing alone.
    public static func isAnime(id: String, genres: [String], extensionTypes: [String]? = nil) -> Bool {
        if let types = extensionTypes, !types.isEmpty,
           types.allSatisfy({ animeTypes.contains($0.lowercased()) }) {
            return true
        }
        let lowered = id.lowercased()
        if animeIDPrefixes.contains(where: { lowered.hasPrefix($0) }) {
            return true
        }
        return genres.contains { $0.trimmingCharacters(in: .whitespaces).lowercased() == "anime" }
    }
}
