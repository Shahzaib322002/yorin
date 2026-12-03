//! The manga repository: the queries behind the library, manga page, reader, history and updates. Ports of the
//! iOS `AppDatabase` (+Recents) queries over the same tables, so both apps read and write a file the same way.
//!
//! Types derive `specta::Type` and serialise camelCase: they cross IPC unchanged (`src/lib/api/types.ts`).
//! Row ids are `u32` and times `f64` (Unix ms) so TypeScript gets plain numbers; source ids are strings.

use rusqlite::{params, Connection, OptionalExtension, Row};
use serde::{Deserialize, Serialize};
use specta::Type;

use crate::Result;

pub fn now_ms() -> i64 {
    std::time::SystemTime::now()
        .duration_since(std::time::UNIX_EPOCH)
        .map(|d| d.as_millis() as i64)
        .unwrap_or(0)
}

/// What a source returned for a manga (the SDK's `SManga`).
#[derive(Debug, Clone, Default, PartialEq)]
pub struct NetworkManga {
    pub url: String,
    pub title: String,
    pub artist: Option<String>,
    pub author: Option<String>,
    pub description: Option<String>,
    pub genre: Option<String>,
    pub status: i32,
    pub thumbnail_url: Option<String>,
    pub update_strategy: i32,
}

/// What a source returned for a chapter (the SDK's `SChapter`).
#[derive(Debug, Clone, Default, PartialEq)]
pub struct NetworkChapter {
    pub url: String,
    pub name: String,
    pub date_upload: i64,
    pub chapter_number: f32,
    pub scanlator: Option<String>,
}

#[derive(Debug, Clone, Serialize, Deserialize, Type, PartialEq)]
#[serde(rename_all = "camelCase")]
pub struct MangaRow {
    pub id: u32,
    pub source_id: String,
    pub url: String,
    pub title: String,
    pub author: Option<String>,
    pub artist: Option<String>,
    pub description: Option<String>,
    pub genre: Option<String>,
    pub status: i32,
    pub thumbnail_url: Option<String>,
    pub favorite: bool,
    pub initialized: bool,
    pub last_update: Option<f64>,
    pub date_added: Option<f64>,
    pub filtered_scanlators: Option<String>,
}

const MANGA_COLS: &str = "m._id, m.source, m.url, m.title, m.author, m.artist, m.description, m.genre, m.status, \
     m.thumbnail_url, m.favorite, m.initialized, m.last_update, m.date_added, m.filtered_scanlators";

fn manga_row(r: &Row<'_>, o: usize) -> rusqlite::Result<MangaRow> {
    Ok(MangaRow {
        id: r.get::<_, i64>(o)? as u32,
        source_id: r.get::<_, i64>(o + 1)?.to_string(),
        url: r.get(o + 2)?,
        title: r.get(o + 3)?,
        author: r.get(o + 4)?,
        artist: r.get(o + 5)?,
        description: r.get(o + 6)?,
        genre: r.get(o + 7)?,
        status: r.get(o + 8)?,
        thumbnail_url: r.get(o + 9)?,
        favorite: r.get::<_, i64>(o + 10)? != 0,
        initialized: r.get(o + 11)?,
        last_update: r.get::<_, Option<i64>>(o + 12)?.map(|v| v as f64),
        date_added: r.get::<_, Option<i64>>(o + 13)?.map(|v| v as f64),
        filtered_scanlators: r.get(o + 14)?,
    })
}

#[derive(Debug, Clone, Serialize, Deserialize, Type, PartialEq)]
#[serde(rename_all = "camelCase")]
pub struct ChapterRow {
    pub id: u32,
    pub manga_id: u32,
    pub url: String,
    pub name: String,
    pub scanlator: Option<String>,
    pub read: bool,
    pub bookmark: bool,
    pub last_page_read: i32,
    pub pages_left: i32,
    pub chapter_number: f64,
    pub source_order: i32,
    pub date_upload: f64,
    pub date_fetch: f64,
}

const CHAPTER_COLS: &str = "c._id, c.manga_id, c.url, c.name, c.scanlator, c.read, c.bookmark, c.last_page_read, \
     c.pages_left, c.chapter_number, c.source_order, c.date_upload, c.date_fetch";

fn chapter_row(r: &Row<'_>, o: usize) -> rusqlite::Result<ChapterRow> {
    Ok(ChapterRow {
        id: r.get::<_, i64>(o)? as u32,
        manga_id: r.get::<_, i64>(o + 1)? as u32,
        url: r.get(o + 2)?,
        name: r.get(o + 3)?,
        scanlator: r.get(o + 4)?,
        read: r.get(o + 5)?,
        bookmark: r.get(o + 6)?,
        last_page_read: r.get(o + 7)?,
        pages_left: r.get(o + 8)?,
        chapter_number: r.get(o + 9)?,
        source_order: r.get(o + 10)?,
        date_upload: r.get::<_, i64>(o + 11)? as f64,
        date_fetch: r.get::<_, i64>(o + 12)? as f64,
    })
}

// MARK: manga

