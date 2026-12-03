//! The download queue and airing reminders (`v903-desktop-downloads`).

use rusqlite::{params, Connection, OptionalExtension, Row};

use crate::Result;

#[derive(Debug, Clone, PartialEq, Default)]
pub struct DownloadRow {
    pub id: i64,
    /// `chapter` or `episode`.
    pub kind: String,
    pub target_id: i64,
    pub owner_id: i64,
    pub source: String,
    pub title: String,
    pub label: String,
    pub state: String,
    pub position: i64,
    pub progress: f64,
    pub bytes: i64,
    pub total_bytes: Option<i64>,
    pub error: Option<String>,
    /// Relative to the downloads folder.
    pub path: Option<String>,
    pub quality: Option<String>,
    pub created_at: i64,
    pub finished_at: Option<i64>,
    /// Queued by the app (new chapters, rolling episodes), not by the user (`v904`).
    pub auto: bool,
}

fn row(r: &Row) -> rusqlite::Result<DownloadRow> {
    Ok(DownloadRow {
        id: r.get("id")?,
        kind: r.get("kind")?,
        target_id: r.get("target_id")?,
        owner_id: r.get("owner_id")?,
        source: r.get("source")?,
        title: r.get("title")?,
        label: r.get("label")?,
        state: r.get("state")?,
        position: r.get("position")?,
        progress: r.get("progress")?,
        bytes: r.get("bytes")?,
        total_bytes: r.get("total_bytes")?,
        error: r.get("error")?,
        path: r.get("path")?,
        quality: r.get("quality")?,
        created_at: r.get("created_at")?,
        finished_at: r.get("finished_at")?,
        auto: r.get("auto")?,
    })
}

pub fn all(conn: &Connection) -> Result<Vec<DownloadRow>> {
    let mut stmt = conn.prepare("SELECT * FROM desktop_download ORDER BY position, id")?;
    let rows = stmt.query_map([], row)?.collect::<rusqlite::Result<Vec<_>>>()?;
    Ok(rows)
}

pub fn get(conn: &Connection, id: i64) -> Result<Option<DownloadRow>> {
    Ok(conn
        .query_row("SELECT * FROM desktop_download WHERE id = ?1", [id], row)
        .optional()?)
}

pub fn by_target(conn: &Connection, kind: &str, target_id: i64) -> Result<Option<DownloadRow>> {
    Ok(conn
        .query_row(
            "SELECT * FROM desktop_download WHERE kind = ?1 AND target_id = ?2",
            params![kind, target_id],
            row,
        )
        .optional()?)
}

pub fn by_owner(conn: &Connection, kind: &str, owner_id: i64) -> Result<Vec<DownloadRow>> {
    let mut stmt =
        conn.prepare("SELECT * FROM desktop_download WHERE kind = ?1 AND owner_id = ?2 ORDER BY position, id")?;
    let rows = stmt
        .query_map(params![kind, owner_id], row)?
        .collect::<rusqlite::Result<Vec<_>>>()?;
    Ok(rows)
}

/// Queues a new item at the end, or puts an existing failed/paused one back in the queue. Returns its id.
pub fn enqueue(conn: &Connection, item: &DownloadRow, now: i64) -> Result<i64> {
    if let Some(existing) = by_target(conn, &item.kind, item.target_id)? {
        if existing.state != "done" && !matches!(existing.state.as_str(), "preparing" | "downloading") {
            conn.execute(
                "UPDATE desktop_download SET state = 'queued', error = NULL WHERE id = ?1",
                [existing.id],
            )?;
        }
        return Ok(existing.id);
    }
    let position: i64 = conn.query_row("SELECT COALESCE(MAX(position), 0) + 1 FROM desktop_download", [], |r| {
        r.get(0)
    })?;
    conn.execute(
        "INSERT INTO desktop_download(kind, target_id, owner_id, source, title, label, state, position, quality, \
         created_at, auto) VALUES (?1, ?2, ?3, ?4, ?5, ?6, 'queued', ?7, ?8, ?9, ?10)",
        params![
            item.kind,
            item.target_id,
            item.owner_id,
            item.source,
            item.title,
            item.label,
            position,
            item.quality,
            now,
            item.auto
        ],
    )?;
    Ok(conn.last_insert_rowid())
}

pub fn set_state(conn: &Connection, id: i64, state: &str, error: Option<&str>) -> Result<()> {
    conn.execute(
        "UPDATE desktop_download SET state = ?2, error = ?3 WHERE id = ?1",
        params![id, state, error],
    )?;
    Ok(())
}

/// A running item's own step (`preparing` → `downloading`), only while it is still queued or running: a Pause,
/// Pause all or failure that landed first wins. Returns whether the row changed.
pub fn set_running(conn: &Connection, id: i64, state: &str) -> Result<bool> {
    Ok(conn.execute(
        "UPDATE desktop_download SET state = ?2, error = NULL WHERE id = ?1 \
         AND state IN ('queued', 'preparing', 'downloading')",
        params![id, state],
    )? > 0)
}

