//! The row keys (contract § Keys): the same as the backup format and the iOS folder sync.

/// `manga:<sourceId>:<url>`.
pub fn manga_item(source_id: i64, url: &str) -> String {
    format!("manga:{source_id}:{url}")
}

/// `media:<sourceId>:<url>` (anime, movies and TV).
pub fn media_item(source_id: i64, url: &str) -> String {
    format!("media:{source_id}:{url}")
}

/// The owner, source id and url of an item key.
pub fn parse_item(key: &str) -> Option<(Owner, i64, &str)> {
    let (prefix, rest) = key.split_once(':')?;
    let owner = match prefix {
        "manga" => Owner::Manga,
        "media" => Owner::Media,
        _ => return None,
    };
    let (source, url) = rest.split_once(':')?;
    Some((owner, source.parse().ok()?, url))
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash)]
pub enum Owner {
    Manga,
    Media,
}

/// `ch:<chapter url>`.
pub fn chapter_unit(url: &str) -> String {
    format!("ch:{url}")
}

/// A number as the keys write it: `3`, `12.5` (no trailing `.0`).
pub fn number(n: f64) -> String {
    if n.fract() == 0.0 && n.abs() < 1e15 {
        format!("{}", n as i64)
    } else {
        let s = format!("{n}");
        s
    }
}

/// `ep:<season>:<episode number>`, shared by sub/dub and every URL of one episode. A season the source doesn't
/// give is season 1; an episode without a number has no key (it can't be matched across devices).
pub fn episode_unit(season: f64, episode: f64) -> Option<String> {
    if episode < 0.0 || !episode.is_finite() {
        return None;
    }
    let season = if season >= 0.0 && season.is_finite() {
        season.trunc()
    } else {
        1.0
    };
    Some(format!("ep:{}:{}", number(season), number(episode)))
}

/// Movies have one unit.
pub const MOVIE_UNIT: &str = "ep:0:1";

/// `<kind>:<lowercased name>`. Desktop's media categories are shared by anime, movies and TV, so their kind is
/// `media`; manga categories are `manga`.
pub fn category(kind: &str, name: &str) -> String {
    format!("{kind}:{}", name.trim().to_lowercase())
}

/// The kind part of a category key.
pub fn category_kind(key: &str) -> &str {
    key.split_once(':').map(|(k, _)| k).unwrap_or_default()
}

/// The mirror key of a progress row.
pub fn progress_key(item_key: &str, unit_key: &str) -> String {
    format!("{item_key}\n{unit_key}")
}

pub fn split_progress_key(key: &str) -> Option<(&str, &str)> {
    key.split_once('\n')
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn keys_follow_the_contract() {
        assert_eq!(manga_item(2, "/m"), "manga:2:/m");
        assert_eq!(
            media_item(8425771932667600381, "series/tt1"),
            "media:8425771932667600381:series/tt1"
        );
        assert_eq!(
            parse_item("media:8425771932667600381:series/tt1:x"),
            Some((Owner::Media, 8425771932667600381, "series/tt1:x"))
        );
        assert_eq!(parse_item("manga:-5:/m"), Some((Owner::Manga, -5, "/m")));
        assert_eq!(parse_item("book:1:/x"), None);
        assert_eq!(chapter_unit("/m/1"), "ch:/m/1");
        assert_eq!(episode_unit(1.0, 3.0).as_deref(), Some("ep:1:3"));
        assert_eq!(episode_unit(2.0, 12.5).as_deref(), Some("ep:2:12.5"));
        assert_eq!(episode_unit(-1.0, 7.0).as_deref(), Some("ep:1:7"));
        assert_eq!(episode_unit(0.0, 4.0).as_deref(), Some("ep:0:4"));
        assert_eq!(episode_unit(1.0, -1.0), None);
        assert_eq!(category("anime", " Watching "), "anime:watching");
        assert_eq!(category_kind("manga:to read"), "manga");
        let k = progress_key("media:1:/a", "ep:1:3");
        assert_eq!(split_progress_key(&k), Some(("media:1:/a", "ep:1:3")));
    }
}