pub fn manga(conn: &Connection, id: i64) -> Result<Option<MangaRow>> {
    Ok(conn
        .query_row(
            &format!("SELECT {MANGA_COLS} FROM mangas m WHERE m._id = ?"),
            [id],
            |r| manga_row(r, 0),
        )
        .optional()?)
}

pub fn manga_by_url(conn: &Connection, source: i64, url: &str) -> Result<Option<MangaRow>> {
    Ok(conn
        .query_row(
            &format!("SELECT {MANGA_COLS} FROM mangas m WHERE m.url = ? AND m.source = ?"),
            params![url, source],
            |r| manga_row(r, 0),
        )
        .optional()?)
}

/// J2K's `networkToLocalManga`: the stored manga for a listing entry, inserted if new; a known manga keeps its
/// data, except that a missing thumbnail is filled in.
pub fn network_to_local(conn: &Connection, source: i64, m: &NetworkManga) -> Result<MangaRow> {
    if let Some(stored) = manga_by_url(conn, source, &m.url)? {
        if !stored.favorite && stored.thumbnail_url.is_none() && m.thumbnail_url.is_some() {
            conn.execute(
                "UPDATE mangas SET thumbnail_url = ? WHERE _id = ?",
                params![m.thumbnail_url, stored.id],
            )?;
            return Ok(MangaRow {
                thumbnail_url: m.thumbnail_url.clone(),
                ..stored
            });
        }
        return Ok(stored);
    }
    conn.execute(
        "INSERT INTO mangas (source, url, artist, author, description, genre, title, status, thumbnail_url, favorite, \
         last_update, initialized, viewer, hideTitle, chapter_flags, date_added, filtered_scanlators, update_strategy) \
         VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, 0, 0, 0, 0, 0, 0, 0, NULL, ?)",
        params![
            source,
            m.url,
            m.artist,
            m.author,
            m.description,
            m.genre,
            m.title,
            m.status,
            m.thumbnail_url,
            m.update_strategy
        ],
    )?;
    let id = conn.last_insert_rowid();
    Ok(manga(conn, id)?.expect("inserted manga"))
}

/// Stores the details a source returned (fields it left out keep their value), marks the manga initialized.
pub fn update_details(conn: &Connection, id: i64, m: &NetworkManga) -> Result<()> {
    conn.execute(
        "UPDATE mangas SET title = CASE WHEN ?1 = '' THEN title ELSE ?1 END, \
         author = COALESCE(?2, author), artist = COALESCE(?3, artist), description = COALESCE(?4, description), \
         genre = COALESCE(?5, genre), status = ?6, thumbnail_url = COALESCE(?7, thumbnail_url), \
         update_strategy = ?8, initialized = 1 WHERE _id = ?9",
        params![
            m.title,
            m.author,
            m.artist,
            m.description,
            m.genre,
            m.status,
            m.thumbnail_url,
            m.update_strategy,
            id
        ],
    )?;
    Ok(())
}

/// Adds to or removes from the library. Adding stamps `date_added`; categories are replaced (0 = default).
pub fn set_favorite(conn: &Connection, id: i64, favorite: bool, categories: &[i64]) -> Result<()> {
    if favorite {
        conn.execute(
            "UPDATE mangas SET favorite = 1, date_added = ? WHERE _id = ?",
            params![now_ms(), id],
        )?;
    } else {
        conn.execute("UPDATE mangas SET favorite = 0 WHERE _id = ?", [id])?;
    }
    conn.execute("DELETE FROM mangas_categories WHERE manga_id = ?", [id])?;
    if favorite {
        for c in categories.iter().filter(|c| **c != 0) {
            conn.execute(
                "INSERT INTO mangas_categories (manga_id, category_id) VALUES (?, ?)",
                params![id, c],
            )?;
        }
    }
    Ok(())
}

pub fn category_ids(conn: &Connection, manga_id: i64) -> Result<Vec<u32>> {
    let mut stmt = conn.prepare("SELECT category_id FROM mangas_categories WHERE manga_id = ? ORDER BY category_id")?;
    let ids = stmt.query_map([manga_id], |r| r.get::<_, i64>(0).map(|v| v as u32))?;
    Ok(ids.collect::<rusqlite::Result<_>>()?)
}

// MARK: library

#[derive(Debug, Clone, Serialize, Deserialize, Type, PartialEq)]
#[serde(rename_all = "camelCase")]
pub struct LibraryEntry {
    pub id: u32,
    pub source_id: String,
    pub source_name: String,
    pub title: String,
    pub author: Option<String>,
    pub thumbnail_url: Option<String>,
    pub status: i32,
    pub unread: u32,
    pub read_count: u32,
    pub bookmarks: u32,
    pub total: u32,
    pub last_read: f64,
    pub latest_fetch: f64,
    pub date_added: f64,
    pub last_update: f64,
    pub category_ids: Vec<u32>,
}

