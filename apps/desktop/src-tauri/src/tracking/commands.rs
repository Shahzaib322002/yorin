//! Tracking IPC (`src/lib/tracking/types.ts` is the TypeScript side). Tokens never cross: the webview sees only
//! whether a tracker is logged in and the account name.

use std::{
    sync::{atomic::Ordering, Arc},
    time::Duration,
};

use serde::{Deserialize, Serialize};
use specta::Type;
use tauri::{AppHandle, Emitter, Manager, Runtime, State};
use yorin_db::track::{self as tdb, Owner};
use yorin_track::{
    model::{self, now_ms, Kind, LoginKind, SearchHit, TrackEntry, TrackError, TrackerId},
    oauth, rules, ListItem,
};

use super::{entry_to_row, row_to_entry, PendingLogin, TrackingState, EVENT_CHANGED, EVENT_LOGIN};
use crate::{commands::AppError, manga::protocol::img_url};

type St<'a> = State<'a, Arc<TrackingState>>;

fn owner(s: &str) -> Result<Owner, AppError> {
    Owner::parse(s).ok_or_else(|| AppError::NotFound(format!("Unknown owner {s}")))
}

fn changed<R: Runtime>(app: &AppHandle<R>) {
    let _ = app.emit(EVENT_CHANGED, ());
}

#[derive(Debug, Clone, Serialize, Deserialize, Type)]
#[serde(rename_all = "camelCase")]
pub struct TrackerInfo {
    pub tracker: TrackerId,
    pub name: String,
    pub short: String,
    pub color: String,
    pub login_kind: LoginKind,
    pub kinds: Vec<Kind>,
    pub logged_in: bool,
    pub username: Option<String>,
    /// False when a browser login has no desktop client id yet.
    pub configured: bool,
    /// The redirect to register on the tracker's app.
    pub redirect: String,
    pub setup_hint: Option<String>,
}

fn info(state: &TrackingState, t: TrackerId) -> TrackerInfo {
    let session = state.session(t);
    let configured = state.clients.configured(t);
    TrackerInfo {
        tracker: t,
        name: t.name().into(),
        short: t.short().into(),
        color: t.color().into(),
        login_kind: t.login_kind(),
        kinds: t.kinds(),
        logged_in: session.is_some(),
        username: session.map(|s| s.username).filter(|u| !u.is_empty()),
        configured,
        redirect: state.clients.redirect(t),
        setup_hint: state.clients.id(t).err().map(|e| e.to_string()),
    }
}

#[derive(Debug, Clone, Serialize, Deserialize, Type)]
pub struct Choice {
    pub value: f64,
    pub label: String,
}

#[derive(Debug, Clone, Serialize, Deserialize, Type)]
#[serde(rename_all = "camelCase")]
pub struct TrackLink {
    pub tracker: TrackerId,
    pub entry: TrackEntry,
    pub status_title: String,
    pub progress_label: String,
    pub score_label: Option<String>,
    /// synced | queued | failed
    pub state: String,
    pub error: Option<String>,
    /// transient | login | rejected
    pub failure: Option<String>,
    pub statuses: Vec<Choice>,
    pub scores: Vec<Choice>,
}

#[derive(Debug, Clone, Serialize, Deserialize, Type)]
#[serde(rename_all = "camelCase")]
pub struct Ahead {
    pub tracker: TrackerId,
    pub progress: f64,
    pub message: String,
}

#[derive(Debug, Clone, Serialize, Deserialize, Type)]
#[serde(rename_all = "camelCase")]
pub struct TitleTracking {
    pub owner: String,
    pub local_id: u32,
    pub kind: Kind,
    pub title: String,
    pub links: Vec<TrackLink>,
    /// The trackers this kind uses, logged in or not.
    pub trackers: Vec<TrackerInfo>,
    pub ahead: Option<Ahead>,
    /// Furthest local progress in tracker units.
    pub local_progress: f64,
}

