//! Tracking and discovery in the app (M3): logins with sessions in the OS keychain, the link store over
//! `manga_sync` / `media_track`, forward-only updates from the reader and player with an Undo, the retry queue, the
//! two-way pull with "tracker is ahead", and the Discover rows. The tracker protocols are `yorin-track`.

pub mod commands;
pub mod discover;
pub mod import;
pub mod titles;

use std::{
    collections::HashMap,
    path::Path,
    sync::{atomic::AtomicBool, Arc, Mutex},
    time::Duration,
};

use serde::{Deserialize, Serialize};
use specta::Type;
use tauri::{AppHandle, Emitter, Manager, Runtime};
use yorin_db::track::{self as tdb, Owner, StateRow, TrackRow};
use yorin_net::Net;
use yorin_track::{
    http::{BoxFuture, Http, HttpRequest, HttpResponse},
    model::{self, now_ms, FailureClass, Kind, TrackEntry, TrackError, TrackerId},
    oauth::Clients,
    rules, Ctx, Session,
};

use crate::{
    commands::AppError,
    manga::Db,
    media::{Keychain, Secrets},
};

pub const EVENT_CHANGED: &str = "tracking-changed";
pub const EVENT_TOAST: &str = "tracking-toast";
pub const EVENT_LOGIN: &str = "tracking-login";

impl From<TrackError> for AppError {
    fn from(e: TrackError) -> Self {
        match e {
            TrackError::Network(m) => AppError::Network(m),
            other => AppError::Source(other.to_string()),
        }
    }
}

/// `yorin-track`'s HTTP over the app's client (public hosts only, 20 s timeout).
pub struct NetHttp(pub Arc<Net>);

impl Http for NetHttp {
    fn send(&self, req: HttpRequest) -> BoxFuture<'_, Result<HttpResponse, TrackError>> {
        Box::pin(async move {
            let mut r = yorin_net::Request::get(req.url);
            r.method = req.method;
            r.headers = req.headers;
            r.body = req.body;
            r.timeout = Some(Duration::from_secs(20));
            let resp = self.0.send(r).await.map_err(|e| TrackError::Network(e.to_string()))?;
            Ok(HttpResponse {
                status: resp.status,
                headers: resp.headers,
                body: resp.body.to_vec(),
            })
        })
    }
}

/// The client ids: build-time env (`YORIN_<TRACKER>_CLIENT_ID`, also filled from the gitignored
/// `apps/desktop/trackers.local.json` by `build.rs`), then `<app config>/trackers.json`, then the defaults.
pub fn resolve_clients(config_dir: &Path) -> Clients {
    let mut c = Clients::defaults();
    let set = |slot: &mut Option<String>, v: Option<&str>| {
        if let Some(v) = v.map(str::trim).filter(|v| !v.is_empty()) {
            *slot = Some(v.to_string());
        }
    };
    set(&mut c.anilist, option_env!("YORIN_ANILIST_CLIENT_ID"));
    set(&mut c.mal, option_env!("YORIN_MAL_CLIENT_ID"));
    set(&mut c.trakt, option_env!("YORIN_TRAKT_CLIENT_ID"));
    set(&mut c.simkl, option_env!("YORIN_SIMKL_CLIENT_ID"));
    if let Ok(text) = std::fs::read_to_string(config_dir.join("trackers.json")) {
        if let Ok(v) = serde_json::from_str::<serde_json::Value>(&text) {
            for (key, tracker) in [
                ("anilist", TrackerId::AniList),
                ("mal", TrackerId::MyAnimeList),
                ("trakt", TrackerId::Trakt),
                ("simkl", TrackerId::Simkl),
            ] {
                let slot = match tracker {
                    TrackerId::AniList => &mut c.anilist,
                    TrackerId::MyAnimeList => &mut c.mal,
                    TrackerId::Trakt => &mut c.trakt,
                    _ => &mut c.simkl,
                };
                set(slot, v[key]["clientId"].as_str());
                if let Some(r) = v[key]["redirect"].as_str().filter(|r| !r.is_empty()) {
                    c.redirects.push((tracker, r.to_string()));
                }
            }
        }
    }
    c
}