/// The iOS `librarySQL`: favourites with unread (scanlator filter applied), read, bookmark and total counts.
pub fn library(conn: &Connection) -> Result<Vec<LibraryEntry>> {
    let mut stmt = conn.prepare(
        "SELECT m._id, m.source, COALESCE(s.name, ''), m.title, m.author, m.thumbnail_url, m.status, \
         (SELECT COUNT(*) FROM chapters c WHERE c.manga_id = m._id AND c.read = 0 \
            AND COALESCE(instr(m.filtered_scanlators, '[' || c.scanlator || ']'), 0) = 0), \
         (SELECT COUNT(*) FROM chapters c WHERE c.manga_id = m._id AND c.read = 1), \
         (SELECT COUNT(*) FROM chapters c WHERE c.manga_id = m._id AND c.bookmark = 1), \
         (SELECT COUNT(*) FROM chapters c WHERE c.manga_id = m._id), \
         (SELECT MAX(h.history_last_read) FROM history h JOIN chapters c ON c._id = h.history_chapter_id \
            WHERE c.manga_id = m._id), \
         (SELECT MAX(c.date_fetch) FROM chapters c WHERE c.manga_id = m._id), \
         COALESCE(m.date_added, 0), COALESCE(m.last_update, 0), \
         (SELECT GROUP_CONCAT(mc.category_id) FROM mangas_categories mc WHERE mc.manga_id = m._id) \
         FROM mangas m LEFT JOIN sources s ON s._id = m.source WHERE m.favorite = 1 ORDER BY m.title COLLATE NOCASE",
    )?;
    let rows = stmt.query_map([], |r| {
        let cats: Option<String> = r.get(15)?;
        Ok(LibraryEntry {
            id: r.get::<_, i64>(0)? as u32,
            source_id: r.get::<_, i64>(1)?.to_string(),
            source_name: r.get(2)?,
            title: r.get(3)?,
            author: r.get(4)?,
            thumbnail_url: r.get(5)?,
            status: r.get(6)?,
            unread: r.get(7)?,
            read_count: r.get(8)?,
            bookmarks: r.get(9)?,
            total: r.get(10)?,
            last_read: r.get::<_, Option<i64>>(11)?.unwrap_or(0) as f64,
            latest_fetch: r.get::<_, Option<i64>>(12)?.unwrap_or(0) as f64,
            date_added: r.get::<_, i64>(13)? as f64,
            last_update: r.get::<_, i64>(14)? as f64,
            category_ids: cats
                .unwrap_or_default()
                .split(',')
                .filter_map(|v| v.parse().ok())
                .collect(),
        })
    })?;
    Ok(rows.collect::<rusqlite::Result<_>>()?)
}

/// Full-text search over the library (title, author, artist, genre, description), best match first. Each word is
/// a prefix query, so search-as-you-type works.
pub fn search_library(conn: &Connection, query: &str) -> Result<Vec<u32>> {
    let terms: Vec<String> = query
        .split(|c: char| !c.is_alphanumeric())
        .filter(|t| !t.is_empty())
        .map(|t| format!("\"{}\"*", t.replace('"', "")))
        .collect();
    if terms.is_empty() {
        return Ok(vec![]);
    }
    let mut stmt = conn.prepare(
        "SELECT m._id FROM desktop_library_fts f JOIN mangas m ON m._id = f.rowid \
         WHERE desktop_library_fts MATCH ? AND m.favorite = 1 ORDER BY bm25(desktop_library_fts, 10.0, 4.0, 4.0, 2.0, 1.0)",
    )?;
    let ids = stmt.query_map([terms.join(" ")], |r| r.get::<_, i64>(0).map(|v| v as u32))?;
    Ok(ids.collect::<rusqlite::Result<_>>()?)
}

pub fn remove_from_library(conn: &Connection, ids: &[i64]) -> Result<()> {
    for id in ids {
        set_favorite(conn, *id, false, &[])?;
    }
    Ok(())
}

// MARK: categories

#[derive(Debug, Clone, Serialize, Deserialize, Type, PartialEq)]
#[serde(rename_all = "camelCase")]
pub struct Category {
    pub id: u32,
    pub name: String,
    pub sort: i32,
    pub flags: i32,
}

pub fn categories(conn: &Connection) -> Result<Vec<Category>> {
    let mut stmt = conn.prepare("SELECT _id, name, sort, flags FROM categories ORDER BY sort, _id")?;
    let rows = stmt.query_map([], |r| {
        Ok(Category {
            id: r.get::<_, i64>(0)? as u32,
            name: r.get(1)?,
            sort: r.get(2)?,
            flags: r.get(3)?,
        })
    })?;
    Ok(rows.collect::<rusqlite::Result<_>>()?)
}

pub fn create_category(conn: &Connection, name: &str) -> Result<Category> {
    let sort: i32 = conn.query_row("SELECT COALESCE(MAX(sort), 0) + 1 FROM categories", [], |r| r.get(0))?;
    conn.execute(
        "INSERT INTO categories (name, sort, flags, manga_order) VALUES (?, ?, 0, '')",
        params![name, sort],
    )?;
    Ok(Category {
        id: conn.last_insert_rowid() as u32,
        name: name.into(),
        sort,
        flags: 0,
    })
}

pub fn rename_category(conn: &Connection, id: i64, name: &str) -> Result<()> {
    conn.execute("UPDATE categories SET name = ? WHERE _id = ?", params![name, id])?;
    Ok(())
}