fn link(
    state: &TrackingState,
    owner: Owner,
    local_id: i64,
    kind: Kind,
    t: TrackerId,
    row: &tdb::TrackRow,
) -> TrackLink {
    let st = tdb::state(&state.conn(), owner, local_id, t.id()).ok().flatten();
    let score10 = model::score_10(t, kind, row.score);
    TrackLink {
        tracker: t,
        entry: row_to_entry(row),
        status_title: model::status_title(t, kind, row.status),
        progress_label: rules::progress_label(kind, row.progress, row.total),
        score_label: (score10 > 0.0).then(|| format!("★{}", (score10 * 10.0).round() / 10.0)),
        state: st.as_ref().map(|s| s.state.clone()).unwrap_or_else(|| "synced".into()),
        error: st.as_ref().and_then(|s| s.error.clone()),
        failure: st.and_then(|s| s.failure),
        statuses: model::statuses(t, kind)
            .into_iter()
            .map(|(v, l)| Choice {
                value: v as f64,
                label: l,
            })
            .collect(),
        scores: model::score_choices(t, kind)
            .into_iter()
            .map(|(v, l)| Choice { value: v, label: l })
            .collect(),
    }
}

pub fn title_tracking(state: &TrackingState, owner: Owner, local_id: i64) -> Result<TitleTracking, AppError> {
    let kind = state
        .kind(owner, local_id)
        .ok_or_else(|| AppError::NotFound("This title isn't stored".into()))?;
    let links: Vec<TrackLink> = state
        .links(owner, local_id, kind)
        .iter()
        .map(|(t, r)| link(state, owner, local_id, kind, *t, r))
        .collect();
    let local_progress = tdb::local_progress(&state.conn(), owner, local_id).unwrap_or(0.0);
    let entries: Vec<TrackEntry> = links
        .iter()
        .filter(|l| state.logged_in(l.tracker))
        .map(|l| l.entry.clone())
        .collect();
    let ahead = rules::ahead(&entries, local_progress).and_then(|(id, p)| {
        let t = TrackerId::from_id(id)?;
        Some(Ahead {
            tracker: t,
            progress: p,
            message: rules::ahead_message(t, kind, p),
        })
    });
    Ok(TitleTracking {
        owner: owner.as_str().into(),
        local_id: local_id as u32,
        kind,
        title: super::tdb_title(&state.conn(), owner, local_id),
        links,
        trackers: TrackerId::for_kind(kind).iter().map(|t| info(state, *t)).collect(),
        ahead,
        local_progress,
    })
}

// MARK: Accounts and logins

#[tauri::command]
#[specta::specta]
pub async fn tracker_accounts(state: St<'_>) -> Result<Vec<TrackerInfo>, AppError> {
    Ok(TrackerId::ALL.iter().map(|t| info(&state, *t)).collect())
}

#[derive(Debug, Clone, Serialize, Deserialize, Type)]
#[serde(rename_all = "camelCase")]
pub struct LoginStart {
    /// The page the browser opened (also shown as a link).
    pub url: Option<String>,
    /// Simkl: the code to enter at `url`.
    pub user_code: Option<String>,
}

#[derive(Debug, Clone, Serialize, Deserialize, Type)]
#[serde(rename_all = "camelCase")]
pub struct LoginEvent {
    pub tracker: TrackerId,
    pub ok: bool,
    pub error: Option<String>,
    pub username: Option<String>,
}

fn finish_login<R: Runtime>(
    app: &AppHandle<R>,
    state: &TrackingState,
    t: TrackerId,
    r: Result<model::Session, TrackError>,
) {
    let event = match r {
        Ok(s) => {
            let username = Some(s.username.clone()).filter(|u| !u.is_empty());
            state.save_session(t, Some(s));
            // Links that failed for want of a login go again.
            let pending = tdb::pending(&state.conn()).unwrap_or_default();
            for p in pending {
                if p.tracker_id == t.id() && p.failure.as_deref() == Some("login") {
                    let mut p = p;
                    p.state = "queued".into();
                    p.next_attempt_at = 0;
                    let _ = tdb::put_state(&state.conn(), &p);
                }
            }
            state.wake.notify_one();
            LoginEvent {
                tracker: t,
                ok: true,
                error: None,
                username,
            }
        }
        Err(e) => LoginEvent {
            tracker: t,
            ok: false,
            error: Some(e.to_string()),
            username: None,
        },
    };
    let _ = app.emit(EVENT_LOGIN, event);
    changed(app);
}

