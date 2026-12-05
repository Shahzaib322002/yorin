//! Stremio add-ons for anime (`docs/stremio-anime.md`): AniList/MAL ids → the Kitsu id (Kitsu's own mappings API)
//! and the IMDb id with TVDB numbering (ani.zip), which add-ons answer anime ids (every one that does is asked; there is no switch), and the
//! id each add-on is asked for (the first of [`crate::bridge::video_refs`] its manifest answers).

use std::{sync::atomic::Ordering, time::Duration};

use serde_json::Value;
use yorin_media_core::episodes::EpisodeMapper;

use crate::{
    addons::{ordered, AddonRef},
    bridge::{self, Ids},
    client::{StremioClient, StremioError},
    manifest::Manifest,
    models::Ref,
};

pub const KITSU_MAPPINGS: &str = "https://kitsu.io/api/edge/mappings";
pub const ANIZIP_MAPPINGS: &str = "https://api.ani.zip/mappings";
/// A mapping answer is kept 30 days; "no mapping" only a day, so a new season is picked up soon.
pub const MAPPING_TTL_MS: i64 = 30 * 24 * 60 * 60 * 1000;
pub const MISS_TTL_MS: i64 = 24 * 60 * 60 * 1000;
/// Kitsu is skipped this long after a 429 or 5xx (ani.zip's `kitsu_id` is used meanwhile).
pub const KITSU_PAUSE_MS: i64 = 10 * 60 * 1000;
pub const MAPPING_TIMEOUT: Duration = Duration::from_secs(10);
const JSON_API: &str = "application/vnd.api+json";

/// The site an id belongs to.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Site {
    Anilist,
    Mal,
}

/// Kitsu's mapping lookup for an AniList or MAL anime id, with only the fields used.
pub fn kitsu_mapping_url(site: Site, id: i64) -> String {
    let site = match site {
        Site::Anilist => "anilist%2Fanime",
        Site::Mal => "myanimelist%2Fanime",
    };
    format!(
        "{KITSU_MAPPINGS}?filter%5BexternalSite%5D={site}&filter%5BexternalId%5D={id}&include=item\
         &fields%5Bmappings%5D=externalSite,externalId,item&fields%5Banime%5D=subtype,episodeCount"
    )
}

/// ani.zip's mappings for an AniList or MAL id (the body the episode mapper reads).
pub fn anizip_url(site: Site, id: i64) -> String {
    match site {
        Site::Anilist => format!("{ANIZIP_MAPPINGS}?anilist_id={id}"),
        Site::Mal => format!("{ANIZIP_MAPPINGS}?mal_id={id}"),
    }
}

/// The Kitsu anime a mapping points at.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct KitsuEntry {
    pub id: i64,
    /// `TV`, `movie`, `OVA`, `ONA`, `special`, `music`.
    pub subtype: Option<String>,
    pub episode_count: Option<i64>,
}

impl KitsuEntry {
    pub fn is_movie(&self) -> bool {
        self.subtype.as_deref().is_some_and(|s| s.eq_ignore_ascii_case("movie"))
    }
}

fn int(v: Option<&Value>) -> Option<i64> {
    match v? {
        Value::Number(n) => n.as_i64(),
        Value::String(s) => s.trim().parse().ok(),
        _ => None,
    }
}

/// The anime in a Kitsu mappings body (`data[0].relationships.item.data`, `subtype` and `episodeCount` from
/// `included`); `None` for "no mapping" or anything else.
pub fn parse_kitsu_mapping(data: &[u8]) -> Option<KitsuEntry> {
    let root: Value = serde_json::from_slice(data).ok()?;
    let item = root["data"]
        .as_array()?
        .iter()
        .map(|m| &m["relationships"]["item"]["data"])
        .find(|d| d["type"] == "anime")?;
    let id = int(item.get("id"))?;
    let attributes = root["included"]
        .as_array()
        .and_then(|a| a.iter().find(|i| i["type"] == "anime" && int(i.get("id")) == Some(id)))
        .map(|i| &i["attributes"]);
    Some(KitsuEntry {
        id,
        subtype: attributes.and_then(|a| a["subtype"].as_str()).map(str::to_string),
        episode_count: attributes.and_then(|a| int(a.get("episodeCount"))),
    })
}