pub fn delete_category(conn: &Connection, id: i64) -> Result<()> {
    conn.execute("DELETE FROM categories WHERE _id = ?", [id])?;
    Ok(())
}

pub fn reorder_categories(conn: &Connection, ids: &[i64]) -> Result<()> {
    for (i, id) in ids.iter().enumerate() {
        conn.execute(
            "UPDATE categories SET sort = ? WHERE _id = ?",
            params![i as i64 + 1, id],
        )?;
    }
    Ok(())
}

/// Replaces the categories of each manga (an empty list = the default category).
pub fn set_categories(conn: &Connection, manga_ids: &[i64], category_ids: &[i64]) -> Result<()> {
    for m in manga_ids {
        conn.execute("DELETE FROM mangas_categories WHERE manga_id = ?", [m])?;
        for c in category_ids.iter().filter(|c| **c != 0) {
            conn.execute(
                "INSERT INTO mangas_categories (manga_id, category_id) VALUES (?, ?)",
                params![m, c],
            )?;
        }
    }
    Ok(())
}

// MARK: chapters

pub fn chapters(conn: &Connection, manga_id: i64) -> Result<Vec<ChapterRow>> {
    let mut stmt = conn.prepare(&format!(
        "SELECT {CHAPTER_COLS} FROM chapters c WHERE c.manga_id = ? ORDER BY c.source_order"
    ))?;
    let rows = stmt.query_map([manga_id], |r| chapter_row(r, 0))?;
    Ok(rows.collect::<rusqlite::Result<_>>()?)
}

pub fn chapter(conn: &Connection, id: i64) -> Result<Option<ChapterRow>> {
    Ok(conn
        .query_row(
            &format!("SELECT {CHAPTER_COLS} FROM chapters c WHERE c._id = ?"),
            [id],
            |r| chapter_row(r, 0),
        )
        .optional()?)
}

/// Merges a source's chapter list into the database: J2K's `syncChaptersWithSource` as iOS ports it
/// (`ChapterSyncPlan`). New chapters are inserted, changed ones updated, missing ones deleted, numbers
/// recognised, and a chapter re-uploaded under a new URL keeps the read state and fetch date of the one it
/// replaces. Returns the number of chapters new to the user.
pub fn sync_chapters(conn: &mut Connection, manga: &MangaRow, incoming: &[NetworkChapter], now: i64) -> Result<usize> {
    let tx = conn.transaction()?;
    let manga_id = manga.id as i64;
    let stored = chapters(&tx, manga_id)?;
    let mut seen = std::collections::HashSet::new();
    struct New {
        url: String,
        name: String,
        scanlator: Option<String>,
        number: f64,
        order: i32,
        upload: i64,
        read: bool,
        fetch: i64,
        readded: bool,
    }
    let mut records: Vec<New> = incoming
        .iter()
        .filter(|c| seen.insert(c.url.clone()))
        .enumerate()
        .map(|(i, c)| {
            let name = yorin_core::chapters::sanitize_chapter_name(&c.name, &manga.title);
            let number = yorin_core::chapters::parse_chapter_number(&name, &manga.title, c.chapter_number) as f64;
            New {
                url: c.url.clone(),
                name,
                scanlator: c.scanlator.clone(),
                number,
                order: i as i32,
                upload: c.date_upload,
                read: false,
                fetch: 0,
                readded: false,
            }
        })
        .collect();
    let by_url: std::collections::HashMap<&str, &ChapterRow> = stored.iter().map(|c| (c.url.as_str(), c)).collect();
    let incoming_urls: std::collections::HashSet<&str> = records.iter().map(|r| r.url.as_str()).collect();
    let to_delete: Vec<&ChapterRow> = stored
        .iter()
        .filter(|c| !incoming_urls.contains(c.url.as_str()))
        .collect();
    let mut changed = 0usize;
    let mut to_add: Vec<usize> = vec![];
    for (i, r) in records.iter().enumerate() {
        match by_url.get(r.url.as_str()) {
            Some(existing) => {
                if existing.scanlator != r.scanlator
                    || existing.name != r.name
                    || existing.date_upload as i64 != r.upload
                    || existing.chapter_number != r.number
                    || existing.source_order != r.order
                {
                    tx.execute(
                        "UPDATE chapters SET scanlator = ?, name = ?, date_upload = ?, chapter_number = ?, source_order = ? \
                         WHERE _id = ?",
                        params![r.scanlator, r.name, r.upload, r.number, r.order, existing.id],
                    )?;
                    changed += 1;
                }
            }
            None => to_add.push(i),
        }
    }
    if to_add.is_empty() && changed == 0 && to_delete.is_empty() {
        let newest: Option<i64> = tx.query_row(
            "SELECT MAX(date_upload) FROM chapters WHERE manga_id = ?",
            [manga_id],
            |r| r.get(0),
        )?;
        if let Some(n) = newest.filter(|n| *n != 0) {
            tx.execute("UPDATE mangas SET last_update = ? WHERE _id = ?", params![n, manga_id])?;
        }
        tx.commit()?;
        return Ok(0);
    }
    // Fetch dates go up from the oldest new chapter, so sorting by fetch date keeps source order.
    let recognized = |n: f64| n >= 0.0;
    for (fetch, &i) in (now..).zip(to_add.iter().rev()) {
        let r = &mut records[i];
        r.fetch = fetch;
        if !recognized(r.number) {
            continue;
        }
        let same: Vec<&&ChapterRow> = to_delete.iter().filter(|d| d.chapter_number == r.number).collect();
        if same.is_empty() {
            continue;
        }
        if same.iter().any(|d| d.read) {
            r.read = true;
        }
        if let Some(orig) = same.iter().min_by(|a, b| a.date_fetch.total_cmp(&b.date_fetch)) {
            r.fetch = orig.date_fetch as i64;
        }
        r.readded = true;
    }
    for d in &to_delete {
        tx.execute("DELETE FROM chapters WHERE _id = ?", [d.id])?;
    }
    let mut added = 0;
    for &i in &to_add {
        let r = &records[i];
        tx.execute(
            "INSERT INTO chapters (manga_id, url, name, scanlator, read, bookmark, last_page_read, pages_left, \
             chapter_number, source_order, date_fetch, date_upload) VALUES (?, ?, ?, ?, ?, 0, 0, 0, ?, ?, ?, ?)",
            params![
                manga_id,
                r.url,
                r.name,
                r.scanlator,
                r.read,
                r.number,
                r.order,
                r.fetch,
                r.upload
            ],
        )?;
        if !r.readded {
            added += 1;
        }
    }
    let newest: Option<i64> = tx.query_row(
        "SELECT MAX(date_upload) FROM chapters WHERE manga_id = ?",
        [manga_id],
        |r| r.get(0),
    )?;
    match newest.filter(|n| *n != 0) {
        Some(n) => tx.execute("UPDATE mangas SET last_update = ? WHERE _id = ?", params![n, manga_id])?,
        None if !to_add.is_empty() => tx.execute(
            "UPDATE mangas SET last_update = ? WHERE _id = ?",
            params![now, manga_id],
        )?,
        None => 0,
    };
    tx.commit()?;
    Ok(added)
}