async fn complete_browser(state: &TrackingState, t: TrackerId, input: &str) -> Result<model::Session, TrackError> {
    let (verifier, expected, redirect_uri) = {
        let pending = state.pending.lock().unwrap_or_else(|e| e.into_inner());
        match pending.as_ref().filter(|p| p.tracker == t) {
            Some(p) => (p.verifier.clone(), p.state.clone(), p.redirect.clone()),
            None => (String::new(), String::new(), state.clients.redirect(t)),
        }
    };
    let mut redirect = oauth::parse_redirect(input);
    // A pasted bare code carries no state: it came from this login's page.
    if redirect.state.is_none() && (redirect.code.is_some() || redirect.access_token.is_some()) {
        redirect.state = Some(expected.clone());
    }
    let ctx = state.ctx();
    match t {
        TrackerId::AniList => yorin_track::anilist::complete(&ctx, &redirect).await,
        TrackerId::MyAnimeList => yorin_track::mal::complete(&ctx, &redirect, &verifier, &expected).await,
        TrackerId::Trakt => yorin_track::trakt::complete(&ctx, &redirect, &verifier, &expected, &redirect_uri).await,
        _ => Err(TrackError::Api(
            "This tracker doesn't log in through the browser".into(),
        )),
    }
}

/// Starts a browser or PIN login. A browser login comes back through the app's URL scheme (built-in clients, see
/// [`deep_link`]) or the loopback (custom clients), and reports through the `tracking-login` event;
/// `tracker_login_paste` finishes it by hand. `oob` (Trakt) asks for the out-of-band page that shows a code to paste.
#[tauri::command]
#[specta::specta]
pub async fn tracker_login_start<R: Runtime>(
    app: AppHandle<R>,
    state: St<'_>,
    tracker: TrackerId,
    oob: Option<bool>,
) -> Result<LoginStart, AppError> {
    tracker_login_cancel(state.clone()).await?;
    let st = state.inner().clone();
    let cancel = Arc::new(std::sync::atomic::AtomicBool::new(false));
    match tracker.login_kind() {
        LoginKind::Password => Err(AppError::Source("Log in with a username and password".into())),
        LoginKind::Pin => {
            let device = yorin_track::simkl::device_start(&st.ctx()).await?;
            *st.pending.lock().unwrap_or_else(|e| e.into_inner()) = Some(PendingLogin {
                tracker,
                verifier: String::new(),
                state: String::new(),
                redirect: String::new(),
                cancel: cancel.clone(),
            });
            let device_code = device.device_code.clone();
            let mut interval = Duration::from_secs(device.interval_secs.clamp(2, 30) as u64);
            let deadline = now_ms() + device.expires_in_secs.clamp(60, 1800) * 1000;
            let app2 = app.clone();
            tauri::async_runtime::spawn(async move {
                use yorin_track::simkl::DevicePoll;
                loop {
                    tokio::time::sleep(interval).await;
                    if cancel.load(Ordering::Relaxed) {
                        return;
                    }
                    if now_ms() > deadline {
                        finish_login(
                            &app2,
                            &st,
                            tracker,
                            Err(TrackError::Api("The code expired. Try again.".into())),
                        );
                        return;
                    }
                    match yorin_track::simkl::device_poll(&st.ctx(), &device_code).await {
                        Ok(DevicePoll::Done(s)) => return finish_login(&app2, &st, tracker, Ok(s)),
                        // RFC 8628: slow_down adds 5 seconds to the interval for the rest of the login.
                        Ok(DevicePoll::SlowDown) => interval += Duration::from_secs(5),
                        Ok(DevicePoll::Pending) | Err(TrackError::Network(_)) => continue,
                        Err(e) => return finish_login(&app2, &st, tracker, Err(e)),
                    }
                }
            });
            Ok(LoginStart {
                url: Some(device.verification_url),
                user_code: Some(device.user_code),
            })
        }
        LoginKind::Browser => {
            let verifier = oauth::pkce_verifier();
            let csrf = oauth::random_state();
            let redirect = if tracker == TrackerId::Trakt && oob == Some(true) {
                oauth::TRAKT_OOB_REDIRECT.to_string()
            } else {
                st.clients.redirect(tracker)
            };
            let url = match tracker {
                TrackerId::AniList => yorin_track::anilist::authorize_url(&st.clients)?,
                TrackerId::MyAnimeList => yorin_track::mal::authorize_url(&st.clients, &verifier, &csrf)?,
                TrackerId::Trakt => {
                    yorin_track::trakt::authorize_url(&st.clients, &oauth::pkce_s256(&verifier), &csrf, &redirect)?
                }
                _ => return Err(AppError::Source("Not a browser login".into())),
            };
            let loopback = oauth::is_loopback(&redirect);
            *st.pending.lock().unwrap_or_else(|e| e.into_inner()) = Some(PendingLogin {
                tracker,
                verifier,
                state: csrf,
                redirect,
                cancel: cancel.clone(),
            });
            if loopback {
                let app2 = app.clone();
                tauri::async_runtime::spawn(async move {
                    let slug = oauth::slug(tracker);
                    let caught = tauri::async_runtime::spawn_blocking(move || {
                        oauth::catch_redirect(oauth::LOOPBACK_PORT, slug, Duration::from_secs(600), cancel)
                    })
                    .await
                    .unwrap_or_else(|e| Err(TrackError::Network(e.to_string())));
                    match caught {
                        Ok(target) => {
                            let r = complete_browser(&st, tracker, &target).await;
                            finish_login(&app2, &st, tracker, r);
                        }
                        Err(TrackError::Api(m)) if m == "Login cancelled" => {}
                        Err(e) => finish_login(&app2, &st, tracker, Err(e)),
                    }
                });
            }
            {
                use tauri_plugin_opener::OpenerExt;
                let _ = app.opener().open_url(url.clone(), None::<&str>);
            }
            Ok(LoginStart {
                url: Some(url),
                user_code: None,
            })
        }
    }
}

