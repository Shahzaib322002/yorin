//! The local side of cloud sync: this device's library, progress and categories as contract rows, the mirror of
//! what the server holds (`desktop_cloud_row`, migration `v906-desktop-cloud`), and applying cloud rows locally.
//!
//! **What changed since the last push.** A local row is pushed when its content differs from the mirror and it
//! changed later than the mirror's row (by the `sync_changes` / `media_sync_changes` stamps the iOS triggers keep,
//! moved onto the server's clock with the offset). A mirror row that is newer is applied here instead, with the
//! triggers suppressed and the stamps set to its time, so it is never sent back as a local change and the folder
//! sync sees the same time. Rows nobody touched compare equal and cost nothing.
//!
//! **History.** Progress rows carry this device's history time (`read_at` from `history`, `seen_at` from
//! `media_history`); reading or watching again moves it, and that alone is a change to push. A later time that
//! arrives from the cloud becomes the local history entry (never moving a later one here back), so History and
//! Continue reading/watching follow the last thing done on any device.

use std::collections::{BTreeMap, BTreeSet, HashMap};

use serde_json::{json, Map, Value};
use yorin_db::rusqlite::{params, Connection, OptionalExtension};

use crate::{
    keys::{self, Owner},
    merge::{replaces, Row, Table},
    social::SharedItem,
    Result,
};

// ── meta ────────────────────────────────────────────────────────────────────────────────────

pub const META_USER: &str = "user_id";
pub const META_CURSOR: &str = "cursor";
pub const META_OFFSET: &str = "clock_offset";
pub const META_LAST_SYNC: &str = "last_sync";
pub const META_LAST_REPORT: &str = "last_report";

pub fn meta_get(conn: &Connection, key: &str) -> Result<Option<String>> {
    Ok(conn
        .query_row("SELECT value FROM desktop_cloud_meta WHERE key = ?", [key], |r| {
            r.get(0)
        })
        .optional()?)
}

pub fn meta_i64(conn: &Connection, key: &str) -> Result<i64> {
    Ok(meta_get(conn, key)?.and_then(|v| v.parse().ok()).unwrap_or(0))
}

pub fn meta_set(conn: &Connection, key: &str, value: &str) -> Result<()> {
    conn.execute(
        "INSERT INTO desktop_cloud_meta(key, value) VALUES (?, ?) ON CONFLICT(key) DO UPDATE SET value = excluded.value",
        params![key, value],
    )?;
    Ok(())
}

/// Sign-out (or another account signing in): forget the cursor, the mirror and the account. Local data stays.
pub fn forget_account(conn: &Connection) -> Result<()> {
    conn.execute_batch("DELETE FROM desktop_cloud_row; DELETE FROM desktop_cloud_meta;")?;
    Ok(())
}

/// Makes the mirror belong to `user_id`, clearing another account's.
pub fn bind_user(conn: &Connection, user_id: &str) -> Result<()> {
    if meta_get(conn, META_USER)?.as_deref() != Some(user_id) {
        forget_account(conn)?;
        meta_set(conn, META_USER, user_id)?;
    }
    Ok(())
}

// ── mirror ──────────────────────────────────────────────────────────────────────────────────

#[derive(Debug, Clone, PartialEq)]
pub struct MirrorRow {
    pub kind: Option<String>,
    pub data: Value,
    pub updated_at: i64,
    pub deleted: bool,
    pub applied: bool,
}

impl MirrorRow {
    fn row(&self, table: Table, key: &str) -> Row {
        Row {
            table,
            key: key.to_string(),
            kind: self.kind.clone(),
            data: self.data.clone(),
            updated_at: self.updated_at,
            deleted: self.deleted,
        }
    }
}

fn load_mirror(conn: &Connection, table: Table) -> Result<HashMap<String, MirrorRow>> {
    let mut stmt =
        conn.prepare("SELECT key, kind, data, updated_at, deleted, applied FROM desktop_cloud_row WHERE tbl = ?")?;
    let rows = stmt.query_map([table.name()], |r| {
        let data: String = r.get(2)?;
        Ok((
            r.get::<_, String>(0)?,
            MirrorRow {
                kind: r.get(1)?,
                data: serde_json::from_str(&data).unwrap_or_else(|_| json!({})),
                updated_at: r.get(3)?,
                deleted: r.get(4)?,
                applied: r.get(5)?,
            },
        ))
    })?;
    Ok(rows.collect::<yorin_db::rusqlite::Result<_>>()?)
}

fn upsert_mirror(conn: &Connection, row: &Row, applied: bool) -> Result<()> {
    conn.prepare_cached(
        "INSERT INTO desktop_cloud_row(tbl, key, kind, data, updated_at, deleted, applied) VALUES (?, ?, ?, ?, ?, ?, ?) \
         ON CONFLICT(tbl, key) DO UPDATE SET kind = excluded.kind, data = excluded.data, \
         updated_at = excluded.updated_at, deleted = excluded.deleted, applied = excluded.applied",
    )?
    .execute(params![
        row.table.name(),
        row.key,
        row.kind,
        row.data.to_string(),
        row.updated_at,
        row.deleted,
        applied
    ])?;
    Ok(())
}

fn set_applied(conn: &Connection, table: Table, key: &str) -> Result<()> {
    conn.prepare_cached("UPDATE desktop_cloud_row SET applied = 1 WHERE tbl = ? AND key = ? AND applied = 0")?
        .execute(params![table.name(), key])?;
    Ok(())
}

/// Stores pulled rows (the server's current state). Returns how many differ from what the mirror had; those wait
/// to be applied by the next [`reconcile`].
pub fn store_pulled(conn: &mut Connection, rows: &[Row]) -> Result<usize> {
    let tx = conn.transaction()?;
    let mut changed = 0;
    for row in rows {
        let existing: Option<(String, i64, bool)> = tx
            .prepare_cached("SELECT data, updated_at, deleted FROM desktop_cloud_row WHERE tbl = ? AND key = ?")?
            .query_row(params![row.table.name(), row.key], |r| {
                Ok((r.get(0)?, r.get(1)?, r.get(2)?))
            })
            .optional()?;
        let same = existing.is_some_and(|(data, at, deleted)| {
            at == row.updated_at
                && deleted == row.deleted
                && serde_json::from_str::<Value>(&data).ok().as_ref() == Some(&row.data)
        });
        if !same {
            upsert_mirror(&tx, row, false)?;
            changed += 1;
        }
    }
    tx.commit()?;
    Ok(changed)
}