/// Marks chapters read or unread; unread chapters lose their progress (J2K). Read ones are logged as finished.
pub fn set_read(conn: &Connection, ids: &[i64], read: bool) -> Result<()> {
    let now = now_ms();
    for id in ids {
        if read {
            conn.execute("UPDATE chapters SET read = 1 WHERE _id = ?", [id])?;
            log_finish(conn, *id, now)?;
        } else {
            conn.execute(
                "UPDATE chapters SET read = 0, last_page_read = 0, pages_left = 0 WHERE _id = ?",
                [id],
            )?;
        }
    }
    Ok(())
}

pub fn set_bookmark(conn: &Connection, ids: &[i64], bookmark: bool) -> Result<()> {
    for id in ids {
        conn.execute("UPDATE chapters SET bookmark = ? WHERE _id = ?", params![bookmark, id])?;
    }
    Ok(())
}

/// Marks every chapter after this one in source order (older chapters) read.
pub fn mark_previous_read(conn: &Connection, chapter_id: i64) -> Result<()> {
    let Some(c) = chapter(conn, chapter_id)? else {
        return Ok(());
    };
    let mut stmt = conn.prepare("SELECT _id FROM chapters WHERE manga_id = ? AND source_order > ? AND read = 0")?;
    let ids: Vec<i64> = stmt
        .query_map(params![c.manga_id, c.source_order], |r| r.get(0))?
        .collect::<rusqlite::Result<_>>()?;
    set_read(conn, &ids, true)
}

/// The habits log (`chapter_finishes` once per chapter, plus `reading_days`), as iOS `HabitsSchema.logFinishes`.
fn log_finish(conn: &Connection, chapter_id: i64, at: i64) -> Result<bool> {
    let n = conn.execute(
        "INSERT OR IGNORE INTO chapter_finishes (chapter_id, manga_id, finished_at) \
         SELECT _id, manga_id, ? FROM chapters WHERE _id = ?",
        params![at, chapter_id],
    )?;
    Ok(n > 0)
}

/// Reader progress; a chapter read to its end becomes read (never unread) and is logged as finished.
pub fn set_progress(conn: &Connection, chapter_id: i64, last_page: i32, pages_left: i32, read: bool) -> Result<()> {
    conn.execute(
        "UPDATE chapters SET last_page_read = ?, pages_left = ?, read = (read OR ?) WHERE _id = ?",
        params![last_page, pages_left, read, chapter_id],
    )?;
    if read {
        log_finish(conn, chapter_id, now_ms())?;
    }
    Ok(())
}

pub fn page_bookmarks(conn: &Connection, chapter_id: i64) -> Result<Vec<i32>> {
    let mut stmt = conn.prepare("SELECT page FROM desktop_page_bookmark WHERE chapter_id = ? ORDER BY page")?;
    let rows = stmt.query_map([chapter_id], |r| r.get(0))?;
    Ok(rows.collect::<rusqlite::Result<_>>()?)
}

