import Foundation

/// Lets an anime episode ask Stremio add-ons for streams. ani.zip maps the AniList entry to Kitsu, MAL and IMDb ids
/// plus TVDB season numbering, which gives the ids anime add-ons use: `kitsu:ID:EP`, `mal:ID:EP` and `tt…:S:E`.
public enum AnimeStremioBridge {
    /// The ids ani.zip's `mappings` give.
    public struct IDs: Sendable, Hashable {
        public var kitsu: Int64?
        public var mal: Int64?
        public var imdb: String?

        public init(kitsu: Int64? = nil, mal: Int64? = nil, imdb: String? = nil) {
            self.kitsu = kitsu
            self.mal = mal
            self.imdb = imdb
        }

        public var isEmpty: Bool {
            kitsu == nil && mal == nil && imdb == nil
        }
    }

    /// The ids in an ani.zip body; nil without `mappings`.
    public static func parse(aniZipJSON data: Data) -> IDs? {
        guard let mappings = StremioJSON.object(data)?["mappings"] as? [String: Any] else { return nil }
        let imdb = StremioJSON.text(mappings, "imdb_id").flatMap { $0.hasPrefix("tt") ? $0 : nil }
        return IDs(
            kitsu: StremioJSON.int64(mappings, "kitsu_id"),
            mal: StremioJSON.int64(mappings, "mal_id"),
            imdb: imdb
        )
    }

    /// The video refs to ask for an entry episode, most specific first. Each series id comes as `series` and
    /// `anime` (add-ons differ); movies use the bare ids as `movie`. The IMDb form needs the TVDB season (> 0) and
    /// episode. Ask each add-on only for the first one it answers (`firstAnswered`).
    public static func videoRefs(
        _ ids: IDs,
        entryEpisode: Int,
        tvdbSeason: Int?,
        tvdbEpisode: Int?,
        movie: Bool
    ) -> [StremioRef] {
        var refs: [StremioRef] = []
        func add(_ type: String, _ id: String) {
            refs.append(StremioRef(type: type, id: id))
            if type == "series" {
                refs.append(StremioRef(type: "anime", id: id))
            }
        }
        if movie {
            if let kitsu = ids.kitsu {
                add("movie", "kitsu:\(kitsu)")
            }
            if let mal = ids.mal {
                add("movie", "mal:\(mal)")
            }
            if let imdb = ids.imdb {
                add("movie", imdb)
            }
            return refs
        }
        if let kitsu = ids.kitsu {
            add("series", "kitsu:\(kitsu):\(entryEpisode)")
        }
        if let mal = ids.mal {
            add("series", "mal:\(mal):\(entryEpisode)")
        }
        if let imdb = ids.imdb, let season = tvdbSeason, season > 0, let episode = tvdbEpisode {
            add("series", "\(imdb):\(season):\(episode)")
        }
        return refs
    }

    /// `videoRefs` with the TVDB numbering from ani.zip's episode mapping.
    public static func videoRefs(_ ids: IDs, entryEpisode: Int, mapper: EpisodeMapper?, movie: Bool) -> [StremioRef] {
        let mapping = mapper?.forEntry(entryEpisode)
        return videoRefs(
            ids,
            entryEpisode: entryEpisode,
            tvdbSeason: mapping?.tvdbSeason,
            tvdbEpisode: mapping?.tvdbEpisode,
            movie: movie
        )
    }

    /// The first ref this add-on answers for `resource` (default `stream`), or nil.
    public static func firstAnswered(
        by addon: StremioAddonRef,
        refs: [StremioRef],
        resource: String = "stream"
    ) -> StremioRef? {
        guard addon.isUsable else { return nil }
        return refs.first { addon.manifest.answers(resource: resource, type: $0.type, id: $0.id) }
    }

    /// Each usable add-on that answers one of `refs`, in position order, with the ref to ask it for.
    public static func requests(
        _ addons: [StremioAddonRef],
        refs: [StremioRef],
        resource: String = "stream"
    ) -> [(addon: StremioAddonRef, ref: StremioRef)] {
        StremioSelection.ordered(addons).compactMap { addon in
            firstAnswered(by: addon, refs: refs, resource: resource).map { (addon: addon, ref: $0) }
        }
    }

    /// Whether any installed add-on would answer; nothing is asked otherwise.
    public static func anyAnswers(
        _ addons: [StremioAddonRef],
        refs: [StremioRef],
        resource: String = "stream"
    ) -> Bool {
        refs.contains { !StremioSelection.answering(addons, resource: resource, type: $0.type, id: $0.id).isEmpty }
    }
}