/// Rows the server took: the mirror now holds them as this device's own.
pub fn record_pushed(conn: &mut Connection, rows: &[Row]) -> Result<()> {
    let tx = conn.transaction()?;
    for row in rows {
        upsert_mirror(&tx, row, true)?;
    }
    tx.commit()?;
    Ok(())
}

/// What the cloud holds, for Settings: titles in the library, progress rows and categories.
#[derive(Debug, Clone, Copy, Default, PartialEq)]
pub struct Counts {
    pub library: u32,
    pub progress: u32,
    pub categories: u32,
}

pub fn counts(conn: &Connection) -> Result<Counts> {
    let n = |sql: &str| -> Result<u32> { Ok(conn.query_row(sql, [], |r| r.get::<_, i64>(0))? as u32) };
    Ok(Counts {
        library: n(
            "SELECT count(*) FROM desktop_cloud_row WHERE tbl = 'library' AND deleted = 0 \
                    AND json_extract(data, '$.favorite') = 1",
        )?,
        progress: n("SELECT count(*) FROM desktop_cloud_row WHERE tbl = 'progress' AND deleted = 0")?,
        categories: n("SELECT count(*) FROM desktop_cloud_row WHERE tbl = 'categories' AND deleted = 0")?,
    })
}

// ── this device's rows ──────────────────────────────────────────────────────────────────────

#[derive(Debug, Clone, PartialEq)]
enum Target {
    Manga(i64),
    Media(i64),
    Chapter(i64),
    Episodes(Vec<i64>),
    MangaCategory(i64),
    MediaCategory(i64),
}

#[derive(Debug, Clone)]
struct Local {
    kind: Option<String>,
    data: Map<String, Value>,
    /// When it last changed here (device ms, 0 = never recorded).
    stamp: i64,
    target: Target,
}

/// Change stamps by key: the latest of `fields` of `entity`.
fn stamps(conn: &Connection, table: &str, entity: &str, fields: &[&str]) -> Result<HashMap<String, i64>> {
    let list = fields.iter().map(|f| format!("'{f}'")).collect::<Vec<_>>().join(",");
    let mut stmt = conn.prepare(&format!(
        "SELECT key, MAX(updated_at) FROM {table} WHERE entity = ? AND field IN ({list}) GROUP BY key"
    ))?;
    let rows = stmt.query_map([entity], |r| Ok((r.get::<_, String>(0)?, r.get::<_, i64>(1)?)))?;
    Ok(rows.collect::<yorin_db::rusqlite::Result<_>>()?)
}

fn stamp_key(source: i64, url: &str) -> String {
    format!("{source}\n{url}")
}

fn media_kind(kind: i64) -> &'static str {
    match kind {
        0 => "anime",
        2 => "movie",
        _ => "tv",
    }
}

fn media_kind_db(kind: &str) -> i64 {
    match kind {
        "anime" => 0,
        "movie" => 2,
        _ => 1,
    }
}

struct TitleRow {
    id: i64,
    source: i64,
    url: String,
    title: String,
    cover: Option<String>,
    favorite: bool,
    added: i64,
    /// Media only.
    kind: Option<String>,
}

const MANGA_TITLE: &str =
    "SELECT _id, source, url, title, thumbnail_url, favorite, COALESCE(date_added, 0) FROM mangas";
const MEDIA_TITLE: &str = "SELECT _id, source_id, url, title, thumbnail_url, favorite, date_added, kind FROM media";

fn title_row(r: &yorin_db::rusqlite::Row, media: bool) -> yorin_db::rusqlite::Result<TitleRow> {
    Ok(TitleRow {
        id: r.get(0)?,
        source: r.get(1)?,
        url: r.get(2)?,
        title: r.get(3)?,
        cover: r.get(4)?,
        favorite: r.get::<_, i64>(5)? != 0,
        added: r.get(6)?,
        kind: if media {
            Some(media_kind(r.get(7)?).to_string())
        } else {
            None
        },
    })
}

fn find_title(conn: &Connection, owner: Owner, source: i64, url: &str) -> Result<Option<TitleRow>> {
    let (sql, media) = match owner {
        Owner::Manga => (format!("{MANGA_TITLE} WHERE source = ? AND url = ?"), false),
        Owner::Media => (format!("{MEDIA_TITLE} WHERE source_id = ? AND url = ?"), true),
    };
    Ok(conn
        .prepare_cached(&sql)?
        .query_row(params![source, url], |r| title_row(r, media))
        .optional()?)
}

/// Titles that are rows: in the library, with progress or history, or already in the cloud.
fn titles(
    conn: &Connection,
    owner: Owner,
    mirror: &HashMap<String, MirrorRow>,
    extra: &[String],
) -> Result<Vec<TitleRow>> {
    let (sql, media) = match owner {
        Owner::Manga => (
            format!(
                "{MANGA_TITLE} WHERE favorite = 1 OR _id IN \
                 (SELECT DISTINCT manga_id FROM chapters WHERE read = 1 OR last_page_read > 0) OR _id IN \
                 (SELECT DISTINCT c.manga_id FROM history h JOIN chapters c ON c._id = h.history_chapter_id \
                  WHERE h.history_last_read > 0)"
            ),
            false,
        ),
        Owner::Media => (
            format!(
                "{MEDIA_TITLE} WHERE favorite = 1 OR _id IN \
                 (SELECT DISTINCT media_id FROM media_episode WHERE seen = 1 OR position_ms > 0) OR _id IN \
                 (SELECT DISTINCT e.media_id FROM media_history h JOIN media_episode e ON e._id = h.episode_id \
                  WHERE h.last_seen > 0)"
            ),
            true,
        ),
    };
    let mut stmt = conn.prepare(&sql)?;
    let mut rows: Vec<TitleRow> = stmt
        .query_map([], |r| title_row(r, media))?
        .collect::<yorin_db::rusqlite::Result<_>>()?;
    let mut seen: std::collections::HashSet<i64> = rows.iter().map(|t| t.id).collect();
    for key in mirror
        .keys()
        .map(String::as_str)
        .chain(extra.iter().map(String::as_str))
    {
        let Some((o, source, url)) = keys::parse_item(key) else {
            continue;
        };
        if o != owner {
            continue;
        }
        if let Some(t) = find_title(conn, owner, source, url)? {
            if seen.insert(t.id) {
                rows.push(t);
            }
        }
    }
    Ok(rows)
}

fn item_key(owner: Owner, t: &TitleRow) -> String {
    match owner {
        Owner::Manga => keys::manga_item(t.source, &t.url),
        Owner::Media => keys::media_item(t.source, &t.url),
    }
}