pub fn set_page_bookmarks(conn: &Connection, chapter_id: i64, pages: &[i32]) -> Result<()> {
    conn.execute("DELETE FROM desktop_page_bookmark WHERE chapter_id = ?", [chapter_id])?;
    for p in pages {
        conn.execute(
            "INSERT OR IGNORE INTO desktop_page_bookmark (chapter_id, page) VALUES (?, ?)",
            params![chapter_id, p],
        )?;
    }
    Ok(())
}

// MARK: history

#[derive(Debug, Clone, Serialize, Deserialize, Type, PartialEq)]
#[serde(rename_all = "camelCase")]
pub struct HistoryEntry {
    pub chapter_id: u32,
    pub manga_id: u32,
    pub manga_title: String,
    pub thumbnail_url: Option<String>,
    pub chapter_name: String,
    pub chapter_number: f64,
    pub last_page_read: i32,
    pub last_read: f64,
}

/// Upserts the history row for a chapter; `time_read` accumulates.
pub fn record_read(conn: &Connection, chapter_id: i64, at: i64, time_read: i64) -> Result<()> {
    conn.execute(
        "INSERT INTO history (history_chapter_id, history_last_read, history_time_read) VALUES (?, ?, ?) \
         ON CONFLICT(history_chapter_id) DO UPDATE SET history_last_read = excluded.history_last_read, \
         history_time_read = COALESCE(history_time_read, 0) + excluded.history_time_read",
        params![chapter_id, at, time_read],
    )?;
    let day = day_of(at);
    conn.execute(
        "INSERT INTO reading_days (day, time_read) VALUES (?, ?) \
         ON CONFLICT(day) DO UPDATE SET time_read = time_read + excluded.time_read",
        params![day, time_read],
    )?;
    Ok(())
}

fn day_of(ms: i64) -> String {
    // UTC day key (yyyy-MM-dd) from days since the epoch (civil-from-days).
    let days = ms.div_euclid(86_400_000);
    let z = days + 719_468;
    let era = z.div_euclid(146_097);
    let doe = z - era * 146_097;
    let yoe = (doe - doe / 1460 + doe / 36524 - doe / 146_096) / 365;
    let doy = doe - (365 * yoe + yoe / 4 - yoe / 100);
    let mp = (5 * doy + 2) / 153;
    let d = doy - (153 * mp + 2) / 5 + 1;
    let m = if mp < 10 { mp + 3 } else { mp - 9 };
    let y = yoe + era * 400 + i64::from(m <= 2);
    format!("{y:04}-{m:02}-{d:02}")
}

/// The latest read chapter per manga, newest first (iOS `recentHistory`), optionally filtered by title.
pub fn history(conn: &Connection, limit: i64, offset: i64, query: &str) -> Result<Vec<HistoryEntry>> {
    // A search also finds series by their cached English title (`title_alias`).
    let english = if query.is_empty() {
        vec![]
    } else {
        crate::titles::titles_matching_english(conn, "manga", query)?
    };
    let also: String = (0..english.len()).map(|i| format!(", ?{}", i + 4)).collect();
    let mut stmt = conn.prepare(&format!(
        "SELECT c._id, m._id, m.title, m.thumbnail_url, c.name, c.chapter_number, c.last_page_read, h.history_last_read \
         FROM history h JOIN chapters c ON c._id = h.history_chapter_id JOIN mangas m ON m._id = c.manga_id \
         WHERE h.history_last_read = (SELECT MAX(h2.history_last_read) FROM history h2 \
            JOIN chapters c2 ON c2._id = h2.history_chapter_id WHERE c2.manga_id = c.manga_id) \
         AND h.history_last_read > 0 AND (?1 = '' OR m.title LIKE '%' || ?1 || '%' OR m.title IN (NULL{also})) \
         ORDER BY h.history_last_read DESC LIMIT ?2 OFFSET ?3",
    ))?;
    let mut args: Vec<rusqlite::types::Value> = vec![query.to_string().into(), limit.into(), offset.into()];
    args.extend(english.into_iter().map(rusqlite::types::Value::from));
    let rows = stmt.query_map(rusqlite::params_from_iter(args), |r| {
        Ok(HistoryEntry {
            chapter_id: r.get::<_, i64>(0)? as u32,
            manga_id: r.get::<_, i64>(1)? as u32,
            manga_title: r.get(2)?,
            thumbnail_url: r.get(3)?,
            chapter_name: r.get(4)?,
            chapter_number: r.get(5)?,
            last_page_read: r.get(6)?,
            last_read: r.get::<_, i64>(7)? as f64,
        })
    })?;
    Ok(rows.collect::<rusqlite::Result<_>>()?)
}

pub fn delete_history(conn: &Connection, chapter_id: i64) -> Result<()> {
    conn.execute("DELETE FROM history WHERE history_chapter_id = ?", [chapter_id])?;
    Ok(())
}

pub fn clear_history(conn: &Connection) -> Result<()> {
    conn.execute("DELETE FROM history", [])?;
    Ok(())
}

// MARK: updates