/// Finishes a browser login with a pasted code or address (Trakt's out-of-band page, AniList's PIN page, or when
/// the loopback couldn't be reached).
#[tauri::command]
#[specta::specta]
pub async fn tracker_login_paste<R: Runtime>(
    app: AppHandle<R>,
    state: St<'_>,
    tracker: TrackerId,
    input: String,
) -> Result<(), AppError> {
    let r = complete_browser(&state, tracker, &input).await;
    let ok = r.is_ok();
    let err = r.as_ref().err().map(|e| e.to_string());
    finish_login(&app, &state, tracker, r);
    if ok {
        tracker_login_cancel(state).await?;
        Ok(())
    } else {
        Err(AppError::Source(err.unwrap_or_default()))
    }
}

/// A login redirect that reached the app through its URL scheme (`tachiyomi://trakt-auth?…`,
/// `tachiyomi://myanimelist-auth?…`, `tachiyomi-ios://…#access_token=…`): finishes the pending login like a pasted
/// address. A link that doesn't match the login in progress fails with the tracker's "didn't match" error. Returns
/// false for links that aren't logins.
pub fn deep_link<R: Runtime>(app: &AppHandle<R>, url: &str) -> bool {
    let Some(tracker) = oauth::tracker_for_link(url) else {
        return false;
    };
    let Some(state) = app.try_state::<Arc<TrackingState>>() else {
        return false;
    };
    let state = state.inner().clone();
    let app = app.clone();
    let url = url.to_string();
    if let Some(w) = app.get_webview_window("main") {
        let _ = w.unminimize();
        let _ = w.set_focus();
    }
    tauri::async_runtime::spawn(async move {
        let r = complete_browser(&state, tracker, &url).await;
        match &r {
            Ok(_) => eprintln!("deep link: {} login finished", tracker.name()),
            Err(e) => eprintln!("deep link: {} login failed: {e}", tracker.name()),
        }
        let ok = r.is_ok();
        finish_login(&app, &state, tracker, r);
        if ok {
            if let Some(p) = state.pending.lock().unwrap_or_else(|e| e.into_inner()).take() {
                p.cancel.store(true, Ordering::Relaxed);
            }
        }
    });
    true
}

#[tauri::command]
#[specta::specta]
pub async fn tracker_login_cancel(state: St<'_>) -> Result<(), AppError> {
    if let Some(p) = state.pending.lock().unwrap_or_else(|e| e.into_inner()).take() {
        p.cancel.store(true, Ordering::Relaxed);
    }
    Ok(())
}

#[tauri::command]
#[specta::specta]
pub async fn tracker_login_password<R: Runtime>(
    app: AppHandle<R>,
    state: St<'_>,
    tracker: TrackerId,
    username: String,
    password: String,
) -> Result<(), AppError> {
    let ctx = state.ctx();
    let r = match tracker {
        TrackerId::Kitsu => yorin_track::kitsu::login(&ctx, username.trim(), &password).await,
        TrackerId::MangaUpdates => yorin_track::mangaupdates::login(&ctx, username.trim(), &password).await,
        _ => Err(TrackError::Api("This tracker logs in through the browser".into())),
    };
    let err = r.as_ref().err().map(|e| e.to_string());
    finish_login(&app, &state, tracker, r);
    match err {
        None => Ok(()),
        Some(e) => Err(AppError::Source(e)),
    }
}

#[tauri::command]
#[specta::specta]
pub async fn tracker_logout<R: Runtime>(app: AppHandle<R>, state: St<'_>, tracker: TrackerId) -> Result<(), AppError> {
    state.save_session(tracker, None);
    changed(&app);
    Ok(())
}

