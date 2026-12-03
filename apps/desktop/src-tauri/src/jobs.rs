//! Background checks while the app or the tray is alive (plan §1.7, §2.10): the library update for new chapters (only
//! the titles that are due, by the same rules as a manual update: Settings › Library › Global update) and an episode
//! check for anime and TV in the library, every `check_hours` (default 6), and airing reminders ("Remind
//! me" on the schedule) checked every minute. Once a reminded episode has aired, the reminder moves on to the next
//! episode by itself (AniList's `nextAiringEpisode`), or goes away when nothing more is scheduled. No OS background
//! service.

use std::{
    collections::HashMap,
    sync::{Arc, Mutex},
    time::{Duration, Instant},
};

use serde::{Deserialize, Serialize};
use specta::Type;
use tauri::{AppHandle, Manager, Runtime, State};
use yorin_db::{downloads as ddb, manga::now_ms, media as medb, rusqlite::OptionalExtension};

use crate::{
    commands::AppError, manga::MangaState, media::MediaState, notify::Route, prefs::Prefs, tracking::TrackingState,
};

/// A reminder whose air time passed longer ago than this (the app was closed) is moved on without a notification.
const STALE_MS: i64 = 6 * 3600 * 1000;
/// How often one reminder asks AniList for its next episode while AniList hasn't moved on yet.
const ROLL_RETRY: Duration = Duration::from_secs(30 * 60);

pub fn start<R: Runtime>(app: AppHandle<R>) {
    let reminders = app.clone();
    tauri::async_runtime::spawn(async move {
        loop {
            check_reminders(&reminders);
            roll_reminders(&reminders).await;
            tokio::time::sleep(Duration::from_secs(60)).await;
        }
    });
    tauri::async_runtime::spawn(async move {
        tokio::time::sleep(Duration::from_secs(120)).await;
        loop {
            let prefs = app.state::<Arc<Prefs>>().inner().clone();
            let n = prefs.get().notifications;
            let due = n.check_hours > 0 && now_ms() as f64 - n.last_check >= n.check_hours as f64 * 3_600_000.0;
            if due {
                let _ = prefs.update(|p| p.notifications.last_check = now_ms() as f64);
                if n.new_chapters {
                    let state: State<'_, Arc<MangaState>> = app.state();
                    let _ = crate::manga::commands::library_update_start(app.clone(), state, None, None).await;
                }
                if n.new_episodes {
                    check_episodes(&app).await;
                }
            }
            tokio::time::sleep(Duration::from_secs(15 * 60)).await;
        }
    });
}

fn kind_path(kind: medb::MediaKind) -> &'static str {
    match kind {
        medb::MediaKind::Anime => "anime",
        medb::MediaKind::Tv => "tv",
        medb::MediaKind::Movie => "movie",
    }
}

/// The app mode a media kind lives in.
fn kind_mode(kind: medb::MediaKind) -> &'static str {
    if kind == medb::MediaKind::Anime {
        "anime"
    } else {
        "movies"
    }
}

/// Refreshes anime and TV in the library from their sources and notifies about new episodes. One show opens its
/// page, several open the library.
async fn check_episodes<R: Runtime>(app: &AppHandle<R>) {
    let media = app.state::<Arc<MediaState>>().inner().clone();
    let entries = {
        let conn = media.conn();
        medb::library(&conn, &[medb::MediaKind::Anime, medb::MediaKind::Tv], &|_| {
            String::new()
        })
        .unwrap_or_default()
    };
    let mut found: Vec<(String, usize, u32, medb::MediaKind)> = vec![];
    for e in entries {
        let before = media.conn().query_row(
            "SELECT COUNT(*) FROM media_episode WHERE media_id = ?1",
            [e.id as i64],
            |r| r.get::<_, i64>(0),
        );
        if crate::media::commands::refresh_media(&media, e.id as i64)
            .await
            .is_err()
        {
            continue;
        }
        let after = media.conn().query_row(
            "SELECT COUNT(*) FROM media_episode WHERE media_id = ?1",
            [e.id as i64],
            |r| r.get::<_, i64>(0),
        );
        if let (Ok(b), Ok(a)) = (before, after) {
            if a > b && b > 0 {
                found.push((e.title.clone(), (a - b) as usize, e.id, e.kind));
            }
        }
        tokio::time::sleep(Duration::from_millis(500)).await;
    }
    if found.is_empty() {
        return;
    }
    crate::downloads::auto::nudge(app);
    let total: usize = found.iter().map(|f| f.1).sum();
    let (body, route) = if found.len() == 1 {
        let (title, _, id, kind) = &found[0];
        let title = crate::tracking::titles::shown(app, &media.conn(), title, kind_path(*kind));
        (
            format!("{title}: {}", crate::notify::grouped(total, 1, "new episode")),
            Route::in_mode(format!("/title/{}/{id}", kind_path(*kind)), kind_mode(*kind)),
        )
    } else {
        (
            crate::notify::grouped(total, found.len(), "new episode"),
            Route::in_mode("/library", kind_mode(found[0].3)),
        )
    };
    crate::notify::show_to(app, "New episodes", &body, Some(route));
    let _ = tauri::Emitter::emit(app, crate::media::commands::EVENT_MEDIA_CHANGED, ());
}