pub fn kind_of_media(kind: i64) -> Kind {
    match kind {
        0 => Kind::Anime,
        2 => Kind::Movie,
        _ => Kind::Tv,
    }
}

pub fn row_to_entry(r: &TrackRow) -> TrackEntry {
    TrackEntry {
        tracker_id: r.tracker_id,
        remote_id: r.remote_id,
        library_id: r.library_id,
        title: r.title.clone(),
        progress: r.progress,
        total: r.total,
        status: r.status,
        score: r.score,
        remote_url: r.remote_url.clone(),
        start_date: r.start_date,
        finish_date: r.finish_date,
        private: r.private,
        remote_updated_at: 0,
    }
}

pub fn entry_to_row(e: &TrackEntry) -> TrackRow {
    TrackRow {
        tracker_id: e.tracker_id,
        remote_id: e.remote_id,
        library_id: e.library_id,
        title: e.title.clone(),
        progress: e.progress,
        total: e.total,
        status: e.status,
        score: e.score,
        remote_url: e.remote_url.clone(),
        start_date: e.start_date,
        finish_date: e.finish_date,
        private: e.private,
    }
}

/// A login in progress (browser or PIN).
pub struct PendingLogin {
    pub tracker: TrackerId,
    pub verifier: String,
    pub state: String,
    /// The redirect the authorize page was given (Trakt needs the same one for the token).
    pub redirect: String,
    pub cancel: Arc<AtomicBool>,
}

/// What a forward update told the user, for the toast.
#[derive(Debug, Clone, Serialize, Deserialize, Type)]
#[serde(rename_all = "camelCase")]
pub struct TrackToast {
    pub owner: String,
    pub local_id: u32,
    pub title: String,
    pub detail: String,
    /// "success" | "danger" | "default"
    pub tone: String,
    pub undo: bool,
}

pub struct TrackingState {
    pub db: Db,
    pub http: NetHttp,
    pub clients: Clients,
    secrets: Arc<dyn Secrets>,
    sessions: Mutex<HashMap<TrackerId, Option<Session>>>,
    pub pending: Mutex<Option<PendingLogin>>,
    /// The links as they were before the last automatic update per title, for Undo.
    undo: Mutex<HashMap<(String, i64), Vec<TrackRow>>>,
    pub wake: tokio::sync::Notify,
}

fn account(t: TrackerId) -> String {
    format!("tracker/{}", t.id())
}

impl TrackingState {
    pub fn new(db: Db, net: Arc<Net>, config_dir: &Path) -> Self {
        Self {
            db,
            http: NetHttp(net),
            clients: resolve_clients(config_dir),
            secrets: Arc::new(Keychain),
            sessions: Mutex::new(HashMap::new()),
            pending: Mutex::new(None),
            undo: Mutex::new(HashMap::new()),
            wake: tokio::sync::Notify::new(),
        }
    }

    pub fn conn(&self) -> std::sync::MutexGuard<'_, yorin_db::rusqlite::Connection> {
        self.db.lock().unwrap_or_else(|e| e.into_inner())
    }

    pub fn ctx(&self) -> Ctx<'_> {
        Ctx {
            http: &self.http,
            clients: &self.clients,
        }
    }

    // MARK: Sessions

    pub fn session(&self, t: TrackerId) -> Option<Session> {
        let mut cache = self.sessions.lock().unwrap_or_else(|e| e.into_inner());
        cache
            .entry(t)
            .or_insert_with(|| {
                self.secrets
                    .get(&account(t))
                    .and_then(|j| serde_json::from_str(&j).ok())
            })
            .clone()
    }

    pub fn save_session(&self, t: TrackerId, s: Option<Session>) {
        let json = s.as_ref().and_then(|s| serde_json::to_string(s).ok());
        self.secrets.set(&account(t), json.as_deref());
        self.sessions.lock().unwrap_or_else(|e| e.into_inner()).insert(t, s);
    }

    pub fn logged_in(&self, t: TrackerId) -> bool {
        self.session(t).is_some()
    }

    /// The session, refreshed first when it has expired.
    async fn live_session(&self, t: TrackerId) -> Result<Session, TrackError> {
        let s = self.session(t).ok_or(TrackError::NotLoggedIn)?;
        if s.expired(now_ms()) {
            return self.reauth(t, &s).await;
        }
        Ok(s)
    }

    /// After a 401 (or expiry): a refreshed session, or the login is dropped and `LoginExpired`.
    async fn reauth(&self, t: TrackerId, s: &Session) -> Result<Session, TrackError> {
        match yorin_track::refresh_session(&self.ctx(), t, s).await {
            Ok(fresh) => {
                self.save_session(t, Some(fresh.clone()));
                Ok(fresh)
            }
            Err(TrackError::Network(m)) => Err(TrackError::Network(m)),
            Err(_) => {
                self.save_session(t, None);
                Err(TrackError::LoginExpired(t.name().into()))
            }
        }
    }
}