/// Category names of each title (lowercased keys of this device's kind).
fn title_categories(conn: &Connection, owner: Owner) -> Result<HashMap<i64, Vec<String>>> {
    let sql = match owner {
        Owner::Manga => {
            "SELECT mc.manga_id, c.name FROM mangas_categories mc JOIN categories c ON c._id = mc.category_id \
             WHERE c._id != 0"
        }
        Owner::Media => {
            "SELECT mc.media_id, c.name FROM media_categories mc JOIN media_category c ON c._id = mc.category_id"
        }
    };
    let kind = if owner == Owner::Manga { "manga" } else { "media" };
    let mut map: HashMap<i64, Vec<String>> = HashMap::new();
    let mut stmt = conn.prepare(sql)?;
    let mut rows = stmt.query([])?;
    while let Some(r) = rows.next()? {
        let name: String = r.get(1)?;
        map.entry(r.get(0)?).or_default().push(keys::category(kind, &name));
    }
    for v in map.values_mut() {
        v.sort();
        v.dedup();
    }
    Ok(map)
}

/// AniList / MAL from tracker links (manga), or `media_external_id` (anilist, mal, tmdb, imdb).
fn external_ids(conn: &Connection, owner: Owner) -> Result<HashMap<i64, BTreeMap<String, String>>> {
    let mut map: HashMap<i64, BTreeMap<String, String>> = HashMap::new();
    match owner {
        Owner::Manga => {
            let mut stmt = conn.prepare(
                "SELECT manga_id, sync_id, remote_id FROM manga_sync WHERE remote_id > 0 AND sync_id IN (1, 2)",
            )?;
            let mut rows = stmt.query([])?;
            while let Some(r) = rows.next()? {
                let provider = if r.get::<_, i64>(1)? == 1 { "mal" } else { "anilist" };
                map.entry(r.get(0)?)
                    .or_default()
                    .insert(provider.into(), r.get::<_, i64>(2)?.to_string());
            }
        }
        Owner::Media => {
            let mut stmt = conn.prepare(
                "SELECT media_id, provider, value FROM media_external_id \
                 WHERE provider IN ('anilist', 'mal', 'tmdb', 'imdb') AND value != ''",
            )?;
            let mut rows = stmt.query([])?;
            while let Some(r) = rows.next()? {
                map.entry(r.get(0)?).or_default().insert(r.get(1)?, r.get(2)?);
            }
        }
    }
    Ok(map)
}

struct Snapshot {
    library: HashMap<String, Local>,
    progress: HashMap<String, Local>,
    categories: HashMap<String, Local>,
}

fn snapshot(conn: &Connection, mirror: &HashMap<Table, HashMap<String, MirrorRow>>) -> Result<Snapshot> {
    let mut library = HashMap::new();
    let mut progress = HashMap::new();
    let mut categories = HashMap::new();
    let progress_titles: Vec<String> = mirror[&Table::Progress]
        .keys()
        .filter_map(|k| keys::split_progress_key(k).map(|(i, _)| i.to_string()))
        .collect::<BTreeSet<_>>()
        .into_iter()
        .collect();

    for owner in [Owner::Manga, Owner::Media] {
        let (changes, entity) = match owner {
            Owner::Manga => ("sync_changes", "manga"),
            Owner::Media => ("media_sync_changes", "media"),
        };
        let lib_stamps = stamps(conn, changes, entity, &["favorite", "categories"])?;
        let cats = title_categories(conn, owner)?;
        let ids = external_ids(conn, owner)?;
        let titles = titles(conn, owner, &mirror[&Table::Library], &progress_titles)?;
        let unit_stamps = match owner {
            Owner::Manga => stamps(conn, changes, "chapter", &["read", "lastPage"])?,
            Owner::Media => stamps(conn, changes, "episode", &["seen", "position"])?,
        };
        for t in &titles {
            let key = item_key(owner, t);
            let mut data = Map::new();
            data.insert("title".into(), json!(t.title));
            data.insert("cover".into(), json!(t.cover));
            data.insert("source_id".into(), json!(t.source.to_string()));
            data.insert("url".into(), json!(t.url));
            data.insert("favorite".into(), json!(t.favorite));
            let c = if t.favorite {
                cats.get(&t.id).cloned().unwrap_or_default()
            } else {
                vec![]
            };
            data.insert("categories".into(), json!(c));
            data.insert(
                "external_ids".into(),
                json!(ids.get(&t.id).cloned().unwrap_or_default()),
            );
            data.insert("added_at".into(), json!(t.added));
            library.insert(
                key.clone(),
                Local {
                    kind: Some(t.kind.clone().unwrap_or_else(|| "manga".into())),
                    data,
                    stamp: lib_stamps.get(&stamp_key(t.source, &t.url)).copied().unwrap_or(0),
                    target: match owner {
                        Owner::Manga => Target::Manga(t.id),
                        Owner::Media => Target::Media(t.id),
                    },
                },
            );
            match owner {
                Owner::Manga => chapter_rows(conn, t, &key, &unit_stamps, &mirror[&Table::Progress], &mut progress)?,
                Owner::Media => episode_rows(conn, t, &key, &unit_stamps, &mirror[&Table::Progress], &mut progress)?,
            }
        }
    }

    let cat_sources = [
        (
            "SELECT _id, name, sort, sync_uuid FROM categories WHERE _id != 0 ORDER BY sort, _id",
            "sync_changes",
            "manga",
        ),
        (
            "SELECT _id, name, sort, sync_uuid FROM media_category ORDER BY sort, _id",
            "media_sync_changes",
            "media",
        ),
    ];
    for (sql, changes, kind) in cat_sources {
        let st = stamps(conn, changes, "category", &["name", "order"])?;
        let mut stmt = conn.prepare(sql)?;
        let mut rows = stmt.query([])?;
        while let Some(r) = rows.next()? {
            let (id, name, sort, uuid): (i64, String, i64, Option<String>) =
                (r.get(0)?, r.get(1)?, r.get(2)?, r.get(3)?);
            let key = keys::category(kind, &name);
            if categories.contains_key(&key) {
                continue;
            }
            let mut data = Map::new();
            data.insert("name".into(), json!(name));
            data.insert("order".into(), json!(sort));
            data.insert("kind".into(), json!(kind));
            categories.insert(
                key,
                Local {
                    kind: None,
                    data,
                    stamp: uuid.and_then(|u| st.get(&u).copied()).unwrap_or(0),
                    target: if kind == "manga" {
                        Target::MangaCategory(id)
                    } else {
                        Target::MediaCategory(id)
                    },
                },
            );
        }
    }
    Ok(Snapshot {
        library,
        progress,
        categories,
    })
}

