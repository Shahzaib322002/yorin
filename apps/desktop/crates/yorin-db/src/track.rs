//! Tracker links and their sync state: `manga_sync` (manga, J2K) and `media_track` (anime, TV, movies), the same
//! rows iOS and Android keep, plus `desktop_track_state` (merge times and the retry queue) and the Discover cache
//! from `v902-desktop-tracking`.

use rusqlite::{params, Connection, OptionalExtension, Row};

use crate::Result;

/// Which table a link lives in.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Owner {
    /// `manga_sync`, keyed by `mangas._id`.
    Manga,
    /// `media_track`, keyed by `media._id`.
    Media,
}

impl Owner {
    pub fn as_str(self) -> &'static str {
        match self {
            Owner::Manga => "manga",
            Owner::Media => "media",
        }
    }

    pub fn parse(s: &str) -> Option<Self> {
        match s {
            "manga" => Some(Owner::Manga),
            "media" => Some(Owner::Media),
            _ => None,
        }
    }
}

/// The columns `manga_sync` and `media_track` share.
#[derive(Debug, Clone, PartialEq, Default)]
pub struct TrackRow {
    pub tracker_id: i64,
    pub remote_id: i64,
    pub library_id: Option<i64>,
    pub title: String,
    pub progress: f64,
    pub total: i64,
    pub status: i64,
    pub score: f64,
    pub remote_url: String,
    pub start_date: i64,
    pub finish_date: i64,
    pub private: bool,
}

fn manga_row(r: &Row) -> rusqlite::Result<TrackRow> {
    Ok(TrackRow {
        tracker_id: r.get("sync_id")?,
        remote_id: r.get("remote_id")?,
        library_id: r.get("library_id")?,
        title: r.get("title")?,
        progress: r.get("last_chapter_read")?,
        total: r.get("total_chapters")?,
        status: r.get("status")?,
        score: r.get("score")?,
        remote_url: r.get("remote_url")?,
        start_date: r.get("start_date")?,
        finish_date: r.get("finish_date")?,
        private: r.get::<_, i64>("private")? != 0,
    })
}

fn media_row(r: &Row) -> rusqlite::Result<TrackRow> {
    Ok(TrackRow {
        tracker_id: r.get("tracker_id")?,
        remote_id: r.get("remote_id")?,
        library_id: r.get("library_id")?,
        title: r.get("title")?,
        progress: r.get("last_episode_seen")?,
        total: r.get("total_episodes")?,
        status: r.get("status")?,
        score: r.get("score")?,
        remote_url: r.get("remote_url")?,
        start_date: r.get("start_date")?,
        finish_date: r.get("finish_date")?,
        private: r.get::<_, i64>("private")? != 0,
    })
}

pub fn tracks(conn: &Connection, owner: Owner, local_id: i64) -> Result<Vec<TrackRow>> {
    let (sql, map): (&str, fn(&Row) -> rusqlite::Result<TrackRow>) = match owner {
        Owner::Manga => (
            "SELECT * FROM manga_sync WHERE manga_id = ?1 ORDER BY sync_id",
            manga_row,
        ),
        Owner::Media => (
            "SELECT * FROM media_track WHERE media_id = ?1 ORDER BY tracker_id",
            media_row,
        ),
    };
    let mut stmt = conn.prepare(sql)?;
    let rows = stmt.query_map([local_id], map)?.collect::<rusqlite::Result<Vec<_>>>()?;
    Ok(rows)
}

pub fn track(conn: &Connection, owner: Owner, local_id: i64, tracker_id: i64) -> Result<Option<TrackRow>> {
    Ok(tracks(conn, owner, local_id)?
        .into_iter()
        .find(|t| t.tracker_id == tracker_id))
}

/// Inserts or replaces the link (both tables are `UNIQUE … ON CONFLICT REPLACE`).
pub fn save_track(conn: &Connection, owner: Owner, local_id: i64, t: &TrackRow) -> Result<()> {
    let sql = match owner {
        Owner::Manga => {
            "INSERT INTO manga_sync(manga_id, sync_id, remote_id, library_id, title, last_chapter_read, total_chapters, \
             status, score, remote_url, start_date, finish_date, private) VALUES (?1,?2,?3,?4,?5,?6,?7,?8,?9,?10,?11,?12,?13)"
        }
        Owner::Media => {
            "INSERT INTO media_track(media_id, tracker_id, remote_id, library_id, title, last_episode_seen, total_episodes, \
             status, score, remote_url, start_date, finish_date, private) VALUES (?1,?2,?3,?4,?5,?6,?7,?8,?9,?10,?11,?12,?13)"
        }
    };
    conn.execute(
        sql,
        params![
            local_id,
            t.tracker_id,
            t.remote_id,
            t.library_id,
            t.title,
            t.progress,
            t.total,
            t.status,
            t.score,
            t.remote_url,
            t.start_date,
            t.finish_date,
            t.private as i64
        ],
    )?;
    Ok(())
}