/// Runs `$call` with a live session for `$t`, refreshing once on a 401.
macro_rules! authed {
    ($state:expr, $t:expr, |$s:ident| $call:expr) => {{
        let mut session = $state.live_session($t).await?;
        let mut tries = 0;
        loop {
            let $s = &session;
            match $call.await {
                Err(TrackError::Unauthorized) if tries == 0 => {
                    tries += 1;
                    session = $state.reauth($t, &session).await?;
                }
                Err(TrackError::Unauthorized) => {
                    $state.save_session($t, None);
                    break Err(TrackError::LoginExpired($t.name().into()));
                }
                other => break other,
            }
        }
    }};
}

impl TrackingState {
    pub async fn search(&self, t: TrackerId, kind: Kind, query: &str) -> Result<Vec<model::SearchHit>, TrackError> {
        let ctx = self.ctx();
        if self.logged_in(t) {
            authed!(self, t, |s| yorin_track::search(&ctx, t, Some(s), kind, query))
        } else {
            yorin_track::search(&ctx, t, None, kind, query).await
        }
    }

    pub async fn bind(&self, t: TrackerId, kind: Kind, hit: &model::SearchHit) -> Result<TrackEntry, TrackError> {
        let ctx = self.ctx();
        authed!(self, t, |s| yorin_track::bind(&ctx, t, s, kind, hit))
    }

    pub async fn pull_one(&self, t: TrackerId, kind: Kind, e: &TrackEntry) -> Result<Option<TrackEntry>, TrackError> {
        let ctx = self.ctx();
        authed!(self, t, |s| yorin_track::pull(&ctx, t, s, kind, e))
    }

    pub async fn push_one(
        &self,
        t: TrackerId,
        kind: Kind,
        e: &TrackEntry,
        previous: Option<&TrackEntry>,
    ) -> Result<TrackEntry, TrackError> {
        let ctx = self.ctx();
        authed!(self, t, |s| yorin_track::push(&ctx, t, s, kind, e, previous))
    }

    pub async fn remove_one(&self, t: TrackerId, kind: Kind, e: &TrackEntry) -> Result<(), TrackError> {
        let ctx = self.ctx();
        authed!(self, t, |s| yorin_track::remove(&ctx, t, s, kind, e))
    }

    pub async fn list_all(&self, t: TrackerId, kind: Kind) -> Result<Vec<yorin_track::ListItem>, TrackError> {
        let ctx = self.ctx();
        authed!(self, t, |s| yorin_track::list(&ctx, t, s, kind))
    }

    // MARK: The link store

    pub fn kind(&self, owner: Owner, local_id: i64) -> Option<Kind> {
        match owner {
            Owner::Manga => Some(Kind::Manga),
            Owner::Media => self
                .conn()
                .query_row("SELECT kind FROM media WHERE _id = ?1", [local_id], |r| {
                    r.get::<_, i64>(0)
                })
                .ok()
                .map(kind_of_media),
        }
    }