fn chapter_rows(
    conn: &Connection,
    t: &TitleRow,
    item: &str,
    stamps: &HashMap<String, i64>,
    mirror: &HashMap<String, MirrorRow>,
    out: &mut HashMap<String, Local>,
) -> Result<()> {
    let mut stmt = conn.prepare_cached(
        "SELECT c._id, c.url, c.read, c.last_page_read, c.chapter_number, c.name, \
         COALESCE((SELECT h.history_last_read FROM history h WHERE h.history_chapter_id = c._id), 0) \
         FROM chapters c WHERE c.manga_id = ?",
    )?;
    let mut rows = stmt.query([t.id])?;
    while let Some(r) = rows.next()? {
        let (id, url, read, page, number, name): (i64, String, bool, i64, f64, String) =
            (r.get(0)?, r.get(1)?, r.get(2)?, r.get(3)?, r.get(4)?, r.get(5)?);
        let read_at: i64 = r.get(6)?;
        let key = keys::progress_key(item, &keys::chapter_unit(&url));
        if !(read || page > 0 || read_at > 0 || mirror.contains_key(&key)) || out.contains_key(&key) {
            continue;
        }
        let mut data = Map::new();
        data.insert("read".into(), json!(read));
        data.insert("last_page".into(), json!(page));
        data.insert("chapter_number".into(), json!(number));
        data.insert("name".into(), json!(name));
        if read_at > 0 {
            data.insert("read_at".into(), json!(read_at));
        }
        // Reading again changes only the history time: that's a change to push too.
        let stamp = stamps
            .get(&format!("{}\n{}\n{url}", t.source, t.url))
            .copied()
            .unwrap_or(0)
            .max(read_at);
        out.insert(
            key,
            Local {
                kind: None,
                data,
                stamp,
                target: Target::Chapter(id),
            },
        );
    }
    Ok(())
}

fn episode_rows(
    conn: &Connection,
    t: &TitleRow,
    item: &str,
    stamps: &HashMap<String, i64>,
    mirror: &HashMap<String, MirrorRow>,
    out: &mut HashMap<String, Local>,
) -> Result<()> {
    struct Ep {
        id: i64,
        seen: bool,
        position: i64,
        duration: i64,
        number: f64,
        season: f64,
        name: String,
        stamp: i64,
        seen_at: i64,
    }
    let movie = t.kind.as_deref() == Some("movie");
    let mut stmt = conn.prepare_cached(
        "SELECT e._id, e.url, e.seen, e.position_ms, e.duration_ms, e.episode_number, e.season_number, e.name, \
         COALESCE((SELECT h.last_seen FROM media_history h WHERE h.episode_id = e._id), 0) \
         FROM media_episode e WHERE e.media_id = ? ORDER BY e.source_order, e._id",
    )?;
    let mut groups: BTreeMap<String, Vec<Ep>> = BTreeMap::new();
    let mut rows = stmt.query([t.id])?;
    while let Some(r) = rows.next()? {
        let url: String = r.get(1)?;
        let (number, season): (f64, f64) = (r.get(5)?, r.get(6)?);
        let unit = if movie {
            Some(keys::MOVIE_UNIT.to_string())
        } else {
            keys::episode_unit(season, number)
        };
        let Some(unit) = unit else { continue };
        let skey = format!("{}\n{}\n{url}", t.source, t.url);
        let stamp = stamps.get(&skey).copied().unwrap_or(0);
        groups.entry(unit).or_default().push(Ep {
            id: r.get(0)?,
            seen: r.get(2)?,
            position: r.get(3)?,
            duration: r.get(4)?,
            number,
            season,
            name: r.get(7)?,
            stamp,
            seen_at: r.get(8)?,
        });
    }
    for (unit, eps) in groups {
        let key = keys::progress_key(item, &unit);
        let watched = eps.iter().any(|e| e.seen);
        // The position of the copy that moved last (sub or dub), else the furthest.
        let lead = eps
            .iter()
            .max_by_key(|e| (e.stamp, e.position))
            .expect("a group has an episode");
        let seen_at = eps.iter().map(|e| e.seen_at).max().unwrap_or(0);
        if !(watched || lead.position > 0 || seen_at > 0 || mirror.contains_key(&key)) {
            continue;
        }
        let mut data = Map::new();
        data.insert("watched".into(), json!(watched));
        data.insert("position_ms".into(), json!(lead.position));
        data.insert(
            "duration_ms".into(),
            json!(eps.iter().map(|e| e.duration).max().unwrap_or(0)),
        );
        data.insert("episode_number".into(), json!(if movie { 1.0 } else { lead.number }));
        data.insert(
            "season".into(),
            json!(if movie {
                0
            } else if lead.season >= 0.0 {
                lead.season as i64
            } else {
                1
            }),
        );
        data.insert("name".into(), json!(lead.name));
        if seen_at > 0 {
            data.insert("seen_at".into(), json!(seen_at));
        }
        out.insert(
            key,
            Local {
                kind: None,
                data,
                stamp: eps.iter().map(|e| e.stamp).max().unwrap_or(0).max(seen_at),
                target: Target::Episodes(eps.iter().map(|e| e.id).collect()),
            },
        );
    }
    Ok(())
}

// ── comparing ───────────────────────────────────────────────────────────────────────────────

fn b(v: &Value, k: &str) -> bool {
    v.get(k).and_then(Value::as_bool).unwrap_or(false)
}

fn n(v: &Value, k: &str) -> i64 {
    v.get(k)
        .and_then(|x| x.as_i64().or_else(|| x.as_f64().map(|f| f as i64)))
        .unwrap_or(0)
}

/// The category names a library row lists (lowercase, kind dropped), when it lists them.
fn category_names(v: &Value) -> Option<BTreeSet<String>> {
    let list = v.get("categories")?.as_array()?;
    Some(
        list.iter()
            .filter_map(Value::as_str)
            .map(|k| k.split_once(':').map(|(_, n)| n).unwrap_or(k).to_string())
            .collect(),
    )
}