/// Where an airing reminder leads: the show's page when it's in the library (linked to AniList by tracking or an
/// external id), otherwise a search of your sources for the title, as Discover does.
fn reminder_route(conn: &yorin_db::rusqlite::Connection, r: &ddb::Reminder) -> Route {
    let found: Option<(i64, i64)> = conn
        .query_row(
            "SELECT m._id, m.kind FROM media m WHERE m.favorite = 1 AND (\
             EXISTS (SELECT 1 FROM media_track t WHERE t.media_id = m._id AND t.tracker_id = ?1 AND t.remote_id = ?2) \
             OR EXISTS (SELECT 1 FROM media_external_id x WHERE x.media_id = m._id AND x.provider = 'anilist' \
             AND x.value = ?3)) ORDER BY m.date_added DESC LIMIT 1",
            yorin_db::rusqlite::params![
                yorin_track::TrackerId::AniList.id(),
                r.anilist_id,
                r.anilist_id.to_string()
            ],
            |row| Ok((row.get(0)?, row.get(1)?)),
        )
        .optional()
        .ok()
        .flatten();
    match found {
        Some((id, kind)) => {
            let kind = medb::MediaKind::from_db(kind);
            Route::in_mode(format!("/title/{}/{id}", kind_path(kind)), kind_mode(kind))
        }
        None => {
            let q: String = url::form_urlencoded::byte_serialize(r.title.as_bytes()).collect();
            Route::in_mode(format!("/search?q={q}"), "anime")
        }
    }
}

/// Reminders whose air time has come are notified once per episode (not when it aired long ago, while the app was
/// closed).
fn check_reminders<R: Runtime>(app: &AppHandle<R>) {
    let Some(prefs) = app.try_state::<Arc<Prefs>>() else {
        return;
    };
    let Some(media) = app.try_state::<Arc<MediaState>>() else {
        return;
    };
    let now = now_ms();
    let due: Vec<ddb::Reminder> = ddb::reminders(&media.conn())
        .unwrap_or_default()
        .into_iter()
        .filter(|r| r.airing_at <= now && r.notified_episode != r.episode.or(Some(-1)))
        .collect();
    let wanted = prefs.get().notifications.airing;
    for r in due {
        if wanted && now - r.airing_at < STALE_MS {
            let body = match r.episode {
                Some(e) => format!("Episode {e} of {} is airing now", r.title),
                None => format!("{} is airing now", r.title),
            };
            let route = reminder_route(&media.conn(), &r);
            crate::notify::show_to(app.app_handle(), "Airing now", &body, Some(route));
        }
        let _ = ddb::mark_reminded(&media.conn(), r.anilist_id, r.episode.or(Some(-1)));
    }
}

/// After an episode aired, moves its reminder to the next one (or removes it when nothing more is scheduled).
async fn roll_reminders<R: Runtime>(app: &AppHandle<R>) {
    static TRIED: Mutex<Option<HashMap<i64, Instant>>> = Mutex::new(None);
    let (Some(media), Some(tracking)) = (
        app.try_state::<Arc<MediaState>>().map(|m| m.inner().clone()),
        app.try_state::<Arc<TrackingState>>().map(|t| t.inner().clone()),
    ) else {
        return;
    };
    let now = now_ms();
    let aired: Vec<ddb::Reminder> = ddb::reminders(&media.conn())
        .unwrap_or_default()
        .into_iter()
        .filter(|r| r.airing_at <= now && r.notified_episode == r.episode.or(Some(-1)))
        .collect();
    for r in aired {
        {
            let mut guard = TRIED.lock().unwrap_or_else(|e| e.into_inner());
            let tried = guard.get_or_insert_with(HashMap::new);
            if tried.get(&r.anilist_id).is_some_and(|t| t.elapsed() < ROLL_RETRY) {
                continue;
            }
            tried.insert(r.anilist_id, Instant::now());
        }
        let next = yorin_track::anilist::next_airing(&tracking.ctx(), r.anilist_id).await;
        match next_step(&r, next.ok(), now) {
            Roll::Move { episode, airing_at } => {
                let _ = ddb::roll_reminder(&media.conn(), r.anilist_id, episode, airing_at);
            }
            Roll::Remove => {
                let _ = ddb::remove_reminder(&media.conn(), r.anilist_id);
            }
            Roll::Later => {}
        }
    }
}