    /// The links a title of `kind` uses (a link of the wrong kind from an older build is ignored, never deleted).
    pub fn links(&self, owner: Owner, local_id: i64, kind: Kind) -> Vec<(TrackerId, TrackRow)> {
        let rows = tdb::tracks(&self.conn(), owner, local_id).unwrap_or_default();
        let mut out: Vec<(TrackerId, TrackRow)> = rows
            .into_iter()
            .filter_map(|r| TrackerId::from_id(r.tracker_id).map(|t| (t, r)))
            .filter(|(t, _)| t.allows(kind))
            .collect();
        let order = TrackerId::for_kind(kind);
        out.sort_by_key(|(t, _)| order.iter().position(|o| o == t));
        out
    }

    fn mark(&self, owner: Owner, local_id: i64, t: TrackerId, f: impl FnOnce(&mut StateRow)) {
        let conn = self.conn();
        let mut s = tdb::state(&conn, owner, local_id, t.id())
            .ok()
            .flatten()
            .unwrap_or_else(|| StateRow {
                owner: owner.as_str().into(),
                local_id,
                tracker_id: t.id(),
                state: "synced".into(),
                ..Default::default()
            });
        f(&mut s);
        let _ = tdb::put_state(&conn, &s);
    }

    /// Saves `row` here, then sends it. A transient failure queues it for the retry loop; a login or refusal leaves
    /// it failed with the reason. Returns the error, if any.
    pub async fn send(
        &self,
        owner: Owner,
        local_id: i64,
        kind: Kind,
        t: TrackerId,
        row: TrackRow,
        previous: Option<TrackRow>,
    ) -> Option<TrackError> {
        let now = now_ms();
        let _ = tdb::save_track(&self.conn(), owner, local_id, &row);
        let prev_json = previous
            .as_ref()
            .and_then(|p| serde_json::to_string(&row_to_entry(p)).ok());
        self.mark(owner, local_id, t, |s| {
            s.local_updated_at = now;
            s.previous_json = prev_json.clone();
        });
        let prev_entry = previous.as_ref().map(row_to_entry);
        match self.push_one(t, kind, &row_to_entry(&row), prev_entry.as_ref()).await {
            Ok(sent) => {
                let mut saved = entry_to_row(&sent);
                // Keep what the user set; take only the ids the tracker assigned.
                saved.title = if saved.title.is_empty() {
                    row.title.clone()
                } else {
                    saved.title
                };
                let _ = tdb::save_track(&self.conn(), owner, local_id, &saved);
                self.mark(owner, local_id, t, |s| {
                    s.state = "synced".into();
                    s.last_synced_at = now_ms();
                    s.attempts = 0;
                    s.error = None;
                    s.failure = None;
                    s.previous_json = None;
                });
                None
            }
            Err(e) => {
                self.fail(owner, local_id, t, &e);
                Some(e)
            }
        }
    }

    fn fail(&self, owner: Owner, local_id: i64, t: TrackerId, e: &TrackError) {
        let class = e.class();
        self.mark(owner, local_id, t, |s| {
            s.attempts += 1;
            s.error = Some(e.to_string());
            match class {
                FailureClass::Transient => {
                    s.state = "queued".into();
                    s.failure = Some("transient".into());
                    s.next_attempt_at = now_ms() + rules::retry_delay(s.attempts);
                }
                FailureClass::Login => {
                    s.state = "failed".into();
                    s.failure = Some("login".into());
                }
                FailureClass::Rejected => {
                    s.state = "failed".into();
                    s.failure = Some("rejected".into());
                }
            }
        });
        self.wake.notify_one();
    }

    /// Sends one queued or failed link again now (the Retry button, and the retry loop).
    pub async fn retry(&self, owner: Owner, local_id: i64, t: TrackerId) -> Option<TrackError> {
        let kind = self.kind(owner, local_id)?;
        let row = tdb::track(&self.conn(), owner, local_id, t.id()).ok().flatten()?;
        let previous = tdb::state(&self.conn(), owner, local_id, t.id())
            .ok()
            .flatten()
            .and_then(|s| s.previous_json)
            .and_then(|j| serde_json::from_str::<TrackEntry>(&j).ok())
            .map(|e| entry_to_row(&e));
        if !self.logged_in(t) {
            let e = TrackError::NotLoggedIn;
            self.fail(owner, local_id, t, &e);
            return Some(e);
        }
        self.send(owner, local_id, kind, t, row, previous).await
    }