/// Whether a mapping body is "no mapping" (cached a day instead of 30).
fn kitsu_miss(data: &[u8]) -> bool {
    parse_kitsu_mapping(data).is_none()
}

fn anizip_miss(data: &[u8]) -> bool {
    serde_json::from_slice::<Value>(data)
        .ok()
        .and_then(|v| v.get("mappings").cloned())
        .is_none_or(|m| m.is_null())
}

/// ani.zip's `mappings.type` is `MOVIE`.
pub fn anizip_is_movie(data: &[u8]) -> bool {
    serde_json::from_slice::<Value>(data)
        .ok()
        .and_then(|v| v["mappings"]["type"].as_str().map(|t| t.eq_ignore_ascii_case("movie")))
        .unwrap_or(false)
}

/// ani.zip's `mappings.themoviedb_id` (a string or a number; digits only).
pub fn anizip_tmdb(data: &[u8]) -> Option<String> {
    let v: Value = serde_json::from_slice(data).ok()?;
    let id = match &v["mappings"]["themoviedb_id"] {
        Value::String(s) => s.trim().to_string(),
        Value::Number(n) => n.to_string(),
        _ => return None,
    };
    (!id.is_empty() && id.chars().all(|c| c.is_ascii_digit())).then_some(id)
}

/// What the library knows about an anime entry.
#[derive(Debug, Clone, Default, PartialEq, Eq)]
pub struct Known {
    pub anilist: Option<i64>,
    pub mal: Option<i64>,
    /// A Kitsu id the source gave; no lookup then.
    pub kitsu: Option<i64>,
    /// The library says it's a movie.
    pub movie: bool,
}

/// The ids for one entry, and ani.zip's episode numbering for the IMDb form.
#[derive(Debug, Clone, Default)]
pub struct AnimeIds {
    pub ids: Ids,
    /// ani.zip's `themoviedb_id` (the TMDB TV show, or the movie), for plugins, which take TMDB ids.
    pub tmdb: Option<String>,
    pub movie: bool,
    pub mapper: Option<EpisodeMapper>,
}

impl AnimeIds {
    /// The candidate refs for an entry episode, most specific first.
    pub fn refs(&self, entry_episode: i64) -> Vec<Ref> {
        bridge::video_refs_mapped(&self.ids, entry_episode, self.mapper.as_ref(), self.movie)
    }
}

/// Combines the answers: Kitsu's mapping over ani.zip's `kitsu_id` (a source's own Kitsu id over both), the
/// entry's MAL id over ani.zip's, IMDb from ani.zip only.
pub fn combine(known: &Known, kitsu: Option<&KitsuEntry>, anizip: Option<&[u8]>) -> AnimeIds {
    let mapper = anizip.and_then(|b| EpisodeMapper::from_anizip(b).ok());
    let az = mapper.as_ref().map(|m| m.ids.clone()).unwrap_or_default();
    AnimeIds {
        ids: Ids {
            kitsu: known.kitsu.or(kitsu.map(|k| k.id)).or(az.kitsu),
            mal: known.mal.or(az.mal),
            imdb: az.imdb,
        },
        tmdb: anizip.and_then(anizip_tmdb),
        movie: known.movie || kitsu.is_some_and(KitsuEntry::is_movie) || anizip.is_some_and(anizip_is_movie),
        mapper,
    }
}

impl StremioClient {
    /// One mapping body: from the cache (30 days, a day for "no mapping"), else the network; a failure falls back to
    /// a stale answer.
    async fn mapping_body(
        &self,
        url: &str,
        accept: Option<&'static str>,
        miss: fn(&[u8]) -> bool,
    ) -> Result<Option<Vec<u8>>, StremioError> {
        self.cached_by(
            url,
            |b| if miss(b) { MISS_TTL_MS } else { MAPPING_TTL_MS },
            MAPPING_TIMEOUT,
            accept,
        )
        .await
    }

