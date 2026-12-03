//! Episode numbering (iOS `EpisodeMapper.swift`): entry-relative, absolute and TVDB season numbers from ani.zip
//! (`https://api.ani.zip/mappings?anilist_id=…`), with a prequel-chain fallback when ani.zip has nothing.

use serde_json::Value;

/// One episode in ani.zip's `episodes` map.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct EpisodeMapping {
    /// The map key ("1", "S1").
    pub key: String,
    /// Episode number within the AniList/MAL entry; `None` for specials.
    pub entry_episode: Option<i64>,
    pub absolute: Option<i64>,
    pub tvdb_season: Option<i64>,
    pub tvdb_episode: Option<i64>,
    pub is_special: bool,
}

impl EpisodeMapping {
    /// What trackers and AniSkip get: the entry-relative number. Specials are never sent.
    pub fn tracker_episode(&self) -> Option<i64> {
        if self.is_special {
            None
        } else {
            self.entry_episode
        }
    }
}

/// The ids ani.zip's `mappings` give (for trackers and the anime → Stremio bridge).
#[derive(Debug, Clone, Default, PartialEq, Eq)]
pub struct AniZipIds {
    pub anilist: Option<i64>,
    pub kitsu: Option<i64>,
    pub mal: Option<i64>,
    pub imdb: Option<String>,
    pub tvdb: Option<i64>,
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct EpisodeMapper {
    pub mappings: Vec<EpisodeMapping>,
    pub episode_count: Option<i64>,
    pub ids: AniZipIds,
}

fn int(v: Option<&Value>) -> Option<i64> {
    match v? {
        Value::Number(n) => n.as_i64().or_else(|| n.as_f64().map(|f| f as i64)),
        Value::String(s) => s.trim().parse().ok(),
        _ => None,
    }
}

impl EpisodeMapper {
    pub fn new(mappings: Vec<EpisodeMapping>, episode_count: Option<i64>) -> Self {
        Self {
            mappings,
            episode_count,
            ids: AniZipIds::default(),
        }
    }

    /// Parses an ani.zip response. Keys that are not plain numbers, or entries in TVDB season 0, are specials.
    pub fn from_anizip(data: &[u8]) -> Result<Self, String> {
        let root: Value = serde_json::from_slice(data).map_err(|e| e.to_string())?;
        let obj = root.as_object().ok_or("ani.zip: not an object")?;
        let mut result: Vec<EpisodeMapping> = vec![];
        if let Some(episodes) = obj.get("episodes").and_then(Value::as_object) {
            for (key, item) in episodes {
                let Some(item) = item.as_object() else { continue };
                let season = int(item.get("seasonNumber"));
                let entry = if !key.is_empty() && key.bytes().all(|b| b.is_ascii_digit()) {
                    key.parse().ok()
                } else {
                    None
                };
                let special = entry.is_none() || season == Some(0);
                result.push(EpisodeMapping {
                    key: key.clone(),
                    entry_episode: if special { None } else { entry },
                    absolute: int(item.get("absoluteEpisodeNumber")),
                    tvdb_season: season,
                    tvdb_episode: int(item.get("episodeNumber")),
                    is_special: special,
                });
            }
        }
        result.sort_by(|l, r| {
            if l.is_special != r.is_special {
                return l.is_special.cmp(&r.is_special);
            }
            if let (Some(a), Some(b)) = (l.entry_episode, r.entry_episode) {
                if a != b {
                    return a.cmp(&b);
                }
            }
            l.key.cmp(&r.key)
        });
        let m = obj.get("mappings").and_then(Value::as_object);
        let ids = AniZipIds {
            anilist: m.and_then(|m| int(m.get("anilist_id"))),
            kitsu: m.and_then(|m| int(m.get("kitsu_id"))),
            mal: m.and_then(|m| int(m.get("mal_id"))),
            imdb: m
                .and_then(|m| m.get("imdb_id"))
                .and_then(Value::as_str)
                .filter(|s| s.starts_with("tt"))
                .map(str::to_string),
            tvdb: m.and_then(|m| int(m.get("thetvdb_id"))),
        };
        Ok(Self {
            mappings: result,
            episode_count: int(obj.get("episodeCount")),
            ids,
        })
    }

    pub fn for_entry(&self, episode: i64) -> Option<&EpisodeMapping> {
        self.mappings
            .iter()
            .find(|m| !m.is_special && m.entry_episode == Some(episode))
    }

    pub fn for_absolute(&self, absolute: i64) -> Option<&EpisodeMapping> {
        self.mappings
            .iter()
            .find(|m| !m.is_special && m.absolute == Some(absolute))
    }

    pub fn for_tvdb(&self, season: i64, episode: i64) -> Option<&EpisodeMapping> {
        self.mappings
            .iter()
            .find(|m| m.tvdb_season == Some(season) && m.tvdb_episode == Some(episode))
    }

    pub fn specials(&self) -> Vec<&EpisodeMapping> {
        self.mappings.iter().filter(|m| m.is_special).collect()
    }

    /// The entry episode for a number a source shows: kept when it is within the entry, else read as absolute.
    pub fn resolve_source_number(&self, number: i64) -> Option<i64> {
        if number < 1 {
            return None;
        }
        if number <= self.episode_count.unwrap_or(i64::MAX) && self.for_entry(number).is_some() {
            return Some(number);
        }
        self.for_absolute(number).and_then(|m| m.entry_episode)
    }

    /// Without ani.zip: a number within the entry's own count is already relative; otherwise subtract the prequel
    /// chain's episode counts (oldest first). `None` when the result falls outside the entry.
    pub fn entry_from_absolute(number: i64, prequel_counts: &[i64], entry_count: Option<i64>) -> Option<i64> {
        if let Some(c) = entry_count {
            if number >= 1 && number <= c {
                return Some(number);
            }
        }
        let relative = number - prequel_counts.iter().sum::<i64>();
        (relative >= 1 && relative <= entry_count.unwrap_or(i64::MAX)).then_some(relative)
    }
}