// MARK: One title

#[tauri::command]
#[specta::specta]
pub async fn track_get(state: St<'_>, owner: String, local_id: u32) -> Result<TitleTracking, AppError> {
    title_tracking(&state, self::owner(&owner)?, local_id as i64)
}

/// The two-way pull on opening a page: the newer side wins per link (a tracker with no time wins only when nothing
/// changed here since the last sync); Trakt's derived status never overrides a local On hold, Dropped or Rewatching.
#[tauri::command]
#[specta::specta]
pub async fn track_pull<R: Runtime>(
    app: AppHandle<R>,
    state: St<'_>,
    owner: String,
    local_id: u32,
) -> Result<TitleTracking, AppError> {
    let owner = self::owner(&owner)?;
    let id = local_id as i64;
    let kind = state
        .kind(owner, id)
        .ok_or_else(|| AppError::NotFound("This title isn't stored".into()))?;
    let mut any = false;
    for (t, row) in state.links(owner, id, kind) {
        if !state.logged_in(t) {
            continue;
        }
        let st = tdb::state(&state.conn(), owner, id, t.id()).ok().flatten();
        if st.as_ref().is_some_and(|s| s.state != "synced") {
            continue; // A queued change goes first.
        }
        let local = row_to_entry(&row);
        let Ok(Some(mut remote)) = state.pull_one(t, kind, &local).await else {
            continue;
        };
        if t == TrackerId::Trakt && rules::keeps_local_status(model::WatchStatus::from_stored(local.status)) {
            remote.status = local.status;
        }
        let (updated_at, synced_at) = st.map(|s| (s.local_updated_at, s.last_synced_at)).unwrap_or((0, 0));
        match rules::merge(&local, updated_at, synced_at, &remote) {
            rules::Merge::Same => {}
            rules::Merge::TakeRemote(taken) => {
                let _ = tdb::save_track(&state.conn(), owner, id, &entry_to_row(&taken));
                any = true;
            }
            rules::Merge::PushLocal => {
                let _ = state
                    .send(owner, id, kind, t, row.clone(), Some(entry_to_row(&remote)))
                    .await;
                any = true;
            }
        }
        let conn = state.conn();
        let mut s = tdb::state(&conn, owner, id, t.id())
            .ok()
            .flatten()
            .unwrap_or_else(|| tdb::StateRow {
                owner: owner.as_str().into(),
                local_id: id,
                tracker_id: t.id(),
                state: "synced".into(),
                ..Default::default()
            });
        s.last_synced_at = now_ms();
        let _ = tdb::put_state(&conn, &s);
    }
    if any {
        changed(&app);
    }
    title_tracking(&state, owner, id)
}

#[tauri::command]
#[specta::specta]
pub async fn track_search(
    state: St<'_>,
    tracker: TrackerId,
    kind: Kind,
    query: String,
) -> Result<Vec<SearchHit>, AppError> {
    let mut hits = state.search(tracker, kind, query.trim()).await?;
    for h in &mut hits {
        h.cover_url = img_url(h.cover_url.as_deref());
    }
    Ok(hits)
}

/// Links a title to a tracker entry (the user's existing one, or a new Planning entry). Local progress already past
/// the tracker's is sent forward right away.
#[tauri::command]
#[specta::specta]
pub async fn track_bind<R: Runtime>(
    app: AppHandle<R>,
    state: St<'_>,
    owner: String,
    local_id: u32,
    tracker: TrackerId,
    hit: SearchHit,
) -> Result<TitleTracking, AppError> {
    let owner = self::owner(&owner)?;
    let id = local_id as i64;
    let kind = state
        .kind(owner, id)
        .ok_or_else(|| AppError::NotFound("This title isn't stored".into()))?;
    if !tracker.allows(kind) {
        return Err(AppError::Source(format!(
            "{} doesn't track this kind of title",
            tracker.name()
        )));
    }
    let entry = state.bind(tracker, kind, &hit).await?;
    let row = entry_to_row(&entry);
    tdb::save_track(&state.conn(), owner, id, &row)?;
    tdb::put_state(
        &state.conn(),
        &tdb::StateRow {
            owner: owner.as_str().into(),
            local_id: id,
            tracker_id: tracker.id(),
            last_synced_at: now_ms(),
            local_updated_at: now_ms(),
            state: "synced".into(),
            ..Default::default()
        },
    )?;
    let local = tdb::local_progress(&state.conn(), owner, id).unwrap_or(0.0);
    if local > entry.progress {
        let now = now_ms();
        let next = match kind {
            Kind::Manga => rules::manga_progressed(&entry, local, now),
            Kind::Anime => rules::anime_after_watching(&entry, local as i64, None, now),
            Kind::Tv => rules::tv_after_watching(&entry, local as i64, now),
            Kind::Movie => rules::movie_watched(&entry, now),
        };
        if let Some(next) = next {
            state
                .send(owner, id, kind, tracker, entry_to_row(&next), Some(row))
                .await;
        }
    }
    changed(&app);
    title_tracking(&state, owner, id)
}