    /// Kitsu's mapping for one id; one request at a time, skipped for a while after a 429/5xx.
    async fn kitsu_entry(&self, site: Site, id: i64) -> Option<KitsuEntry> {
        let _turn = self.kitsu_gate.lock().await;
        let url = kitsu_mapping_url(site, id);
        let paused = self.now_ms() < self.kitsu_paused_until.load(Ordering::Relaxed);
        let body = if paused {
            // A cached answer, however old, is still fine; only the network is skipped.
            self.cached_only(&url)
        } else {
            match self.mapping_body(&url, Some(JSON_API), kitsu_miss).await {
                Ok(b) => b,
                Err(StremioError::Http(s)) if s == 429 || s >= 500 => {
                    self.kitsu_paused_until
                        .store(self.now_ms() + KITSU_PAUSE_MS, Ordering::Relaxed);
                    None
                }
                Err(_) => None,
            }
        };
        body.as_deref().and_then(parse_kitsu_mapping)
    }

    /// The anime ids for an entry (`docs/stremio-anime.md` › Mapping). Never fails: missing answers just leave ids out.
    pub async fn anime_ids(&self, known: &Known) -> AnimeIds {
        let anizip_url = known
            .anilist
            .map(|i| anizip_url(Site::Anilist, i))
            .or_else(|| known.mal.map(|i| anizip_url(Site::Mal, i)));
        let anizip = async {
            match &anizip_url {
                Some(u) => self.mapping_body(u, None, anizip_miss).await.ok().flatten(),
                None => None,
            }
        };
        let kitsu = async {
            if known.kitsu.is_some() {
                return None;
            }
            if let Some(a) = known.anilist {
                if let Some(k) = self.kitsu_entry(Site::Anilist, a).await {
                    return Some(k);
                }
            }
            match known.mal {
                Some(m) => self.kitsu_entry(Site::Mal, m).await,
                None => None,
            }
        };
        let (anizip, kitsu) = futures_util::future::join(anizip, kitsu).await;
        combine(known, kitsu.as_ref(), anizip.as_deref())
    }
}

/// How an add-on takes anime ids.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Support {
    /// Answers `kitsu:` stream ids.
    Kitsu,
    /// Answers only IMDb (`tt…`) stream ids.
    ImdbOnly,
    None,
}

const ANIME_TYPES: [&str; 3] = ["series", "anime", "movie"];

/// Whether this manifest's `stream` resource answers anime ids (the resource's own types and id prefixes, else the
/// manifest's).
pub fn support(manifest: &Manifest) -> Support {
    let answers = |id: &str| ANIME_TYPES.iter().any(|t| manifest.answers("stream", t, Some(id)));
    if answers("kitsu:1:1") {
        Support::Kitsu
    } else if answers("tt0000001:1:1") {
        Support::ImdbOnly
    } else {
        Support::None
    }
}

/// Each usable add-on that is on for anime (`on(addon)`) and answers one of `refs`, in position order, with the ref
/// to ask it for.
pub fn requests<'a>(
    addons: &'a [AddonRef],
    refs: &'a [Ref],
    on: impl Fn(&AddonRef) -> bool,
) -> Vec<(&'a AddonRef, &'a Ref)> {
    ordered(addons)
        .into_iter()
        .filter(|a| on(a))
        .filter_map(|a| bridge::first_answered(a, refs, "stream").map(|r| (a, r)))
        .collect()
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn urls() {
        assert_eq!(
            kitsu_mapping_url(Site::Anilist, 154587),
            "https://kitsu.io/api/edge/mappings?filter%5BexternalSite%5D=anilist%2Fanime&filter%5BexternalId%5D=154587\
             &include=item&fields%5Bmappings%5D=externalSite,externalId,item&fields%5Banime%5D=subtype,episodeCount"
        );
        assert!(kitsu_mapping_url(Site::Mal, 1).contains("myanimelist%2Fanime"));
        assert_eq!(anizip_url(Site::Mal, 5), "https://api.ani.zip/mappings?mal_id=5");
    }

    #[test]
    fn anizip_tmdb_ids() {
        let body = br#"{"mappings":{"themoviedb_id":"324502","type":"TV"}}"#;
        assert_eq!(anizip_tmdb(body).as_deref(), Some("324502"));
        assert_eq!(
            anizip_tmdb(br#"{"mappings":{"themoviedb_id":1234}}"#).as_deref(),
            Some("1234")
        );
        assert_eq!(anizip_tmdb(br#"{"mappings":{"themoviedb_id":"tv/1"}}"#), None);
        assert_eq!(anizip_tmdb(br#"{"mappings":{}}"#), None);
        assert_eq!(
            combine(&Known::default(), None, Some(body)).tmdb.as_deref(),
            Some("324502")
        );
    }
}
