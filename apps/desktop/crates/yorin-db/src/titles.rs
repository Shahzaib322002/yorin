//! `title_alias` (iOS migration `v8-title-alias`, `docs/english-titles.md`): English titles for library series,
//! keyed by the normalised library title and kind ('manga' | 'anime'). A rebuildable cache, never backed up or
//! synced.

use rusqlite::{params, Connection};
use yorin_core::titles::normalise;

use crate::Result;

/// A row of `title_alias`.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct AliasRow {
    pub title_key: String,
    /// 'manga' or 'anime'.
    pub kind: String,
    /// `None`: looked up, none found.
    pub english: Option<String>,
    /// 'anilist', 'mal', 'search' or 'none'.
    pub source: String,
    pub remote_id: Option<i64>,
    pub fetched_at: i64,
}

/// A library series that can have an English title, with its AniList and MAL links.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct Subject {
    pub title: String,
    /// 'manga' or 'anime'.
    pub kind: String,
    pub anilist: Option<i64>,
    pub mal: Option<i64>,
}

fn alias(r: &rusqlite::Row) -> rusqlite::Result<AliasRow> {
    Ok(AliasRow {
        title_key: r.get(0)?,
        kind: r.get(1)?,
        english: r.get(2)?,
        source: r.get(3)?,
        remote_id: r.get(4)?,
        fetched_at: r.get(5)?,
    })
}

const COLUMNS: &str = "title_key, kind, english, source, remote_id, fetched_at";

/// Every row (with or without an English title).
pub fn all(conn: &Connection) -> Result<Vec<AliasRow>> {
    let mut stmt = conn.prepare(&format!("SELECT {COLUMNS} FROM title_alias"))?;
    let rows = stmt.query_map([], alias)?.collect::<rusqlite::Result<Vec<_>>>()?;
    Ok(rows)
}

/// The rows that have an English title (what the UI needs).
pub fn with_english(conn: &Connection) -> Result<Vec<AliasRow>> {
    let mut stmt = conn.prepare(&format!(
        "SELECT {COLUMNS} FROM title_alias WHERE english IS NOT NULL ORDER BY kind, title_key"
    ))?;
    let rows = stmt.query_map([], alias)?.collect::<rusqlite::Result<Vec<_>>>()?;
    Ok(rows)
}

/// Inserts or replaces rows, in one transaction.
pub fn save(conn: &Connection, rows: &[AliasRow]) -> Result<()> {
    if rows.is_empty() {
        return Ok(());
    }
    let tx = conn.unchecked_transaction()?;
    {
        let mut stmt = tx.prepare(&format!(
            "INSERT OR REPLACE INTO title_alias({COLUMNS}) VALUES (?1, ?2, ?3, ?4, ?5, ?6)"
        ))?;
        for r in rows {
            stmt.execute(params![
                r.title_key,
                r.kind,
                r.english,
                r.source,
                r.remote_id,
                r.fetched_at
            ])?;
        }
    }
    tx.commit()?;
    Ok(())
}

/// The library titles (`mangas.title` or `media.title`, by `kind`) whose cached English title contains `query` after
/// normalising, so a search finds a series by either name.
pub fn titles_matching_english(conn: &Connection, kind: &str, query: &str) -> Result<Vec<String>> {
    let q = normalise(query);
    if q.is_empty() {
        return Ok(vec![]);
    }
    let mut stmt =
        conn.prepare("SELECT title_key, english FROM title_alias WHERE kind = ?1 AND english IS NOT NULL")?;
    let keys: std::collections::HashSet<String> = stmt
        .query_map([kind], |r| Ok((r.get::<_, String>(0)?, r.get::<_, String>(1)?)))?
        .filter_map(|r| r.ok())
        .filter(|(_, en)| normalise(en).contains(&q))
        .map(|(key, _)| key)
        .collect();
    if keys.is_empty() {
        return Ok(vec![]);
    }
    let sql = if kind == "manga" {
        "SELECT DISTINCT title FROM mangas"
    } else {
        "SELECT DISTINCT title FROM media WHERE kind = 0"
    };
    let mut stmt = conn.prepare(sql)?;
    let titles = stmt
        .query_map([], |r| r.get::<_, String>(0))?
        .filter_map(|r| r.ok())
        .filter(|t| keys.contains(&normalise(t)))
        .collect();
    Ok(titles)
}