/// Whether this device's row says something else than the cloud row (only the fields this app applies count).
/// A later history time here counts when it is also later than the cloud row (`offset` turns device time into
/// server time): read or watched again since. One older than the cloud's last change lost to it, like any field.
fn differs(table: Table, key: &str, local: &Value, cloud: &MirrorRow, offset: i64) -> bool {
    let empty = json!({});
    let c = if cloud.deleted { &empty } else { &cloud.data };
    match table {
        Table::Library => {
            if b(local, "favorite") != b(c, "favorite") {
                return true;
            }
            b(local, "favorite") && category_names(c).is_some_and(|names| Some(names) != category_names(local))
        }
        Table::Progress => {
            let field = history_field(key);
            let again = n(local, field) > n(c, field) && n(local, field) + offset > cloud.updated_at;
            again
                || if field == "read_at" {
                    b(local, "read") != b(c, "read") || n(local, "last_page") != n(c, "last_page")
                } else {
                    b(local, "watched") != b(c, "watched") || n(local, "position_ms") != n(c, "position_ms")
                }
        }
        Table::Categories => cloud.deleted || local.get("name") != c.get("name") || n(local, "order") != n(c, "order"),
    }
}

// ── applying cloud rows here ────────────────────────────────────────────────────────────────

fn set_suppressed(conn: &Connection, on: bool) -> Result<()> {
    conn.execute("UPDATE sync_flags SET suppress = ? WHERE id = 1", [on as i64])?;
    Ok(())
}

/// Records a change at `at` (device ms) so the folder sync and the next reconcile see the cloud's time.
fn stamp(conn: &Connection, table: &str, entity: &str, key: &str, field: &str, at: i64) -> Result<()> {
    conn.prepare_cached(&format!(
        "INSERT INTO {table}(entity, key, field, updated_at) VALUES (?, ?, ?, ?) \
         ON CONFLICT(entity, key, field) DO UPDATE SET updated_at = MAX(updated_at, excluded.updated_at)"
    ))?
    .execute(params![entity, key, field, at])?;
    Ok(())
}

/// The local category id for a name (any kind prefix), created when missing.
fn category_id(conn: &Connection, owner: Owner, name: &str) -> Result<i64> {
    let (table, extra) = match owner {
        Owner::Manga => ("categories", " AND _id != 0"),
        Owner::Media => ("media_category", ""),
    };
    let found: Option<i64> = conn
        .query_row(
            &format!("SELECT _id FROM {table} WHERE lower(trim(name)) = ?{extra} ORDER BY _id LIMIT 1"),
            [name.trim().to_lowercase()],
            |r| r.get(0),
        )
        .optional()?;
    if let Some(id) = found {
        return Ok(id);
    }
    let id = match owner {
        Owner::Manga => yorin_db::manga::create_category(conn, name).map(|c| c.id as i64),
        Owner::Media => yorin_db::media::create_category(conn, name).map(|c| c.id as i64),
    }
    .map_err(|e| crate::AccountError::Db(e.to_string()))?;
    Ok(id)
}

/// The display name a category key or library row refers to: the category row's name when the cloud has it.
fn category_display(categories: &HashMap<String, MirrorRow>, key: &str) -> String {
    categories
        .get(key)
        .and_then(|c| c.data.get("name").and_then(Value::as_str).map(str::to_string))
        .unwrap_or_else(|| key.split_once(':').map(|(_, n)| n).unwrap_or(key).to_string())
}

fn apply_library(
    conn: &Connection,
    owner: Owner,
    title_id: Option<i64>,
    cloud: &Row,
    cloud_categories: &HashMap<String, MirrorRow>,
    at_device: i64,
) -> Result<bool> {
    let Some((_, source, url)) = keys::parse_item(&cloud.key) else {
        return Ok(false);
    };
    let d = &cloud.data;
    let favorite = !cloud.deleted && b(d, "favorite");
    let title = d.get("title").and_then(Value::as_str).unwrap_or_default();
    let cover = d.get("cover").and_then(Value::as_str);
    let added = Some(n(d, "added_at")).filter(|a| *a > 0).unwrap_or(at_device);
    let id = match title_id {
        Some(id) => id,
        // Only titles in the library are created here: progress alone waits until the title is opened.
        None if favorite => match owner {
            Owner::Manga => {
                conn.execute(
                    "INSERT INTO mangas (source, url, title, status, thumbnail_url, favorite, last_update, initialized, \
                     viewer, hideTitle, chapter_flags, date_added, update_strategy) \
                     VALUES (?, ?, ?, 0, ?, 0, 0, 0, 0, 0, 0, ?, 0)",
                    params![source, url, if title.is_empty() { url } else { title }, cover, added],
                )?;
                conn.last_insert_rowid()
            }
            Owner::Media => {
                let kind = media_kind_db(cloud.kind.as_deref().unwrap_or("anime"));
                conn.execute(
                    "INSERT INTO media (kind, source_id, url, title, thumbnail_url, date_added) VALUES (?, ?, ?, ?, ?, ?)",
                    params![kind, source, url, if title.is_empty() { url } else { title }, cover, added],
                )?;
                conn.last_insert_rowid()
            }
        },
        None => return Ok(false),
    };
    let (table, changes, entity, cat_link, cat_col) = match owner {
        Owner::Manga => ("mangas", "sync_changes", "manga", "mangas_categories", "manga_id"),
        Owner::Media => ("media", "media_sync_changes", "media", "media_categories", "media_id"),
    };
    conn.execute(
        &format!(
            "UPDATE {table} SET favorite = ?1, date_added = CASE WHEN ?1 AND COALESCE(date_added, 0) = 0 THEN ?2 \
             ELSE date_added END WHERE _id = ?3"
        ),
        params![favorite, added, id],
    )?;
    if !title.is_empty() {
        conn.execute(
            &format!("UPDATE {table} SET title = ? WHERE _id = ? AND title = url"),
            params![title, id],
        )?;
    }
    if cover.is_some() {
        conn.execute(
            &format!("UPDATE {table} SET thumbnail_url = ? WHERE _id = ? AND thumbnail_url IS NULL"),
            params![cover, id],
        )?;
    }
    let skey = stamp_key(source, url);
    stamp(conn, changes, entity, &skey, "favorite", at_device)?;
    let list = d.get("categories").and_then(Value::as_array);
    if !favorite || list.is_some() {
        conn.execute(&format!("DELETE FROM {cat_link} WHERE {cat_col} = ?"), [id])?;
        if favorite {
            for key in list.into_iter().flatten().filter_map(Value::as_str) {
                let cat = category_id(conn, owner, &category_display(cloud_categories, key))?;
                conn.execute(
                    &format!("INSERT OR IGNORE INTO {cat_link} ({cat_col}, category_id) VALUES (?, ?)"),
                    params![id, cat],
                )?;
            }
        }
        stamp(conn, changes, entity, &skey, "categories", at_device)?;
    }
    if owner == Owner::Media {
        if let Some(ids) = d.get("external_ids").and_then(Value::as_object) {
            for (provider, value) in ids {
                let value = match value {
                    Value::String(s) => s.clone(),
                    Value::Number(n) => n.to_string(),
                    _ => continue,
                };
                if ["anilist", "mal", "tmdb", "imdb"].contains(&provider.as_str()) && !value.is_empty() {
                    conn.execute(
                        "INSERT OR IGNORE INTO media_external_id(media_id, provider, value) VALUES (?, ?, ?)",
                        params![id, provider, value],
                    )?;
                }
            }
        }
    }
    Ok(true)
}