/// The tracking sheet's edits (status, progress, score, dates, private).
#[tauri::command]
#[specta::specta]
pub async fn track_update<R: Runtime>(
    app: AppHandle<R>,
    state: St<'_>,
    owner: String,
    local_id: u32,
    entry: TrackEntry,
) -> Result<TitleTracking, AppError> {
    let owner = self::owner(&owner)?;
    let id = local_id as i64;
    let tracker = entry
        .tracker()
        .ok_or_else(|| AppError::NotFound("Unknown tracker".into()))?;
    let kind = state
        .kind(owner, id)
        .ok_or_else(|| AppError::NotFound("This title isn't stored".into()))?;
    let previous = tdb::track(&state.conn(), owner, id, tracker.id())?;
    let mut row = entry_to_row(&entry);
    if let Some(p) = &previous {
        // Ids and the title stay the tracker's.
        row.remote_id = p.remote_id;
        row.library_id = p.library_id;
        row.remote_url = p.remote_url.clone();
        row.title = p.title.clone();
    }
    let err = state.send(owner, id, kind, tracker, row, previous).await;
    changed(&app);
    match err {
        Some(e) if e.class() != model::FailureClass::Transient => Err(e.into()),
        _ => title_tracking(&state, owner, id),
    }
}

#[tauri::command]
#[specta::specta]
pub async fn track_unbind<R: Runtime>(
    app: AppHandle<R>,
    state: St<'_>,
    owner: String,
    local_id: u32,
    tracker: TrackerId,
    remove_remote: bool,
) -> Result<TitleTracking, AppError> {
    let owner = self::owner(&owner)?;
    let id = local_id as i64;
    let kind = state
        .kind(owner, id)
        .ok_or_else(|| AppError::NotFound("This title isn't stored".into()))?;
    if remove_remote {
        let row = tdb::track(&state.conn(), owner, id, tracker.id())?;
        if let Some(row) = row {
            state.remove_one(tracker, kind, &row_to_entry(&row)).await?;
        }
    }
    tdb::delete_track(&state.conn(), owner, id, tracker.id())?;
    changed(&app);
    title_tracking(&state, owner, id)
}

#[tauri::command]
#[specta::specta]
pub async fn track_undo<R: Runtime>(
    app: AppHandle<R>,
    state: St<'_>,
    owner: String,
    local_id: u32,
) -> Result<bool, AppError> {
    let done = state.undo(self::owner(&owner)?, local_id as i64).await;
    changed(&app);
    Ok(done)
}

#[tauri::command]
#[specta::specta]
pub async fn track_retry<R: Runtime>(
    app: AppHandle<R>,
    state: St<'_>,
    owner: String,
    local_id: u32,
    tracker: TrackerId,
) -> Result<TitleTracking, AppError> {
    let owner = self::owner(&owner)?;
    let err = state.retry(owner, local_id as i64, tracker).await;
    changed(&app);
    match err {
        Some(e) if e.class() != model::FailureClass::Transient => Err(e.into()),
        _ => title_tracking(&state, owner, local_id as i64),
    }
}

/// "Tracker is ahead": marks the local chapters / episodes up to the tracker's progress as read / watched.
#[tauri::command]
#[specta::specta]
pub async fn track_catch_up<R: Runtime>(
    app: AppHandle<R>,
    state: St<'_>,
    owner: String,
    local_id: u32,
    progress: f64,
) -> Result<u32, AppError> {
    let owner = self::owner(&owner)?;
    let id = local_id as i64;
    let conn = state.conn();
    let n = mark_up_to(&conn, owner, id, progress)?;
    drop(conn);
    changed(&app);
    let _ = app.emit(crate::manga::commands::EVENT_LIBRARY_CHANGED, ());
    let _ = app.emit(crate::media::commands::EVENT_MEDIA_CHANGED, ());
    Ok(n as u32)
}