    pub async fn retry_due(&self) {
        let due = tdb::due(&self.conn(), now_ms()).unwrap_or_default();
        for s in due {
            let (Some(owner), Some(t)) = (Owner::parse(&s.owner), TrackerId::from_id(s.tracker_id)) else {
                continue;
            };
            let _ = self.retry(owner, s.local_id, t).await;
        }
    }

    // MARK: Forward-only updates from the reader and player

    /// After a chapter is read, an episode watched or a movie finished: every logged-in link moves forward (never
    /// back), with the status rules; the previous rows are kept for Undo. `progress` is in tracker units.
    pub async fn on_progress(
        &self,
        owner: Owner,
        local_id: i64,
        progress: f64,
        airing: Option<bool>,
    ) -> Option<TrackToast> {
        let kind = self.kind(owner, local_id)?;
        let now = now_ms();
        let mut sent = vec![];
        let mut failed = vec![];
        let mut previous = vec![];
        let mut completed = false;
        let mut movie_again = false;
        for (t, row) in self.links(owner, local_id, kind) {
            if !self.logged_in(t) {
                continue;
            }
            let entry = row_to_entry(&row);
            let next = match kind {
                Kind::Manga => rules::manga_progressed(&entry, progress, now),
                Kind::Anime => rules::anime_after_watching(&entry, progress as i64, airing, now),
                Kind::Tv => rules::tv_after_watching(&entry, progress as i64, now),
                Kind::Movie => {
                    if rules::is_movie_rewatch(&entry) {
                        movie_again = true;
                    }
                    rules::movie_watched(&entry, now)
                }
            };
            let Some(next) = next else { continue };
            completed |= next.status == model::WatchStatus::Completed.stored()
                || (kind == Kind::Manga && next.status == model::manga_status::completed(t));
            previous.push(row.clone());
            match self
                .send(owner, local_id, kind, t, entry_to_row(&next), Some(row))
                .await
            {
                None => sent.push(t),
                Some(e) if e.class() == FailureClass::Transient => sent.push(t),
                Some(_) => failed.push(t),
            }
        }
        if previous.is_empty() {
            let _ = movie_again;
            return None;
        }
        self.undo
            .lock()
            .unwrap_or_else(|e| e.into_inner())
            .insert((owner.as_str().into(), local_id), previous);
        let title = if !failed.is_empty() {
            format!("Couldn't update {}", rules::names(&failed))
        } else {
            rules::updated_message(&sent, kind, progress, completed)
        };
        Some(TrackToast {
            owner: owner.as_str().into(),
            local_id: local_id as u32,
            title,
            detail: tdb_title(&self.conn(), owner, local_id),
            tone: if failed.is_empty() { "success" } else { "danger" }.into(),
            undo: failed.len() < previous_len(&self.undo, owner, local_id),
        })
    }

    /// Puts back the links as they were before the last automatic update (and tells the trackers).
    pub async fn undo(&self, owner: Owner, local_id: i64) -> bool {
        let Some(rows) = self
            .undo
            .lock()
            .unwrap_or_else(|e| e.into_inner())
            .remove(&(owner.as_str().to_string(), local_id))
        else {
            return false;
        };
        let Some(kind) = self.kind(owner, local_id) else {
            return false;
        };
        for row in rows {
            let Some(t) = TrackerId::from_id(row.tracker_id) else {
                continue;
            };
            let current = tdb::track(&self.conn(), owner, local_id, t.id()).ok().flatten();
            let _ = self.send(owner, local_id, kind, t, row, current).await;
        }
        true
    }
}

fn previous_len(undo: &Mutex<HashMap<(String, i64), Vec<TrackRow>>>, owner: Owner, local_id: i64) -> usize {
    undo.lock()
        .unwrap_or_else(|e| e.into_inner())
        .get(&(owner.as_str().to_string(), local_id))
        .map(Vec::len)
        .unwrap_or(0)
}