pub fn set_progress(conn: &Connection, id: i64, progress: f64, bytes: i64, total: Option<i64>) -> Result<()> {
    conn.execute(
        "UPDATE desktop_download SET progress = ?2, bytes = ?3, total_bytes = ?4 WHERE id = ?1",
        params![id, progress, bytes, total],
    )?;
    Ok(())
}

pub fn set_path(conn: &Connection, id: i64, path: &str) -> Result<()> {
    conn.execute("UPDATE desktop_download SET path = ?2 WHERE id = ?1", params![id, path])?;
    Ok(())
}

pub fn finish(conn: &Connection, id: i64, bytes: i64, quality: Option<&str>, now: i64) -> Result<()> {
    conn.execute(
        "UPDATE desktop_download SET state = 'done', progress = 1, bytes = ?2, total_bytes = ?2, error = NULL, \
         quality = COALESCE(?3, quality), finished_at = ?4 WHERE id = ?1",
        params![id, bytes, quality, now],
    )?;
    Ok(())
}

pub fn remove(conn: &Connection, id: i64) -> Result<()> {
    conn.execute("DELETE FROM desktop_download WHERE id = ?1", [id])?;
    Ok(())
}

/// A user's own request for an automatic download makes it theirs (it no longer waits for power or Wi-Fi).
pub fn claim(conn: &Connection, id: i64) -> Result<()> {
    conn.execute("UPDATE desktop_download SET auto = 0 WHERE id = ?1", [id])?;
    Ok(())
}

/// Items that were running when the app stopped go back to the queue (resume after a kill).
pub fn requeue_interrupted(conn: &Connection) -> Result<usize> {
    Ok(conn.execute(
        "UPDATE desktop_download SET state = 'queued' WHERE state IN ('preparing', 'downloading')",
        [],
    )?)
}

/// One row stored as running whose task is gone goes back to the queue. Returns whether it changed (a row that
/// finished, failed or was paused meanwhile keeps its state).
pub fn requeue_stale(conn: &Connection, id: i64) -> Result<bool> {
    Ok(conn.execute(
        "UPDATE desktop_download SET state = 'queued' WHERE id = ?1 AND state IN ('preparing', 'downloading')",
        [id],
    )? > 0)
}

/// New queue order for the given ids (drag to reorder); others keep theirs after them.
pub fn reorder(conn: &Connection, ids: &[i64]) -> Result<()> {
    for (i, id) in ids.iter().enumerate() {
        conn.execute(
            "UPDATE desktop_download SET position = ?2 WHERE id = ?1",
            params![id, i as i64 - ids.len() as i64],
        )?;
    }
    Ok(())
}

/// Whether the item behind a finished download was watched / read (for the storage limit and delete-after rules).
pub fn consumed(conn: &Connection, d: &DownloadRow) -> Result<bool> {
    let sql = match d.kind.as_str() {
        "chapter" => "SELECT read FROM chapters WHERE _id = ?1",
        _ => "SELECT seen FROM media_episode WHERE _id = ?1",
    };
    Ok(conn
        .query_row(sql, [d.target_id], |r| r.get::<_, bool>(0))
        .optional()?
        .unwrap_or(false))
}

#[derive(Debug, Clone, PartialEq)]
pub struct Reminder {
    pub anilist_id: i64,
    pub title: String,
    pub episode: Option<i64>,
    pub airing_at: i64,
    pub notified_episode: Option<i64>,
}

pub fn reminders(conn: &Connection) -> Result<Vec<Reminder>> {
    let mut stmt = conn.prepare(
        "SELECT anilist_id, title, episode, airing_at, notified_episode FROM desktop_reminder ORDER BY airing_at",
    )?;
    let rows = stmt
        .query_map([], |r| {
            Ok(Reminder {
                anilist_id: r.get(0)?,
                title: r.get(1)?,
                episode: r.get(2)?,
                airing_at: r.get(3)?,
                notified_episode: r.get(4)?,
            })
        })?
        .collect::<rusqlite::Result<Vec<_>>>()?;
    Ok(rows)
}

pub fn set_reminder(conn: &Connection, r: &Reminder, now: i64) -> Result<()> {
    conn.execute(
        "INSERT INTO desktop_reminder(anilist_id, title, episode, airing_at, notified_episode, created_at) \
         VALUES (?1, ?2, ?3, ?4, ?5, ?6) ON CONFLICT(anilist_id) DO UPDATE SET title = excluded.title, \
         episode = excluded.episode, airing_at = excluded.airing_at",
        params![r.anilist_id, r.title, r.episode, r.airing_at, r.notified_episode, now],
    )?;
    Ok(())
}