/// Marks the chapters / episodes up to `progress` (the tracker's units) read / watched, only forward; how many.
pub fn mark_up_to(
    conn: &yorin_db::rusqlite::Connection,
    owner: Owner,
    id: i64,
    progress: f64,
) -> Result<usize, yorin_db::rusqlite::Error> {
    match owner {
        Owner::Manga => conn.execute(
            "UPDATE chapters SET read = 1 WHERE manga_id = ?1 AND read = 0 AND chapter_number > 0 AND chapter_number <= ?2",
            yorin_db::rusqlite::params![id, progress],
        ),
        Owner::Media => conn.execute(
            "UPDATE media_episode SET seen = 1 WHERE media_id = ?1 AND seen = 0 AND episode_number >= 1 AND \
             (CASE (SELECT kind FROM media WHERE _id = ?1) \
                WHEN 1 THEN (CASE WHEN season_number > 0 THEN season_number ELSE 1 END) * 1000 + episode_number \
                WHEN 2 THEN 1 ELSE episode_number END) <= ?2 \
             AND (season_number != 0 OR (SELECT kind FROM media WHERE _id = ?1) != 1)",
            yorin_db::rusqlite::params![id, progress],
        ),
    }
}

// MARK: Track your library

#[derive(Debug, Clone, Serialize, Deserialize, Type)]
#[serde(rename_all = "camelCase")]
pub struct ImportReport {
    pub tracker: TrackerId,
    pub matched: u32,
    /// Library titles with no confident match on the tracker's list.
    pub unmatched: Vec<String>,
    /// Entries on the tracker's list that aren't in the library (for "Add to library" later).
    pub list_only: u32,
}

/// Links library titles to the matching entries of the user's list on `tracker` (titles compared with the
/// MediaCore title similarity; only confident matches link). Nothing is sent: the tracker's values are taken.
#[tauri::command]
#[specta::specta]
pub async fn track_library_import<R: Runtime>(
    app: AppHandle<R>,
    state: St<'_>,
    tracker: TrackerId,
) -> Result<ImportReport, AppError> {
    let untracked = tdb::untracked_library(&state.conn())?;
    let mut matched = 0;
    let mut unmatched = vec![];
    let mut list_only = 0;
    for kind in tracker.kinds() {
        let items: Vec<ListItem> = state.list_all(tracker, kind).await?;
        let mut used = vec![false; items.len()];
        for (own, local_id, media_kind, title) in untracked.iter() {
            let local_kind = if own == "manga" {
                Kind::Manga
            } else {
                super::kind_of_media(*media_kind)
            };
            if local_kind != kind {
                continue;
            }
            let best = items
                .iter()
                .enumerate()
                .filter(|(i, _)| !used[*i])
                .map(|(i, it)| (i, similarity(title, &it.media)))
                .max_by(|a, b| a.1.total_cmp(&b.1));
            match best {
                Some((i, score)) if score >= 0.86 => {
                    used[i] = true;
                    let owner = Owner::parse(own).unwrap_or(Owner::Manga);
                    tdb::save_track(&state.conn(), owner, *local_id, &entry_to_row(&items[i].entry))?;
                    tdb::put_state(
                        &state.conn(),
                        &tdb::StateRow {
                            owner: own.clone(),
                            local_id: *local_id,
                            tracker_id: tracker.id(),
                            last_synced_at: now_ms(),
                            state: "synced".into(),
                            ..Default::default()
                        },
                    )?;
                    matched += 1;
                }
                _ => unmatched.push(title.clone()),
            }
        }
        list_only += used.iter().filter(|u| !**u).count() as u32;
    }
    changed(&app);
    Ok(ImportReport {
        tracker,
        matched,
        unmatched,
        list_only,
    })
}

fn similarity(local: &str, hit: &SearchHit) -> f64 {
    yorin_media_core::titles::score(local, &hit.title) as f64 / 100.0
}

// MARK: The dashboard

#[derive(Debug, Clone, Serialize, Deserialize, Type)]
#[serde(rename_all = "camelCase")]
pub struct DashboardItem {
    pub owner: String,
    pub local_id: u32,
    pub kind: Kind,
    pub title: String,
    pub cover: Option<String>,
    pub in_library: bool,
    pub links: Vec<TrackLink>,
    pub local_progress: f64,
    pub local_label: String,
    /// Tracker progress minus local progress (positive: the tracker is ahead), in tracker units.
    pub behind_by: f64,
    pub last_activity: f64,
}