fn tdb_title(conn: &yorin_db::rusqlite::Connection, owner: Owner, local_id: i64) -> String {
    let sql = match owner {
        Owner::Manga => "SELECT title FROM mangas WHERE _id = ?1",
        Owner::Media => "SELECT title FROM media WHERE _id = ?1",
    };
    conn.query_row(sql, [local_id], |r| r.get(0)).unwrap_or_default()
}

/// Called by the reader when a chapter is finished. Runs in the background and emits a toast.
pub fn chapter_read<R: Runtime>(app: &AppHandle<R>, chapter_id: i64) {
    let Some(state) = app.try_state::<Arc<TrackingState>>() else {
        return;
    };
    let state = state.inner().clone();
    let app = app.clone();
    tauri::async_runtime::spawn(async move {
        let found = {
            let conn = state.conn();
            yorin_db::manga::chapter(&conn, chapter_id).ok().flatten()
        };
        let Some(ch) = found else { return };
        if ch.chapter_number <= 0.0 {
            return;
        }
        if let Some(toast) = state
            .on_progress(Owner::Manga, ch.manga_id as i64, ch.chapter_number, None)
            .await
        {
            let _ = app.emit(EVENT_TOAST, toast);
        }
        let _ = app.emit(EVENT_CHANGED, ());
    });
}

/// Called by the player when an episode (or movie) counts as watched.
pub fn episode_watched<R: Runtime>(app: &AppHandle<R>, episode_id: i64) {
    let Some(state) = app.try_state::<Arc<TrackingState>>() else {
        return;
    };
    let state = state.inner().clone();
    let app = app.clone();
    tauri::async_runtime::spawn(async move {
        let found = {
            let conn = state.conn();
            conn.query_row(
                "SELECT e.media_id, e.episode_number, e.season_number, m.kind, m.status, \
                   (SELECT COUNT(*) FROM media_episode x WHERE x.media_id = e.media_id AND x.episode_number >= 1) \
                 FROM media_episode e JOIN media m ON m._id = e.media_id WHERE e._id = ?1",
                [episode_id],
                |r| {
                    Ok((
                        r.get::<_, i64>(0)?,
                        r.get::<_, f64>(1)?,
                        r.get::<_, f64>(2)?,
                        r.get::<_, i64>(3)?,
                        r.get::<_, i64>(4)?,
                    ))
                },
            )
            .ok()
        };
        let Some((media_id, number, season, kind, status)) = found else {
            return;
        };
        let progress = match kind_of_media(kind) {
            Kind::Anime => rules::tracker_episode(number, 0).map(|n| n as f64),
            Kind::Tv => rules::tv_code::of(number, season).map(|c| c as f64),
            Kind::Movie => Some(1.0),
            Kind::Manga => None,
        };
        let Some(progress) = progress else { return };
        // SAnime status 1 = ongoing (still airing): never completed by the last known episode.
        let airing = Some(status == 1);
        if let Some(toast) = state.on_progress(Owner::Media, media_id, progress, airing).await {
            let _ = app.emit(EVENT_TOAST, toast);
        }
        let _ = app.emit(EVENT_CHANGED, ());
    });
}

/// The retry loop: wakes at the next due time (or every 5 minutes, or when something fails) while the app runs.
pub fn start_retry_loop<R: Runtime>(app: AppHandle<R>, state: Arc<TrackingState>) {
    tauri::async_runtime::spawn(async move {
        loop {
            let next = tdb::next_due(&state.conn()).ok().flatten();
            let wait = next.map(|n| (n - now_ms()).clamp(1_000, 300_000)).unwrap_or(300_000);
            tokio::select! {
                _ = tokio::time::sleep(Duration::from_millis(wait as u64)) => {}
                _ = state.wake.notified() => {
                    tokio::time::sleep(Duration::from_millis(500)).await;
                }
            }
            let before = tdb::pending(&state.conn()).map(|p| p.len()).unwrap_or(0);
            state.retry_due().await;
            let after = tdb::pending(&state.conn()).map(|p| p.len()).unwrap_or(0);
            if before != after {
                let _ = app.emit(EVENT_CHANGED, ());
            }
        }
    });
}