/// Favourite manga without a custom title and favourite anime, with their AniList and MAL links (tracker links
/// first, then the anime's matched external ids). iOS `titleAliasSubjects()`.
pub fn subjects(conn: &Connection) -> Result<Vec<Subject>> {
    let mut out = Vec::new();
    let mut stmt = conn.prepare(
        "SELECT m.title,
            (SELECT remote_id FROM manga_sync s WHERE s.manga_id = m._id AND s.sync_id = 2 AND s.remote_id > 0),
            (SELECT remote_id FROM manga_sync s WHERE s.manga_id = m._id AND s.sync_id = 1 AND s.remote_id > 0)
         FROM mangas m
         WHERE m.favorite = 1
           AND NOT EXISTS (SELECT 1 FROM manga_custom_info c WHERE c.manga_id = m._id AND c.title IS NOT NULL)",
    )?;
    let manga = stmt.query_map([], |r| {
        Ok(Subject {
            title: r.get(0)?,
            kind: "manga".into(),
            anilist: r.get(1)?,
            mal: r.get(2)?,
        })
    })?;
    for s in manga {
        out.push(s?);
    }
    let mut stmt = conn.prepare(
        "SELECT m.title,
            COALESCE(
              (SELECT remote_id FROM media_track t WHERE t.media_id = m._id AND t.tracker_id = 2 AND t.remote_id > 0),
              (SELECT CAST(value AS INTEGER) FROM media_external_id e WHERE e.media_id = m._id AND e.provider = 'anilist')),
            COALESCE(
              (SELECT remote_id FROM media_track t WHERE t.media_id = m._id AND t.tracker_id = 1 AND t.remote_id > 0),
              (SELECT CAST(value AS INTEGER) FROM media_external_id e WHERE e.media_id = m._id AND e.provider = 'mal'))
         FROM media m
         WHERE m.favorite = 1 AND m.kind = 0",
    )?;
    let anime = stmt.query_map([], |r| {
        Ok(Subject {
            title: r.get(0)?,
            kind: "anime".into(),
            anilist: r.get(1)?,
            mal: r.get(2)?,
        })
    })?;
    for s in anime {
        out.push(s?);
    }
    Ok(out)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn saves_and_lists() {
        let conn = crate::open_in_memory().unwrap();
        let row = AliasRow {
            title_key: "kaguya sama wa kokurasetai".into(),
            kind: "manga".into(),
            english: Some("Kaguya-sama: Love Is War".into()),
            source: "search".into(),
            remote_id: Some(1),
            fetched_at: 5,
        };
        let none = AliasRow {
            title_key: "frieren".into(),
            kind: "anime".into(),
            english: None,
            source: "none".into(),
            remote_id: None,
            fetched_at: 5,
        };
        save(&conn, &[row.clone(), none.clone()]).unwrap();
        assert_eq!(with_english(&conn).unwrap(), vec![row.clone()]);
        assert_eq!(all(&conn).unwrap().len(), 2);
        let replaced = AliasRow { fetched_at: 9, ..none };
        save(&conn, std::slice::from_ref(&replaced)).unwrap();
        assert_eq!(all(&conn).unwrap().len(), 2);
        assert!(all(&conn).unwrap().contains(&replaced));
    }

    #[test]
    fn subjects_are_library_manga_and_anime_with_links() {
        let conn = crate::open_in_memory().unwrap();
        conn.execute_batch(
            "INSERT INTO mangas(_id, source, url, title, status, favorite, initialized, viewer, hideTitle, chapter_flags)
               VALUES (1, 2, '/a', 'Berserk', 0, 1, 1, 0, 0, 0),
                      (2, 2, '/b', 'Not in library', 0, 0, 1, 0, 0, 0);
             INSERT INTO manga_sync(manga_id, sync_id, remote_id, title, last_chapter_read, total_chapters, status,
               score, remote_url, start_date, finish_date) VALUES (1, 2, 30002, 'Berserk', 0, 0, 1, 0, '', 0, 0);
             INSERT INTO media(_id, kind, source_id, url, title, favorite) VALUES
               (10, 0, 1, '/x', 'Frieren', 1), (11, 2, 1, '/y', 'Dune', 1);
             INSERT INTO media_external_id(media_id, provider, value) VALUES (10, 'mal', '52991');",
        )
        .unwrap();
        save(
            &conn,
            &[AliasRow {
                title_key: "berserk".into(),
                kind: "manga".into(),
                english: Some("Black Swordsman".into()),
                source: "anilist".into(),
                remote_id: Some(30002),
                fetched_at: 1,
            }],
        )
        .unwrap();
        assert_eq!(
            titles_matching_english(&conn, "manga", "swords").unwrap(),
            vec!["Berserk"]
        );
        assert!(titles_matching_english(&conn, "anime", "swords").unwrap().is_empty());
        assert!(titles_matching_english(&conn, "manga", " : ").unwrap().is_empty());
        let mut got = subjects(&conn).unwrap();
        got.sort_by(|a, b| a.title.cmp(&b.title));
        assert_eq!(
            got,
            vec![
                Subject {
                    title: "Berserk".into(),
                    kind: "manga".into(),
                    anilist: Some(30002),
                    mal: None
                },
                Subject {
                    title: "Frieren".into(),
                    kind: "anime".into(),
                    anilist: None,
                    mal: Some(52991)
                },
            ]
        );
    }
}