fn apply_progress(conn: &Connection, target: &Target, item_key: &str, cloud: &Row, at_device: i64) -> Result<()> {
    let empty = json!({});
    let d = if cloud.deleted { &empty } else { &cloud.data };
    let Some((owner, source, url)) = keys::parse_item(item_key) else {
        return Ok(());
    };
    match (owner, target) {
        (Owner::Manga, Target::Chapter(id)) => {
            let read = cloud
                .deleted
                .then_some(false)
                .or_else(|| d.get("read").and_then(Value::as_bool));
            let page = cloud
                .deleted
                .then_some(0)
                .or_else(|| d.get("last_page").and_then(Value::as_i64));
            let chapter_url: String = conn.query_row("SELECT url FROM chapters WHERE _id = ?", [id], |r| r.get(0))?;
            let skey = format!("{source}\n{url}\n{chapter_url}");
            if let Some(read) = read {
                conn.execute("UPDATE chapters SET read = ? WHERE _id = ?", params![read, id])?;
                stamp(conn, "sync_changes", "chapter", &skey, "read", at_device)?;
            }
            if let Some(page) = page {
                conn.execute(
                    "UPDATE chapters SET last_page_read = ? WHERE _id = ?",
                    params![page, id],
                )?;
                stamp(conn, "sync_changes", "chapter", &skey, "lastPage", at_device)?;
            }
            take_history(conn, target, n(d, "read_at"))?;
        }
        (Owner::Media, Target::Episodes(ids)) => {
            let seen = cloud
                .deleted
                .then_some(false)
                .or_else(|| d.get("watched").and_then(Value::as_bool));
            let pos = cloud.deleted.then_some(0).or_else(|| {
                d.get("position_ms")
                    .and_then(|p| p.as_i64().or_else(|| p.as_f64().map(|f| f as i64)))
            });
            let duration = n(d, "duration_ms");
            for id in ids {
                let ep_url: String =
                    conn.query_row("SELECT url FROM media_episode WHERE _id = ?", [id], |r| r.get(0))?;
                let skey = format!("{source}\n{url}\n{ep_url}");
                if let Some(seen) = seen {
                    conn.execute("UPDATE media_episode SET seen = ? WHERE _id = ?", params![seen, id])?;
                    stamp(conn, "media_sync_changes", "episode", &skey, "seen", at_device)?;
                }
                if let Some(pos) = pos {
                    conn.execute(
                        "UPDATE media_episode SET position_ms = ? WHERE _id = ?",
                        params![pos, id],
                    )?;
                    stamp(conn, "media_sync_changes", "episode", &skey, "position", at_device)?;
                }
                if duration > 0 {
                    conn.execute(
                        "UPDATE media_episode SET duration_ms = MAX(duration_ms, ?) WHERE _id = ?",
                        params![duration, id],
                    )?;
                }
            }
            take_history(conn, target, n(d, "seen_at"))?;
        }
        _ => {}
    }
    Ok(())
}

/// The history field of a progress row: `read_at` for a chapter, `seen_at` for an episode.
fn history_field(key: &str) -> &'static str {
    match keys::split_progress_key(key) {
        Some((_, unit)) if unit.starts_with("ch:") => "read_at",
        _ => "seen_at",
    }
}

/// Recents and Continue reading/watching: another device's history time for this chapter (or episode: one entry,
/// on its first copy) becomes this device's history entry, but never moves a later one here back (contract §
/// Row data, History).
fn take_history(conn: &Connection, target: &Target, at: i64) -> Result<()> {
    if at <= 0 {
        return Ok(());
    }
    match target {
        Target::Chapter(id) => {
            conn.prepare_cached(
                "INSERT INTO history(history_chapter_id, history_last_read, history_time_read) VALUES (?, ?, 0) \
                 ON CONFLICT(history_chapter_id) DO UPDATE SET \
                 history_last_read = MAX(COALESCE(history_last_read, 0), excluded.history_last_read)",
            )?
            .execute(params![id, at])?;
        }
        Target::Episodes(ids) => {
            if let Some(first) = ids.first() {
                conn.prepare_cached(
                    "INSERT INTO media_history(episode_id, last_seen, watch_duration_ms) VALUES (?, ?, 0) \
                     ON CONFLICT(episode_id) DO UPDATE SET last_seen = MAX(media_history.last_seen, excluded.last_seen)",
                )?
                .execute(params![first, at])?;
            }
        }
        _ => {}
    }
    Ok(())
}

fn apply_category(conn: &Connection, target: Option<&Target>, cloud: &Row, at_device: i64) -> Result<()> {
    let manga = keys::category_kind(&cloud.key) == "manga";
    let (table, changes) = if manga {
        ("categories", "sync_changes")
    } else {
        ("media_category", "media_sync_changes")
    };
    let id = match target {
        Some(Target::MangaCategory(id)) | Some(Target::MediaCategory(id)) => Some(*id),
        _ => None,
    };
    if cloud.deleted {
        if let Some(id) = id {
            let uuid: Option<String> =
                conn.query_row(&format!("SELECT sync_uuid FROM {table} WHERE _id = ?"), [id], |r| {
                    r.get(0)
                })?;
            conn.execute(&format!("DELETE FROM {table} WHERE _id = ?"), [id])?;
            if let Some(u) = uuid {
                stamp(conn, changes, "category", &u, "deleted", at_device)?;
            }
        }
        return Ok(());
    }
    let name = cloud
        .data
        .get("name")
        .and_then(Value::as_str)
        .map(str::to_string)
        .unwrap_or_else(|| category_display(&HashMap::new(), &cloud.key));
    let owner = if manga { Owner::Manga } else { Owner::Media };
    let id = match id {
        Some(id) => id,
        None => category_id(conn, owner, &name)?,
    };
    conn.execute(&format!("UPDATE {table} SET name = ? WHERE _id = ?"), params![name, id])?;
    if let Some(order) = cloud.data.get("order").and_then(Value::as_i64) {
        conn.execute(
            &format!("UPDATE {table} SET sort = ? WHERE _id = ?"),
            params![order, id],
        )?;
    }
    let uuid: Option<String> = conn.query_row(&format!("SELECT sync_uuid FROM {table} WHERE _id = ?"), [id], |r| {
        r.get(0)
    })?;
    if let Some(u) = uuid {
        stamp(conn, changes, "category", &u, "name", at_device)?;
        stamp(conn, changes, "category", &u, "order", at_device)?;
    }
    Ok(())
}