pub fn delete_track(conn: &Connection, owner: Owner, local_id: i64, tracker_id: i64) -> Result<()> {
    match owner {
        Owner::Manga => conn.execute(
            "DELETE FROM manga_sync WHERE manga_id = ?1 AND sync_id = ?2",
            params![local_id, tracker_id],
        )?,
        Owner::Media => conn.execute(
            "DELETE FROM media_track WHERE media_id = ?1 AND tracker_id = ?2",
            params![local_id, tracker_id],
        )?,
    };
    clear_state(conn, owner, local_id, tracker_id)
}

// MARK: Sync state and the retry queue

#[derive(Debug, Clone, PartialEq, Default)]
pub struct StateRow {
    pub owner: String,
    pub local_id: i64,
    pub tracker_id: i64,
    pub local_updated_at: i64,
    pub last_synced_at: i64,
    /// synced | queued | failed
    pub state: String,
    pub attempts: i64,
    pub next_attempt_at: i64,
    pub error: Option<String>,
    pub failure: Option<String>,
    pub previous_json: Option<String>,
}

fn state_row(r: &Row) -> rusqlite::Result<StateRow> {
    Ok(StateRow {
        owner: r.get("owner")?,
        local_id: r.get("local_id")?,
        tracker_id: r.get("tracker_id")?,
        local_updated_at: r.get("local_updated_at")?,
        last_synced_at: r.get("last_synced_at")?,
        state: r.get("state")?,
        attempts: r.get("attempts")?,
        next_attempt_at: r.get("next_attempt_at")?,
        error: r.get("error")?,
        failure: r.get("failure")?,
        previous_json: r.get("previous_json")?,
    })
}

pub fn state(conn: &Connection, owner: Owner, local_id: i64, tracker_id: i64) -> Result<Option<StateRow>> {
    Ok(conn
        .query_row(
            "SELECT * FROM desktop_track_state WHERE owner = ?1 AND local_id = ?2 AND tracker_id = ?3",
            params![owner.as_str(), local_id, tracker_id],
            state_row,
        )
        .optional()?)
}

pub fn put_state(conn: &Connection, s: &StateRow) -> Result<()> {
    conn.execute(
        "INSERT OR REPLACE INTO desktop_track_state(owner, local_id, tracker_id, local_updated_at, last_synced_at, state, \
         attempts, next_attempt_at, error, failure, previous_json) VALUES (?1,?2,?3,?4,?5,?6,?7,?8,?9,?10,?11)",
        params![
            s.owner,
            s.local_id,
            s.tracker_id,
            s.local_updated_at,
            s.last_synced_at,
            s.state,
            s.attempts,
            s.next_attempt_at,
            s.error,
            s.failure,
            s.previous_json
        ],
    )?;
    Ok(())
}

pub fn clear_state(conn: &Connection, owner: Owner, local_id: i64, tracker_id: i64) -> Result<()> {
    conn.execute(
        "DELETE FROM desktop_track_state WHERE owner = ?1 AND local_id = ?2 AND tracker_id = ?3",
        params![owner.as_str(), local_id, tracker_id],
    )?;
    Ok(())
}

/// Queued changes whose time has come, oldest first.
pub fn due(conn: &Connection, now: i64) -> Result<Vec<StateRow>> {
    let mut stmt = conn.prepare(
        "SELECT * FROM desktop_track_state WHERE state = 'queued' AND next_attempt_at <= ?1 ORDER BY next_attempt_at",
    )?;
    let rows = stmt
        .query_map([now], state_row)?
        .collect::<rusqlite::Result<Vec<_>>>()?;
    Ok(rows)
}

/// Every link that isn't synced (queued or failed), for the dashboard.
pub fn pending(conn: &Connection) -> Result<Vec<StateRow>> {
    let mut stmt =
        conn.prepare("SELECT * FROM desktop_track_state WHERE state != 'synced' ORDER BY next_attempt_at")?;
    let rows = stmt.query_map([], state_row)?.collect::<rusqlite::Result<Vec<_>>>()?;
    Ok(rows)
}

/// The next queued attempt time, for the retry timer.
pub fn next_due(conn: &Connection) -> Result<Option<i64>> {
    Ok(conn.query_row(
        "SELECT MIN(next_attempt_at) FROM desktop_track_state WHERE state = 'queued'",
        [],
        |r| r.get(0),
    )?)
}

// MARK: The dashboard