#[derive(Debug, Clone, Serialize, Deserialize, Type)]
#[serde(rename_all = "camelCase")]
pub struct Dashboard {
    pub items: Vec<DashboardItem>,
    pub trackers: Vec<TrackerInfo>,
    pub queued: u32,
    pub failed: u32,
    /// Episodes and chapters finished per day over the last 8 weeks, oldest first: (day start ms, chapters, episodes).
    pub activity: Vec<(f64, u32, u32)>,
}

#[tauri::command]
#[specta::specta]
pub async fn tracking_dashboard(state: St<'_>) -> Result<Dashboard, AppError> {
    let titles = tdb::tracked_titles(&state.conn())?;
    let mut by_title: Vec<DashboardItem> = vec![];
    for t in titles {
        let owner = Owner::parse(&t.owner).unwrap_or(Owner::Manga);
        let kind = if owner == Owner::Manga {
            Kind::Manga
        } else {
            super::kind_of_media(t.media_kind)
        };
        let Some(tracker) = TrackerId::from_id(t.track.tracker_id) else {
            continue;
        };
        if !tracker.allows(kind) {
            continue;
        }
        let l = link(&state, owner, t.local_id, kind, tracker, &t.track);
        let cover = match owner {
            Owner::Manga => crate::manga::MangaState::cover_url(t.local_id as u32, t.cover.as_deref()),
            Owner::Media => img_url(t.cover.as_deref()),
        };
        match by_title
            .iter_mut()
            .find(|i| i.owner == t.owner && i.local_id == t.local_id as u32)
        {
            Some(item) => {
                item.behind_by = item.behind_by.max(t.track.progress - t.local_progress);
                item.links.push(l);
            }
            None => by_title.push(DashboardItem {
                owner: t.owner.clone(),
                local_id: t.local_id as u32,
                kind,
                title: t.title.clone(),
                cover,
                in_library: t.favorite,
                links: vec![l],
                local_progress: t.local_progress,
                local_label: rules::progress_label(kind, t.local_progress, 0),
                behind_by: t.track.progress - t.local_progress,
                last_activity: t.last_activity as f64,
            }),
        }
    }
    by_title.sort_by(|a, b| b.last_activity.total_cmp(&a.last_activity));
    let pending = tdb::pending(&state.conn())?;
    let queued = pending.iter().filter(|p| p.state == "queued").count() as u32;
    let failed = pending.iter().filter(|p| p.state == "failed").count() as u32;
    Ok(Dashboard {
        items: by_title,
        trackers: TrackerId::ALL.iter().map(|t| info(&state, *t)).collect(),
        queued,
        failed,
        activity: activity(&state)?,
    })
}

fn activity(state: &TrackingState) -> Result<Vec<(f64, u32, u32)>, AppError> {
    const DAY: i64 = 86_400_000;
    let today = now_ms().div_euclid(DAY) * DAY;
    let start = today - 55 * DAY;
    let mut days: Vec<(f64, u32, u32)> = (0..56).map(|i| ((start + i * DAY) as f64, 0, 0)).collect();
    let conn = state.conn();
    let mut stmt = conn.prepare(
        "SELECT h.history_last_read FROM history h JOIN chapters c ON c._id = h.history_chapter_id \
         WHERE c.read = 1 AND h.history_last_read >= ?1",
    )?;
    for at in stmt.query_map([start], |r| r.get::<_, i64>(0))? {
        let i = ((at? - start) / DAY) as usize;
        if let Some(d) = days.get_mut(i) {
            d.1 += 1;
        }
    }
    let mut stmt = conn.prepare(
        "SELECT h.last_seen FROM media_history h JOIN media_episode e ON e._id = h.episode_id \
         WHERE e.seen = 1 AND h.last_seen >= ?1",
    )?;
    for at in stmt.query_map([start], |r| r.get::<_, i64>(0))? {
        let i = ((at? - start) / DAY) as usize;
        if let Some(d) = days.get_mut(i) {
            d.2 += 1;
        }
    }
    Ok(days)
}

#[tauri::command]
#[specta::specta]
pub async fn track_retry_all<R: Runtime>(app: AppHandle<R>, state: St<'_>) -> Result<(), AppError> {
    let pending = tdb::pending(&state.conn())?;
    for p in pending {
        let (Some(owner), Some(t)) = (Owner::parse(&p.owner), TrackerId::from_id(p.tracker_id)) else {
            continue;
        };
        let _ = state.retry(owner, p.local_id, t).await;
    }
    changed(&app);
    Ok(())
}