// ── reconcile ───────────────────────────────────────────────────────────────────────────────

#[derive(Debug, Default, Clone, PartialEq)]
pub struct Reconciled {
    /// This device's rows the cloud doesn't have yet.
    pub push: Vec<Row>,
    /// Cloud rows applied here.
    pub applied: u32,
    pub manga_changed: bool,
    pub media_changed: bool,
}

/// Compares this device with the mirror: newer cloud rows are applied here, newer local rows are returned to be
/// pushed. `offset` is server time minus device time; `now` is device ms.
pub fn reconcile(conn: &mut Connection, offset: i64, now: i64) -> Result<Reconciled> {
    let tx = conn.transaction()?;
    set_suppressed(&tx, true)?;
    let mirror: HashMap<Table, HashMap<String, MirrorRow>> = Table::ALL
        .into_iter()
        .map(|t| Ok((t, load_mirror(&tx, t)?)))
        .collect::<Result<_>>()?;
    let mut local = snapshot(&tx, &mirror)?;
    let renamed = adopt_category_keys(&mut local.categories, &mirror[&Table::Categories]);
    if !renamed.is_empty() {
        for l in local.library.values_mut() {
            if let Some(Value::Array(list)) = l.data.get_mut("categories") {
                for k in list.iter_mut() {
                    if let Some(to) = k.as_str().and_then(|s| renamed.get(s)) {
                        *k = json!(to);
                    }
                }
            }
        }
    }
    let mut out = Reconciled::default();
    let cloud_now = now + offset;

    // Categories first: library rows refer to them.
    for table in [Table::Categories, Table::Library, Table::Progress] {
        let locals = match table {
            Table::Library => &local.library,
            Table::Progress => &local.progress,
            Table::Categories => &local.categories,
        };
        let cloud_rows = &mirror[&table];
        let mut keys: Vec<&String> = locals.keys().chain(cloud_rows.keys()).collect();
        keys.sort();
        keys.dedup();
        for key in keys {
            let here = locals.get(key);
            let cloud = cloud_rows.get(key);
            match (here, cloud) {
                (Some(l), None) => {
                    let at = if l.stamp > 0 { l.stamp + offset } else { cloud_now };
                    out.push.push(Row {
                        table,
                        key: key.clone(),
                        kind: l.kind.clone(),
                        data: Value::Object(l.data.clone()),
                        updated_at: at,
                        deleted: false,
                    });
                }
                (Some(l), Some(c)) => {
                    let mut local_data = l.data.clone();
                    let mut took_history = false;
                    if table == Table::Progress && !c.applied && !c.deleted {
                        // A history time that just arrived and is later than this device's is taken whichever row
                        // wins: history only moves forward. Only a newly pulled row counts, so removing an entry
                        // from History here isn't undone by the cloud's older copy at the next sync.
                        let field = history_field(key);
                        let theirs = n(&c.data, field);
                        if theirs > local_data.get(field).and_then(Value::as_i64).unwrap_or(0) {
                            take_history(&tx, &l.target, theirs)?;
                            local_data.insert(field.into(), json!(theirs));
                            took_history = true;
                            mark_owner(&mut out, owner_of(key));
                        }
                    }
                    let local_data = Value::Object(local_data);
                    if !differs(table, key, &local_data, c, offset) {
                        if !c.applied {
                            set_applied(&tx, table, key)?;
                            out.applied += u32::from(took_history);
                        }
                        continue;
                    }
                    let local_row = Row {
                        table,
                        key: key.clone(),
                        kind: l.kind.clone(),
                        data: local_data.clone(),
                        updated_at: if l.stamp > 0 { l.stamp + offset } else { 0 },
                        deleted: false,
                    };
                    let cloud_row = c.row(table, key);
                    if replaces(Some(&local_row), &cloud_row) {
                        let at_device = c.updated_at - offset;
                        match table {
                            Table::Library => {
                                let (owner, id) = match l.target {
                                    Target::Manga(id) => (Owner::Manga, id),
                                    Target::Media(id) => (Owner::Media, id),
                                    _ => continue,
                                };
                                apply_library(
                                    &tx,
                                    owner,
                                    Some(id),
                                    &cloud_row,
                                    &mirror[&Table::Categories],
                                    at_device,
                                )?;
                                mark_owner(&mut out, owner);
                            }
                            Table::Progress => {
                                let item = keys::split_progress_key(key).map(|(i, _)| i).unwrap_or_default();
                                apply_progress(&tx, &l.target, item, &cloud_row, at_device)?;
                                mark_owner(&mut out, owner_of(key));
                            }
                            Table::Categories => {
                                apply_category(&tx, Some(&l.target), &cloud_row, at_device)?;
                                mark_owner(
                                    &mut out,
                                    if matches!(l.target, Target::MangaCategory(_)) {
                                        Owner::Manga
                                    } else {
                                        Owner::Media
                                    },
                                );
                            }
                        }
                        set_applied(&tx, table, key)?;
                        out.applied += 1;
                    } else {
                        // Unknown fields of the cloud row travel back unchanged.
                        let mut data = c.data.as_object().filter(|_| !c.deleted).cloned().unwrap_or_default();
                        data.extend(local_data.as_object().cloned().unwrap_or_default());
                        if table == Table::Library {
                            merge_external_ids(&mut data, &c.data);
                        }
                        out.push.push(Row {
                            data: Value::Object(data),
                            ..local_row
                        });
                    }
                }
                (None, Some(c)) => {
                    let cloud_row = c.row(table, key);
                    match table {
                        Table::Library => {
                            if !c.applied {
                                if !c.deleted && b(&c.data, "favorite") {
                                    if let Some((owner, _, _)) = keys::parse_item(key) {
                                        let at_device = c.updated_at - offset;
                                        if apply_library(
                                            &tx,
                                            owner,
                                            None,
                                            &cloud_row,
                                            &mirror[&Table::Categories],
                                            at_device,
                                        )? {
                                            mark_owner(&mut out, owner);
                                            out.applied += 1;
                                        }
                                    }
                                }
                                set_applied(&tx, table, key)?;
                            }
                        }
                        // Waits for the chapter or episode to be listed here (applied stays 0).
                        Table::Progress => {
                            if c.deleted && !c.applied {
                                set_applied(&tx, table, key)?;
                            }
                        }
                        Table::Categories => {
                            if c.deleted {
                                if !c.applied {
                                    set_applied(&tx, table, key)?;
                                }
                            } else if locals.contains_key(&local_category_key(key)) {
                                // Another app's per-kind key (`anime:watching`) for a category this device has
                                // under its own (`media:watching`): nothing to create or delete.
                                if !c.applied {
                                    set_applied(&tx, table, key)?;
                                }
                            } else if !c.applied {
                                apply_category(&tx, None, &cloud_row, c.updated_at - offset)?;
                                mark_owner(
                                    &mut out,
                                    if keys::category_kind(key) == "manga" {
                                        Owner::Manga
                                    } else {
                                        Owner::Media
                                    },
                                );
                                set_applied(&tx, table, key)?;
                                out.applied += 1;
                            } else {
                                // Deleted here after it synced: a tombstone.
                                out.push.push(Row {
                                    deleted: true,
                                    updated_at: cloud_now.max(c.updated_at + 1),
                                    ..cloud_row
                                });
                            }
                        }
                    }
                }
                (None, None) => {}
            }
        }
    }
    set_suppressed(&tx, false)?;
    tx.commit()?;
    Ok(out)
}