#[derive(Debug, Clone, Serialize, Deserialize, Type, PartialEq)]
#[serde(rename_all = "camelCase")]
pub struct UpdateEntry {
    pub chapter_id: u32,
    pub manga_id: u32,
    pub manga_title: String,
    pub thumbnail_url: Option<String>,
    pub chapter_name: String,
    pub scanlator: Option<String>,
    pub read: bool,
    pub bookmark: bool,
    pub last_page_read: i32,
    pub date_fetch: f64,
    pub date_upload: f64,
}

/// New chapters of library titles (fetched after the title was added), newest first (iOS `recentUpdates`).
pub fn updates(conn: &Connection, limit: i64, offset: i64) -> Result<Vec<UpdateEntry>> {
    let mut stmt = conn.prepare(
        "SELECT c._id, m._id, m.title, m.thumbnail_url, c.name, c.scanlator, c.read, c.bookmark, c.last_page_read, \
         c.date_fetch, c.date_upload FROM chapters c JOIN mangas m ON m._id = c.manga_id \
         WHERE m.favorite = 1 AND c.date_fetch > COALESCE(m.date_added, 0) \
         ORDER BY c.date_fetch DESC, c._id DESC LIMIT ? OFFSET ?",
    )?;
    let rows = stmt.query_map(params![limit, offset], |r| {
        Ok(UpdateEntry {
            chapter_id: r.get::<_, i64>(0)? as u32,
            manga_id: r.get::<_, i64>(1)? as u32,
            manga_title: r.get(2)?,
            thumbnail_url: r.get(3)?,
            chapter_name: r.get(4)?,
            scanlator: r.get(5)?,
            read: r.get(6)?,
            bookmark: r.get(7)?,
            last_page_read: r.get(8)?,
            date_fetch: r.get::<_, i64>(9)? as f64,
            date_upload: r.get::<_, i64>(10)? as f64,
        })
    })?;
    Ok(rows.collect::<rusqlite::Result<_>>()?)
}

// MARK: sources, repos, extensions, preferences

pub fn remember_source(conn: &Connection, id: i64, name: &str, lang: &str) -> Result<()> {
    conn.execute(
        "INSERT INTO sources (_id, name, lang) VALUES (?, ?, ?) ON CONFLICT(_id) DO UPDATE SET name = excluded.name, lang = excluded.lang",
        params![id, name, lang],
    )?;
    Ok(())
}

pub fn source_name(conn: &Connection, id: i64) -> Result<Option<String>> {
    Ok(conn
        .query_row("SELECT name FROM sources WHERE _id = ?", [id], |r| r.get(0))
        .optional()?)
}

#[derive(Debug, Clone, Serialize, Deserialize, Type, PartialEq)]
#[serde(rename_all = "camelCase")]
pub struct RepoRow {
    pub url: String,
    pub name: String,
    pub added_at: f64,
}

pub fn repos(conn: &Connection) -> Result<Vec<RepoRow>> {
    let mut stmt = conn.prepare("SELECT url, name, added_at FROM desktop_repo ORDER BY added_at")?;
    let rows = stmt.query_map([], |r| {
        Ok(RepoRow {
            url: r.get(0)?,
            name: r.get(1)?,
            added_at: r.get::<_, i64>(2)? as f64,
        })
    })?;
    Ok(rows.collect::<rusqlite::Result<_>>()?)
}

pub fn add_repo(conn: &Connection, url: &str, name: &str) -> Result<RepoRow> {
    let now = now_ms();
    conn.execute(
        "INSERT INTO desktop_repo (url, name, added_at) VALUES (?, ?, ?) ON CONFLICT(url) DO UPDATE SET name = excluded.name",
        params![url, name, now],
    )?;
    Ok(RepoRow {
        url: url.into(),
        name: name.into(),
        added_at: now as f64,
    })
}

pub fn remove_repo(conn: &Connection, url: &str) -> Result<()> {
    conn.execute("DELETE FROM desktop_repo WHERE url = ?", [url])?;
    Ok(())
}

/// An installed extension as recorded at install time.
#[derive(Debug, Clone, PartialEq)]
pub struct InstalledExtension {
    pub pkg: String,
    pub name: String,
    pub lang: String,
    pub nsfw: bool,
    pub version_code: i64,
    pub version_name: String,
    pub api: i64,
    pub repo_url: String,
    pub sha256: String,
    pub icon_url: Option<String>,
    pub sources_json: String,
}

pub fn installed_extensions(conn: &Connection) -> Result<Vec<InstalledExtension>> {
    let mut stmt = conn.prepare(
        "SELECT pkg, name, lang, nsfw, version_code, version_name, api, repo_url, sha256, icon_url, sources_json \
         FROM desktop_extension ORDER BY name",
    )?;
    let rows = stmt.query_map([], |r| {
        Ok(InstalledExtension {
            pkg: r.get(0)?,
            name: r.get(1)?,
            lang: r.get(2)?,
            nsfw: r.get(3)?,
            version_code: r.get(4)?,
            version_name: r.get(5)?,
            api: r.get(6)?,
            repo_url: r.get(7)?,
            sha256: r.get(8)?,
            icon_url: r.get(9)?,
            sources_json: r.get(10)?,
        })
    })?;
    Ok(rows.collect::<rusqlite::Result<_>>()?)
}