/// One tracked title across both tables, with what the app has locally.
#[derive(Debug, Clone, PartialEq, Default)]
pub struct TrackedTitle {
    pub owner: String,
    pub local_id: i64,
    /// `media.kind` (0 anime, 1 tv, 2 movie) for media, -1 for manga.
    pub media_kind: i64,
    pub title: String,
    pub cover: Option<String>,
    pub favorite: bool,
    pub track: TrackRow,
    /// Furthest chapter read / episode seen here, in tracker units (TV as a season code).
    pub local_progress: f64,
    /// Last read or watched here (ms), 0 when never.
    pub last_activity: i64,
}

pub fn tracked_titles(conn: &Connection) -> Result<Vec<TrackedTitle>> {
    let mut out = vec![];
    let mut stmt = conn.prepare(
        "SELECT s.*, m._id AS local_id, m.title AS local_title, m.thumbnail_url, m.favorite, \
           (SELECT MAX(c.chapter_number) FROM chapters c WHERE c.manga_id = m._id AND c.read = 1) AS local_progress, \
           (SELECT MAX(h.history_last_read) FROM history h JOIN chapters c ON c._id = h.history_chapter_id \
              WHERE c.manga_id = m._id) AS last_activity \
         FROM manga_sync s JOIN mangas m ON m._id = s.manga_id",
    )?;
    let rows = stmt.query_map([], |r| {
        Ok(TrackedTitle {
            owner: "manga".into(),
            local_id: r.get("local_id")?,
            media_kind: -1,
            title: r.get("local_title")?,
            cover: r.get("thumbnail_url")?,
            favorite: r.get::<_, i64>("favorite")? != 0,
            track: manga_row(r)?,
            local_progress: r.get::<_, Option<f64>>("local_progress")?.unwrap_or(0.0),
            last_activity: r.get::<_, Option<i64>>("last_activity")?.unwrap_or(0),
        })
    })?;
    for row in rows {
        out.push(row?);
    }
    let mut stmt = conn.prepare(
        "SELECT t.*, m._id AS local_id, m.title AS local_title, m.thumbnail_url, m.favorite, m.kind, \
           (SELECT MAX(CASE WHEN m.kind = 1 THEN \
                (CASE WHEN e.season_number > 0 THEN e.season_number ELSE 1 END) * 1000 + e.episode_number \
              WHEN m.kind = 2 THEN 1 ELSE e.episode_number END) \
              FROM media_episode e WHERE e.media_id = m._id AND e.seen = 1 AND e.episode_number >= 1) AS local_progress, \
           (SELECT MAX(h.last_seen) FROM media_history h JOIN media_episode e ON e._id = h.episode_id \
              WHERE e.media_id = m._id) AS last_activity \
         FROM media_track t JOIN media m ON m._id = t.media_id",
    )?;
    let rows = stmt.query_map([], |r| {
        Ok(TrackedTitle {
            owner: "media".into(),
            local_id: r.get("local_id")?,
            media_kind: r.get("kind")?,
            title: r.get("local_title")?,
            cover: r.get("thumbnail_url")?,
            favorite: r.get::<_, i64>("favorite")? != 0,
            track: media_row(r)?,
            local_progress: r.get::<_, Option<f64>>("local_progress")?.unwrap_or(0.0),
            last_activity: r.get::<_, Option<i64>>("last_activity")?.unwrap_or(0),
        })
    })?;
    for row in rows {
        out.push(row?);
    }
    Ok(out)
}

/// Furthest local progress for one title in tracker units (see `TrackedTitle::local_progress`).
pub fn local_progress(conn: &Connection, owner: Owner, local_id: i64) -> Result<f64> {
    let v: Option<f64> = match owner {
        Owner::Manga => conn.query_row(
            "SELECT MAX(chapter_number) FROM chapters WHERE manga_id = ?1 AND read = 1",
            [local_id],
            |r| r.get(0),
        )?,
        Owner::Media => conn.query_row(
            "SELECT MAX(CASE WHEN m.kind = 1 THEN \
                (CASE WHEN e.season_number > 0 THEN e.season_number ELSE 1 END) * 1000 + e.episode_number \
              WHEN m.kind = 2 THEN 1 ELSE e.episode_number END) \
             FROM media_episode e JOIN media m ON m._id = e.media_id \
             WHERE e.media_id = ?1 AND e.seen = 1 AND e.episode_number >= 1",
            [local_id],
            |r| r.get(0),
        )?,
    };
    Ok(v.unwrap_or(0.0))
}