pub fn mark_reminded(conn: &Connection, anilist_id: i64, episode: Option<i64>) -> Result<()> {
    conn.execute(
        "UPDATE desktop_reminder SET notified_episode = ?2 WHERE anilist_id = ?1",
        params![anilist_id, episode],
    )?;
    Ok(())
}

/// Moves a reminder on to the next episode (after the last one aired), keeping what was already notified.
pub fn roll_reminder(conn: &Connection, anilist_id: i64, episode: i64, airing_at: i64) -> Result<()> {
    conn.execute(
        "UPDATE desktop_reminder SET episode = ?2, airing_at = ?3 WHERE anilist_id = ?1",
        params![anilist_id, episode, airing_at],
    )?;
    Ok(())
}

pub fn remove_reminder(conn: &Connection, anilist_id: i64) -> Result<()> {
    conn.execute("DELETE FROM desktop_reminder WHERE anilist_id = ?1", [anilist_id])?;
    Ok(())
}

#[cfg(test)]
mod tests {
    use super::*;

    fn item(kind: &str, target: i64) -> DownloadRow {
        DownloadRow {
            kind: kind.into(),
            target_id: target,
            owner_id: 1,
            source: "s".into(),
            title: "T".into(),
            label: "E1".into(),
            ..Default::default()
        }
    }

    #[test]
    fn queue_round_trip() {
        let conn = crate::open_in_memory().unwrap();
        let a = enqueue(&conn, &item("episode", 10), 1).unwrap();
        let b = enqueue(&conn, &item("chapter", 10), 2).unwrap();
        assert_ne!(a, b);
        assert_eq!(enqueue(&conn, &item("episode", 10), 3).unwrap(), a);
        set_state(&conn, a, "downloading", None).unwrap();
        set_state(&conn, b, "failed", Some("HTTP 500")).unwrap();
        assert_eq!(requeue_interrupted(&conn).unwrap(), 1);
        assert_eq!(get(&conn, a).unwrap().unwrap().state, "queued");
        // Queueing a failed item again retries it.
        enqueue(&conn, &item("chapter", 10), 4).unwrap();
        let again = get(&conn, b).unwrap().unwrap();
        assert_eq!((again.state.as_str(), again.error), ("queued", None));
        finish(&conn, a, 1234, Some("720p"), 9).unwrap();
        let done = by_target(&conn, "episode", 10).unwrap().unwrap();
        assert_eq!(
            (done.state.as_str(), done.bytes, done.quality.as_deref()),
            ("done", 1234, Some("720p"))
        );
        reorder(&conn, &[b, a]).unwrap();
        assert_eq!(all(&conn).unwrap().iter().map(|d| d.id).collect::<Vec<_>>(), [b, a]);
        assert!(!consumed(&conn, &done).unwrap());
    }

    #[test]
    fn a_late_running_step_never_overrides_a_pause() {
        let conn = crate::open_in_memory().unwrap();
        let a = enqueue(&conn, &item("episode", 1), 1).unwrap();
        assert!(set_running(&conn, a, "preparing").unwrap());
        // The user pauses while the task is still fetching the page list; its next step must not resurrect it.
        set_state(&conn, a, "paused", None).unwrap();
        assert!(!set_running(&conn, a, "downloading").unwrap());
        assert_eq!(get(&conn, a).unwrap().unwrap().state, "paused");
        // A failure that landed first stays too.
        set_state(&conn, a, "failed", Some("HTTP 404")).unwrap();
        assert!(!set_running(&conn, a, "downloading").unwrap());
        // Resumed, it runs again.
        set_state(&conn, a, "queued", None).unwrap();
        assert!(set_running(&conn, a, "preparing").unwrap());
        assert!(set_running(&conn, a, "downloading").unwrap());
        // Its task died: the stale row goes back to the queue; a finished one is left alone.
        assert!(requeue_stale(&conn, a).unwrap());
        assert_eq!(get(&conn, a).unwrap().unwrap().state, "queued");
        finish(&conn, a, 1, None, 2).unwrap();
        assert!(!requeue_stale(&conn, a).unwrap());
        assert_eq!(get(&conn, a).unwrap().unwrap().state, "done");
    }

    #[test]
    fn reminders_round_trip() {
        let conn = crate::open_in_memory().unwrap();
        let r = Reminder {
            anilist_id: 5,
            title: "Frieren".into(),
            episode: Some(3),
            airing_at: 100,
            notified_episode: None,
        };
        set_reminder(&conn, &r, 1).unwrap();
        set_reminder(
            &conn,
            &Reminder {
                airing_at: 200,
                ..r.clone()
            },
            2,
        )
        .unwrap();
        mark_reminded(&conn, 5, Some(3)).unwrap();
        let got = reminders(&conn).unwrap();
        assert_eq!((got[0].airing_at, got[0].notified_episode), (200, Some(3)));
        remove_reminder(&conn, 5).unwrap();
        assert!(reminders(&conn).unwrap().is_empty());
    }
}