pub fn save_extension(conn: &Connection, e: &InstalledExtension) -> Result<()> {
    conn.execute(
        "INSERT OR REPLACE INTO desktop_extension (pkg, name, lang, nsfw, version_code, version_name, api, repo_url, \
         sha256, icon_url, sources_json, installed_at) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)",
        params![
            e.pkg,
            e.name,
            e.lang,
            e.nsfw,
            e.version_code,
            e.version_name,
            e.api,
            e.repo_url,
            e.sha256,
            e.icon_url,
            e.sources_json,
            now_ms()
        ],
    )?;
    Ok(())
}

pub fn remove_extension(conn: &Connection, pkg: &str) -> Result<()> {
    conn.execute("DELETE FROM desktop_extension WHERE pkg = ?", [pkg])?;
    Ok(())
}

pub fn pref_get(conn: &Connection, source_id: i64, key: &str) -> Result<Option<String>> {
    Ok(conn
        .query_row(
            "SELECT value_json FROM desktop_source_pref WHERE source_id = ? AND key = ?",
            params![source_id, key],
            |r| r.get(0),
        )
        .optional()?)
}

pub fn pref_set(conn: &Connection, source_id: i64, key: &str, json: Option<&str>) -> Result<()> {
    match json {
        Some(v) => conn.execute(
            "INSERT OR REPLACE INTO desktop_source_pref (source_id, key, value_json) VALUES (?, ?, ?)",
            params![source_id, key, v],
        )?,
        None => conn.execute(
            "DELETE FROM desktop_source_pref WHERE source_id = ? AND key = ?",
            params![source_id, key],
        )?,
    };
    Ok(())
}

#[cfg(test)]
mod tests {
    use super::*;

    fn nm(url: &str, title: &str) -> NetworkManga {
        NetworkManga {
            url: url.into(),
            title: title.into(),
            ..Default::default()
        }
    }

    fn nc(url: &str, name: &str, upload: i64) -> NetworkChapter {
        NetworkChapter {
            url: url.into(),
            name: name.into(),
            date_upload: upload,
            chapter_number: -1.0,
            scanlator: None,
        }
    }

    #[test]
    fn library_flow() {
        let mut conn = crate::open_in_memory().unwrap();
        let m = network_to_local(&conn, 42, &nm("/a", "Blue Moon Diaries")).unwrap();
        assert!(!m.favorite);
        let again = network_to_local(
            &conn,
            42,
            &NetworkManga {
                thumbnail_url: Some("x".into()),
                ..nm("/a", "")
            },
        )
        .unwrap();
        assert_eq!(again.id, m.id);
        assert_eq!(again.thumbnail_url.as_deref(), Some("x"));
        let cat = create_category(&conn, "Reading").unwrap();
        set_favorite(&conn, m.id as i64, true, &[cat.id as i64]).unwrap();
        let mr = manga(&conn, m.id as i64).unwrap().unwrap();
        let added = sync_chapters(
            &mut conn,
            &mr,
            &[
                nc("/c3", "Ch. 3", 3000),
                nc("/c2", "Ch. 2", 2000),
                nc("/c1", "Ch. 1", 1000),
            ],
            10_000,
        )
        .unwrap();
        assert_eq!(added, 3);
        let ch = chapters(&conn, m.id as i64).unwrap();
        assert_eq!(ch[0].chapter_number, 3.0);
        assert!(ch[2].date_fetch < ch[0].date_fetch);
        mark_previous_read(&conn, ch[0].id as i64).unwrap();
        let lib = library(&conn).unwrap();
        assert_eq!((lib[0].unread, lib[0].read_count, lib[0].total), (1, 2, 3));
        assert_eq!(lib[0].category_ids, vec![cat.id]);
        assert_eq!(search_library(&conn, "moon dia").unwrap(), vec![m.id]);
        assert!(search_library(&conn, "zzz").unwrap().is_empty());
        // A re-upload under a new URL keeps the read state; it isn't a "new" chapter.
        let mr = manga(&conn, m.id as i64).unwrap().unwrap();
        let added = sync_chapters(
            &mut conn,
            &mr,
            &[
                nc("/c3", "Ch. 3", 3000),
                nc("/c2", "Ch. 2", 2000),
                nc("/c1b", "Ch. 1", 1000),
            ],
            20_000,
        )
        .unwrap();
        assert_eq!(added, 0);
        assert!(chapters(&conn, m.id as i64).unwrap()[2].read);
        record_read(&conn, ch[1].id as i64, 5000, 60_000).unwrap();
        assert_eq!(history(&conn, 10, 0, "").unwrap()[0].chapter_id, ch[1].id);
        assert_eq!(
            updates(&conn, 10, 0).unwrap().len(),
            0,
            "fetched before date_added? no: date_added is now"
        );
        assert_eq!(day_of(0), "1970-01-01");
        assert_eq!(day_of(1_764_460_800_000), "2025-11-30");
    }
}