/// Library titles (manga favourites, media favourites) without any link, for "Track your library".
pub fn untracked_library(conn: &Connection) -> Result<Vec<(String, i64, i64, String)>> {
    let mut out = vec![];
    let mut stmt = conn.prepare(
        "SELECT _id, title FROM mangas WHERE favorite = 1 AND NOT EXISTS (SELECT 1 FROM manga_sync s WHERE s.manga_id = mangas._id)",
    )?;
    for r in stmt.query_map([], |r| Ok(("manga".to_string(), r.get(0)?, -1, r.get(1)?)))? {
        out.push(r?);
    }
    let mut stmt = conn.prepare(
        "SELECT _id, kind, title FROM media WHERE favorite = 1 AND NOT EXISTS (SELECT 1 FROM media_track t WHERE t.media_id = media._id)",
    )?;
    for r in stmt.query_map([], |r| Ok(("media".to_string(), r.get(0)?, r.get(1)?, r.get(2)?)))? {
        out.push(r?);
    }
    Ok(out)
}

// MARK: Discover cache

/// The cached JSON when it is younger than `ttl_ms`.
pub fn cache_get(conn: &Connection, key: &str, ttl_ms: i64, now: i64) -> Result<Option<String>> {
    Ok(conn
        .query_row(
            "SELECT json FROM desktop_discover_cache WHERE key = ?1 AND fetched_at >= ?2",
            params![key, now - ttl_ms],
            |r| r.get(0),
        )
        .optional()?)
}

/// The cached JSON whatever its age (shown while a refresh runs, or offline).
pub fn cache_get_stale(conn: &Connection, key: &str) -> Result<Option<String>> {
    Ok(conn
        .query_row("SELECT json FROM desktop_discover_cache WHERE key = ?1", [key], |r| {
            r.get(0)
        })
        .optional()?)
}

pub fn cache_put(conn: &Connection, key: &str, json: &str, now: i64) -> Result<()> {
    conn.execute(
        "INSERT OR REPLACE INTO desktop_discover_cache(key, json, fetched_at) VALUES (?1, ?2, ?3)",
        params![key, json, now],
    )?;
    Ok(())
}

#[cfg(test)]
mod tests {
    use super::*;

    fn db() -> Connection {
        let mut c = crate::open_in_memory().unwrap();
        crate::migrate(&mut c).unwrap();
        c
    }

    #[test]
    fn links_round_trip_in_both_tables_and_replace_on_conflict() {
        let c = db();
        c.execute(
            "INSERT INTO mangas(_id, source, url, title, status, favorite, initialized, viewer, hideTitle, chapter_flags) \
             VALUES (1, 1, '/m', 'Manga', 0, 1, 1, 0, 0, 0)",
            [],
        )
        .unwrap();
        c.execute(
            "INSERT INTO media(_id, kind, source_id, url, title, favorite) VALUES (5, 1, 9, '/s', 'Show', 1)",
            [],
        )
        .unwrap();
        let mut t = TrackRow {
            tracker_id: 2,
            remote_id: 10,
            title: "Manga".into(),
            progress: 3.0,
            status: 1,
            ..Default::default()
        };
        save_track(&c, Owner::Manga, 1, &t).unwrap();
        t.progress = 4.0;
        save_track(&c, Owner::Manga, 1, &t).unwrap();
        assert_eq!(tracks(&c, Owner::Manga, 1).unwrap(), vec![t.clone()]);
        let tv = TrackRow {
            tracker_id: 7701,
            progress: 1002.0,
            ..t.clone()
        };
        save_track(&c, Owner::Media, 5, &tv).unwrap();
        c.execute(
            "INSERT INTO media_episode(_id, media_id, url, name, episode_number, season_number, seen) VALUES (1, 5, '/e', 'E', 3, 2, 1)",
            [],
        )
        .unwrap();
        assert_eq!(local_progress(&c, Owner::Media, 5).unwrap(), 2003.0);
        let all = tracked_titles(&c).unwrap();
        assert_eq!(all.len(), 2);
        assert_eq!(all[1].local_progress, 2003.0);
        assert!(untracked_library(&c).unwrap().is_empty());

        put_state(
            &c,
            &StateRow {
                owner: "media".into(),
                local_id: 5,
                tracker_id: 7701,
                state: "queued".into(),
                next_attempt_at: 100,
                ..Default::default()
            },
        )
        .unwrap();
        assert_eq!(due(&c, 50).unwrap().len(), 0);
        assert_eq!(due(&c, 100).unwrap().len(), 1);
        assert_eq!(next_due(&c).unwrap(), Some(100));
        delete_track(&c, Owner::Media, 5, 7701).unwrap();
        assert!(pending(&c).unwrap().is_empty());
        assert_eq!(untracked_library(&c).unwrap().len(), 1);
    }

    #[test]
    fn discover_cache_ttl() {
        let c = db();
        cache_put(&c, "k", "[1]", 1000).unwrap();
        assert_eq!(cache_get(&c, "k", 500, 1400).unwrap().as_deref(), Some("[1]"));
        assert_eq!(cache_get(&c, "k", 500, 1600).unwrap(), None);
        assert_eq!(cache_get_stale(&c, "k").unwrap().as_deref(), Some("[1]"));
    }
}
