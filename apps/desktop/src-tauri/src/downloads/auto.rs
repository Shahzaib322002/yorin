//! Automatic downloads (iOS `AutoDownloads`): new chapters of the chosen categories after a library update (only
//! unread ones, only for series that already had chapters), and the rolling window that keeps the next N unwatched
//! episodes of anime and shows downloaded. Rows are queued with `auto` set: the scheduler holds them while the OS
//! says the computer is on battery or a metered connection, and they never go past the storage limit.

use std::{
    collections::BTreeSet,
    sync::{Arc, OnceLock},
    time::Duration,
};

use tauri::{AppHandle, Emitter, Manager, Runtime};
use yorin_db::media as medb;
use yorin_downloads::auto::{rolling_count, rolling_selection, should_download_new, EpisodeSlot};

use super::{commands::enqueue_ids, Downloads, EVENT_CHANGED};

fn wake() -> &'static tokio::sync::Notify {
    static WAKE: OnceLock<tokio::sync::Notify> = OnceLock::new();
    WAKE.get_or_init(tokio::sync::Notify::new)
}

/// Asks for a rolling pass soon (an episode was watched, the library or the settings changed).
pub fn nudge<R: Runtime>(_app: &AppHandle<R>) {
    wake().notify_one();
}

/// The rolling pass: two minutes after launch, then every 30 minutes or a few seconds after a nudge.
pub fn start<R: Runtime>(app: AppHandle<R>) {
    tauri::async_runtime::spawn(async move {
        tokio::time::sleep(Duration::from_secs(120)).await;
        loop {
            rolling_pass(&app);
            if tokio::time::timeout(Duration::from_secs(30 * 60), wake().notified())
                .await
                .is_ok()
            {
                tokio::time::sleep(Duration::from_secs(5)).await;
            }
        }
    });
}

/// Whether automatic downloads may add more: under 95 % of the storage limit (or no limit).
fn has_room(dl: &Downloads) -> bool {
    let limit = dl.prefs.get().downloads.limit_gb as u64 * 1_000_000_000;
    limit == 0 || dl.used_bytes() < limit / 100 * 95
}

/// New chapters of one series after the library update refreshed it (`since` is when its refresh started).
/// `categories` are its category ids; `had_chapters` keeps a series just added from downloading everything.
pub fn new_chapters<R: Runtime>(app: &AppHandle<R>, manga_id: u32, categories: &[u32], since: i64, had_chapters: bool) {
    let Some(dl) = app.try_state::<Arc<Downloads>>() else {
        return;
    };
    let prefs = dl.prefs.get();
    let a = &prefs.auto;
    let included: BTreeSet<String> = a.chapter_categories.iter().cloned().collect();
    let excluded: BTreeSet<String> = a.chapter_excluded.iter().cloned().collect();
    if !a.new_chapters || !had_chapters || !should_download_new(true, categories, &included, &excluded) {
        return;
    }
    if !has_room(&dl) {
        return;
    }
    let queued = {
        let conn = dl.conn();
        let ids: Vec<i64> = conn
            .prepare(
                "SELECT _id FROM chapters WHERE manga_id = ?1 AND read = 0 AND date_fetch >= ?2 ORDER BY date_fetch",
            )
            .and_then(|mut s| {
                s.query_map([i64::from(manga_id), since], |r| r.get(0))?
                    .collect::<Result<Vec<i64>, _>>()
            })
            .unwrap_or_default();
        enqueue_ids(&conn, "chapter", &ids, &prefs.downloads.quality, true).unwrap_or(0)
    };
    if queued > 0 {
        dl.wake();
        let _ = app.emit(EVENT_CHANGED, ());
    }
}

/// Keeps the next N unwatched episodes of every anime and show in the library queued (N per title or the default).
pub fn rolling_pass<R: Runtime>(app: &AppHandle<R>) -> u32 {
    let Some(dl) = app.try_state::<Arc<Downloads>>() else {
        return 0;
    };
    let prefs = dl.prefs.get();
    let a = &prefs.auto;
    if !a.rolling_episodes && a.rolling_titles.values().all(|n| *n == 0) {
        return 0;
    }
    if !has_room(&dl) {
        return 0;
    }
    let queued = {
        let conn = dl.conn();
        let entries = medb::library(&conn, &[medb::MediaKind::Anime, medb::MediaKind::Tv], &|_| {
            String::new()
        })
        .unwrap_or_default();
        let mut queued = 0;
        for e in entries {
            let n = rolling_count(
                a.rolling_titles.get(&e.id.to_string()).copied(),
                a.rolling_episodes,
                a.rolling_count,
            );
            if n == 0 {
                continue;
            }
            let slots: Vec<EpisodeSlot> = medb::episodes(&conn, i64::from(e.id))
                .unwrap_or_default()
                .iter()
                .map(|x| EpisodeSlot {
                    id: i64::from(x.id),
                    season: x.season,
                    number: x.number,
                    seen: x.seen,
                })
                .collect();
            let ids = rolling_selection(&slots, n as usize);
            queued += enqueue_ids(&conn, "episode", &ids, &prefs.downloads.quality, true).unwrap_or(0);
        }
        queued
    };
    if queued > 0 {
        dl.wake();
        let _ = app.emit(EVENT_CHANGED, ());
    }
    queued
}