/// A media category the cloud already has under another app's per-kind key (`anime:airing`) is that row here
/// too, instead of a second `media:airing` copy.
fn adopt_category_keys(
    locals: &mut HashMap<String, Local>,
    cloud: &HashMap<String, MirrorRow>,
) -> HashMap<String, String> {
    let adopt: Vec<(String, String, String)> = locals
        .keys()
        .filter(|k| keys::category_kind(k) == "media" && !cloud.contains_key(*k))
        .filter_map(|k| {
            let name = k.split_once(':')?.1;
            ["anime", "tv", "movie"].iter().find_map(|kind| {
                let other = keys::category(kind, name);
                cloud
                    .get(&other)
                    .filter(|c| !c.deleted)
                    .map(|_| (k.clone(), other, kind.to_string()))
            })
        })
        .collect();
    let mut renamed = HashMap::new();
    for (from, to, kind) in adopt {
        if let Some(mut l) = locals.remove(&from) {
            l.data.insert("kind".into(), json!(kind));
            locals.insert(to.clone(), l);
            renamed.insert(from, to);
        }
    }
    renamed
}

/// The key this device files a cloud category under: manga stays, every media kind is `media`.
fn local_category_key(key: &str) -> String {
    match key.split_once(':') {
        Some(("manga", _)) | None => key.to_string(),
        Some((_, name)) => keys::category("media", name),
    }
}

/// Whose rows a progress key belongs to.
fn owner_of(key: &str) -> Owner {
    if key.starts_with("manga:") {
        Owner::Manga
    } else {
        Owner::Media
    }
}

fn mark_owner(out: &mut Reconciled, owner: Owner) {
    match owner {
        Owner::Manga => out.manga_changed = true,
        Owner::Media => out.media_changed = true,
    }
}

/// External ids are a union: ids only the cloud row has are kept.
fn merge_external_ids(data: &mut Map<String, Value>, cloud: &Value) {
    let Some(theirs) = cloud.get("external_ids").and_then(Value::as_object) else {
        return;
    };
    let mine = data.entry("external_ids").or_insert_with(|| json!({}));
    if let Some(mine) = mine.as_object_mut() {
        for (k, v) in theirs {
            mine.entry(k.clone()).or_insert_with(|| v.clone());
        }
    }
}

// ── titles for recommendations and the feed ──────────────────────────────────────────────────

/// A local title as recommendations and the feed carry it, with its kind (`manga`, `anime`, `movie`, `tv`).
pub fn shared_item(conn: &Connection, owner: Owner, id: i64) -> Result<Option<(String, SharedItem)>> {
    let (sql, media) = match owner {
        Owner::Manga => (format!("{MANGA_TITLE} WHERE _id = ?"), false),
        Owner::Media => (format!("{MEDIA_TITLE} WHERE _id = ?"), true),
    };
    let Some(t) = conn.query_row(&sql, [id], |r| title_row(r, media)).optional()? else {
        return Ok(None);
    };
    let ids = external_ids(conn, owner)?.remove(&t.id).unwrap_or_default();
    let kind = t.kind.clone().unwrap_or_else(|| "manga".into());
    Ok(Some((
        kind,
        SharedItem {
            title: t.title.clone(),
            cover: t.cover.clone().filter(|c| c.starts_with("http")),
            item_key: item_key(owner, &t),
            external_ids: ids,
            source_id: t.source.to_string(),
            url: t.url.clone(),
        },
    )))
}

/// The local title behind an item key: (owner, id, kind).
pub fn find_local(conn: &Connection, key: &str) -> Result<Option<(Owner, i64, String)>> {
    let Some((owner, source, url)) = keys::parse_item(key) else {
        return Ok(None);
    };
    Ok(find_title(conn, owner, source, url)?.map(|t| (owner, t.id, t.kind.unwrap_or_else(|| "manga".into()))))
}

/// A title in the library that is complete and fully read / watched (the feed's "finished").
pub fn is_finished(conn: &Connection, owner: Owner, id: i64) -> Result<bool> {
    let sql = match owner {
        Owner::Manga => {
            "SELECT m.favorite = 1 AND m.status IN (2, 4) AND count(c._id) > 0 AND sum(c.read = 0) = 0 \
             FROM mangas m LEFT JOIN chapters c ON c.manga_id = m._id WHERE m._id = ? GROUP BY m._id"
        }
        Owner::Media => {
            "SELECT m.favorite = 1 AND count(e._id) > 0 AND (CASE WHEN m.kind = 2 THEN sum(e.seen) > 0 \
             ELSE m.status IN (2, 4) AND sum(e.seen = 0) = 0 END) \
             FROM media m LEFT JOIN media_episode e ON e.media_id = m._id WHERE m._id = ? GROUP BY m._id"
        }
    };
    Ok(conn
        .query_row(sql, [id], |r| r.get::<_, Option<bool>>(0))
        .optional()?
        .flatten()
        .unwrap_or(false))
}