#[derive(Debug, PartialEq)]
enum Roll {
    Move { episode: i64, airing_at: i64 },
    Remove,
    Later,
}

/// What to do with an aired reminder given AniList's answer: `None` = the request failed, `Some(None)` = nothing
/// more scheduled, `Some(Some((seconds, episode)))` = the next airing.
fn next_step(r: &ddb::Reminder, answer: Option<Option<(i64, i64)>>, now: i64) -> Roll {
    match answer {
        None => Roll::Later,
        Some(None) => Roll::Remove,
        Some(Some((at_s, episode))) => {
            let at = at_s * 1000;
            // AniList may still list the episode that just aired for a while.
            if at <= now || r.episode.is_some_and(|e| episode <= e) {
                Roll::Later
            } else {
                Roll::Move { episode, airing_at: at }
            }
        }
    }
}

#[derive(Debug, Clone, Serialize, Deserialize, Type)]
#[serde(rename_all = "camelCase")]
pub struct ReminderItem {
    pub anilist_id: u32,
    pub title: String,
    pub episode: Option<u32>,
    /// ms since the epoch.
    pub airing_at: f64,
}

#[tauri::command]
#[specta::specta]
pub async fn reminders_list(media: State<'_, Arc<MediaState>>) -> Result<Vec<ReminderItem>, AppError> {
    Ok(ddb::reminders(&media.conn())?
        .into_iter()
        .map(|r| ReminderItem {
            anilist_id: r.anilist_id as u32,
            title: r.title,
            episode: r.episode.map(|e| e as u32),
            airing_at: r.airing_at as f64,
        })
        .collect())
}

/// "Remind me": a notification when this episode airs (the schedule row passes the next airing). Later episodes
/// follow by themselves.
#[tauri::command]
#[specta::specta]
pub async fn reminder_set(media: State<'_, Arc<MediaState>>, item: ReminderItem) -> Result<(), AppError> {
    ddb::set_reminder(
        &media.conn(),
        &ddb::Reminder {
            anilist_id: item.anilist_id as i64,
            title: item.title,
            episode: item.episode.map(i64::from),
            airing_at: item.airing_at as i64,
            notified_episode: None,
        },
        now_ms(),
    )?;
    Ok(())
}

#[tauri::command]
#[specta::specta]
pub async fn reminder_remove(media: State<'_, Arc<MediaState>>, anilist_id: u32) -> Result<(), AppError> {
    ddb::remove_reminder(&media.conn(), anilist_id as i64)?;
    Ok(())
}

/// A test notification from Settings, so the user can allow them in the OS prompt. A click opens Downloads, which
/// shows whether clicks reach the app on this OS.
#[tauri::command]
#[specta::specta]
pub fn notifications_test<R: Runtime>(app: AppHandle<R>) {
    crate::notify::show_to(
        &app,
        "Yorin",
        "Notifications are on. Click to open Downloads.",
        Some(Route::to("/downloads")),
    );
}

#[cfg(test)]
mod tests {
    use super::*;

    fn reminder(episode: i64, airing_at: i64) -> ddb::Reminder {
        ddb::Reminder {
            anilist_id: 1,
            title: "Frieren".into(),
            episode: Some(episode),
            airing_at,
            notified_episode: Some(episode),
        }
    }

    #[test]
    fn an_aired_reminder_moves_to_the_next_episode() {
        let now = 1_000_000_000;
        let r = reminder(5, now - 60_000);
        assert_eq!(
            next_step(&r, Some(Some((now / 1000 + 7 * 86_400, 6))), now),
            Roll::Move {
                episode: 6,
                airing_at: now + 7 * 86_400_000
            }
        );
        // AniList not moved on yet, a failed request: try later. Nothing scheduled: the reminder goes.
        assert_eq!(next_step(&r, Some(Some((now / 1000 - 60, 5))), now), Roll::Later);
        assert_eq!(next_step(&r, Some(Some((now / 1000 + 60, 5))), now), Roll::Later);
        assert_eq!(next_step(&r, None, now), Roll::Later);
        assert_eq!(next_step(&r, Some(None), now), Roll::Remove);
    }
}
