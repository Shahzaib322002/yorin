//! Anime → Stremio (iOS `AnimeStremioBridge.swift`): ani.zip maps the AniList entry to Kitsu, MAL and IMDb ids plus
//! TVDB season numbering, which gives the ids anime add-ons use: `kitsu:ID:EP`, `mal:ID:EP` and `tt…:S:E`.

use yorin_media_core::episodes::EpisodeMapper;

use crate::{
    addons::{answering, ordered, AddonRef},
    json,
    models::Ref,
};

/// The ids ani.zip's `mappings` give.
#[derive(Debug, Clone, Default, PartialEq, Eq)]
pub struct Ids {
    pub kitsu: Option<i64>,
    pub mal: Option<i64>,
    pub imdb: Option<String>,
}

impl Ids {
    pub fn is_empty(&self) -> bool {
        self.kitsu.is_none() && self.mal.is_none() && self.imdb.is_none()
    }
}

/// The ids in an ani.zip body; `None` without `mappings`.
pub fn parse_anizip(data: &[u8]) -> Option<Ids> {
    let root = json::object(data)?;
    let m = json::child(&root, "mappings")?;
    Some(Ids {
        kitsu: json::int(m, "kitsu_id"),
        mal: json::int(m, "mal_id"),
        imdb: json::text(m, "imdb_id").filter(|s| s.starts_with("tt")),
    })
}

/// The video refs to ask for an entry episode, most specific first. Each series id comes as `series` and `anime`;
/// movies use the bare ids as `movie`. The IMDb form needs the TVDB season (> 0) and episode.
pub fn video_refs(
    ids: &Ids,
    entry_episode: i64,
    tvdb_season: Option<i64>,
    tvdb_episode: Option<i64>,
    movie: bool,
) -> Vec<Ref> {
    let mut refs = vec![];
    let mut add = |kind: &str, id: String| {
        refs.push(Ref::new(kind, &id));
        if kind == "series" {
            refs.push(Ref::new("anime", &id));
        }
    };
    if movie {
        if let Some(k) = ids.kitsu {
            add("movie", format!("kitsu:{k}"));
        }
        if let Some(m) = ids.mal {
            add("movie", format!("mal:{m}"));
        }
        if let Some(i) = &ids.imdb {
            add("movie", i.clone());
        }
        return refs;
    }
    if let Some(k) = ids.kitsu {
        add("series", format!("kitsu:{k}:{entry_episode}"));
    }
    if let Some(m) = ids.mal {
        add("series", format!("mal:{m}:{entry_episode}"));
    }
    if let (Some(i), Some(s), Some(e)) = (&ids.imdb, tvdb_season, tvdb_episode) {
        if s > 0 {
            add("series", format!("{i}:{s}:{e}"));
        }
    }
    refs
}

/// `video_refs` with the TVDB numbering from ani.zip's episode mapping.
pub fn video_refs_mapped(ids: &Ids, entry_episode: i64, mapper: Option<&EpisodeMapper>, movie: bool) -> Vec<Ref> {
    let m = mapper.and_then(|m| m.for_entry(entry_episode));
    video_refs(
        ids,
        entry_episode,
        m.and_then(|m| m.tvdb_season),
        m.and_then(|m| m.tvdb_episode),
        movie,
    )
}

/// The first ref this add-on answers for `resource`.
pub fn first_answered<'a>(addon: &AddonRef, refs: &'a [Ref], resource: &str) -> Option<&'a Ref> {
    if !addon.is_usable() {
        return None;
    }
    refs.iter()
        .find(|r| addon.manifest.answers(resource, &r.kind, Some(&r.id)))
}

/// Each usable add-on that answers one of `refs`, in position order, with the ref to ask it for.
pub fn requests<'a>(addons: &'a [AddonRef], refs: &'a [Ref], resource: &str) -> Vec<(&'a AddonRef, &'a Ref)> {
    ordered(addons)
        .into_iter()
        .filter_map(|a| first_answered(a, refs, resource).map(|r| (a, r)))
        .collect()
}

/// Whether any installed add-on would answer; nothing is asked otherwise.
pub fn any_answers(addons: &[AddonRef], refs: &[Ref], resource: &str) -> bool {
    refs.iter()
        .any(|r| !answering(addons, resource, &r.kind, Some(&r.id)).is_empty())
}
