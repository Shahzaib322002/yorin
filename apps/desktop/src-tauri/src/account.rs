//! Yorin account (beta) in the app, over `yorin-account`: sign-in through the system browser and back on
//! `yorin://auth-callback`, "Sign in with your phone" (QR), approving another device from a `yorin://login` link,
//! the session in the OS keychain (refreshed a minute before it expires), cloud sync (at launch, on focus, 10 s
//! after a change, from Settings), friends, recommendations and the opt-in activity feed.
//!
//! Everything is behind Settings › Yorin account (beta); with the switch off nothing here touches the network.

use std::{
    sync::{
        atomic::{AtomicBool, Ordering},
        Arc, Mutex,
    },
    time::Duration,
};

use serde::{Deserialize, Serialize};
use specta::Type;
use tauri::{AppHandle, Emitter, Manager, Runtime, State};
use yorin_account::{
    auth::{self, Pkce, Provider, Session},
    beta::{self, BetaStatus, Redeem},
    config::Project,
    engine::{self, SyncReport},
    http::{BoxFuture, Http, HttpRequest, HttpResponse},
    keys::{self, Owner},
    profile::{Device, Profile, ThisDevice},
    qr::{self, Approved},
    social::{Activity, Friend, FriendRequest, Recommendation, SharedItem},
    store, time, AccountError, Client,
};
use yorin_net::Net;

use crate::{
    commands::AppError,
    manga::{Db, MangaState},
    media::{Keychain, MediaState, Secrets},
    prefs::Prefs,
};

pub const EVENT_ACCOUNT: &str = "account-changed";
/// A `yorin://login?code=…` link arrived while signed in: the UI asks before approving.
pub const EVENT_APPROVE: &str = "account-approve";
const KEYCHAIN_SESSION: &str = "yorin-account/session";
/// Sync this long after a change (more changes in the window fold into one sync).
const DEBOUNCE: Duration = Duration::from_secs(10);
/// Coming back to the window syncs at most this often.
const FOCUS_EVERY_MS: i64 = 60_000;
/// A sign-in left open in the browser stops counting after this.
const SIGN_IN_WINDOW_MS: i64 = 15 * 60_000;
/// Path of the browser's return to the loopback listener: `/callback/yorin`.
const LOOPBACK_SLUG: &str = "yorin";

impl From<AccountError> for AppError {
    fn from(e: AccountError) -> Self {
        match e {
            AccountError::Network(m) => AppError::Network(m),
            AccountError::Db(m) => AppError::Db(m),
            other => AppError::Source(other.to_string()),
        }
    }
}

/// The account's HTTP over the app's guarded client (public hosts only, 30 s timeout).
struct NetHttp(Arc<Net>);

impl Http for NetHttp {
    fn send(&self, req: HttpRequest) -> BoxFuture<'_, Result<HttpResponse, AccountError>> {
        Box::pin(async move {
            let mut r = yorin_net::Request::get(req.url);
            r.method = req.method;
            r.headers = req.headers;
            r.body = req.body;
            r.timeout = Some(Duration::from_secs(30));
            let resp = self.0.send(r).await.map_err(|e| AccountError::Network(e.to_string()))?;
            Ok(HttpResponse {
                status: resp.status,
                body: resp.body.to_vec(),
            })
        })
    }
}

#[derive(Default)]
struct SyncState {
    running: bool,
    last_error: Option<String>,
    /// The closed beta, as the last sync found it (None: not known yet).
    beta: Option<BetaStatus>,
}

struct QrRun {
    cancel: Arc<AtomicBool>,
}

/// The backend this build talks to, from `YORIN_ACCOUNT_URL` / `YORIN_ACCOUNT_KEY` at compile time (env vars, or
/// the gitignored `apps/desktop/account.local.json` through build.rs). `None` in a build without them: the account
/// feature stays off.
fn build_project() -> Option<Project> {
    Project::from_build(option_env!("YORIN_ACCOUNT_URL"), option_env!("YORIN_ACCOUNT_KEY"))
}

const NOT_CONFIGURED: &str = "Yorin accounts aren't set up in this build";

pub struct AccountService {
    client: Client,
    /// This build has a backend (`build_project`); without one nothing here touches the network.
    available: bool,
    db: Db,
    secrets: Arc<dyn Secrets>,
    /// Async so a refresh happens once while other calls wait for it.
    session: tokio::sync::Mutex<Option<Session>>,
    /// Who is signed in, readable without waiting on a refresh.
    user: Mutex<Option<Session>>,
    profile: Mutex<Option<Profile>>,
    pkce: Mutex<Option<(Provider, Pkce, i64)>>,
    qr: Mutex<Option<QrRun>>,
    /// Stops the loopback listener of an earlier sign-in.
    sign_in_cancel: Mutex<Option<Arc<AtomicBool>>>,
    sync: Mutex<SyncState>,
    soon: tokio::sync::Notify,
    now: tokio::sync::Notify,
    last_focus: Mutex<i64>,
}

fn service<R: Runtime>(app: &AppHandle<R>) -> Option<Arc<AccountService>> {
    app.try_state::<Arc<AccountService>>().map(|s| s.inner().clone())
}

fn enabled<R: Runtime>(app: &AppHandle<R>) -> bool {
    app.try_state::<Arc<Prefs>>().is_some_and(|p| p.get().account.enabled)
}

fn changed<R: Runtime>(app: &AppHandle<R>) {
    let _ = app.emit(EVENT_ACCOUNT, ());
}

impl AccountService {
    fn signed_in(&self) -> Option<Session> {
        self.user.lock().unwrap_or_else(|e| e.into_inner()).clone()
    }

    fn set_session(&self, s: Option<Session>) {
        match &s {
            Some(s) => {
                if let Ok(json) = serde_json::to_string(s) {
                    self.secrets.set(KEYCHAIN_SESSION, Some(&json));
                }
            }
            None => self.secrets.set(KEYCHAIN_SESSION, None),
        }
        *self.user.lock().unwrap_or_else(|e| e.into_inner()) = s;
    }

    /// A fresh access token and the user id, refreshing first when it expires within a minute.
    async fn token(&self) -> Result<(String, String), AccountError> {
        let mut slot = self.session.lock().await;
        let Some(s) = slot.clone() else {
            return Err(AccountError::NotSignedIn);
        };
        if !s.needs_refresh(time::now_ms()) {
            return Ok((s.access_token, s.user_id));
        }
        match self.client.refresh(&s.refresh_token, time::now_ms()).await {
            Ok(fresh) => {
                *slot = Some(fresh.clone());
                self.set_session(Some(fresh.clone()));
                Ok((fresh.access_token, fresh.user_id))
            }
            Err(AccountError::SignedOut) => {
                *slot = None;
                self.set_session(None);
                *self.profile.lock().unwrap_or_else(|e| e.into_inner()) = None;
                Err(AccountError::SignedOut)
            }
            Err(e) => Err(e),
        }
    }

    /// Waitlisted or blocked: changes don't trigger syncs (launch, focus and Sync now still check).
    fn held(&self) -> bool {
        matches!(
            self.sync.lock().unwrap_or_else(|e| e.into_inner()).beta,
            Some(BetaStatus::Waitlist | BetaStatus::Blocked)
        )
    }

    async fn adopt(&self, session: Session) {
        *self.session.lock().await = Some(session.clone());
        self.set_session(Some(session));
    }
}

/// Opens the keychain session and starts the sync loop.
pub fn start<R: Runtime>(app: &AppHandle<R>) {
    let Some(manga) = app.try_state::<Arc<MangaState>>() else {
        return;
    };
    let secrets: Arc<dyn Secrets> = Arc::new(Keychain);
    let project = build_project();
    let http: Arc<dyn Http> = Arc::new(NetHttp(manga.net.clone()));
    let saved: Option<Session> = project
        .and_then(|_| secrets.get(KEYCHAIN_SESSION))
        .and_then(|j| serde_json::from_str(&j).ok());
    let svc = Arc::new(AccountService {
        client: match project {
            Some(p) => Client::new(http, p),
            None => Client::with_project(http, "", ""),
        },
        available: project.is_some(),
        db: manga.db.clone(),
        secrets,
        session: tokio::sync::Mutex::new(saved.clone()),
        user: Mutex::new(saved),
        profile: Mutex::new(None),
        pkce: Mutex::new(None),
        qr: Mutex::new(None),
        sign_in_cancel: Mutex::new(None),
        sync: Mutex::new(SyncState::default()),
        soon: tokio::sync::Notify::new(),
        now: tokio::sync::Notify::new(),
        last_focus: Mutex::new(0),
    });
    app.manage(svc.clone());
    if !svc.available {
        return;
    }
    let app = app.clone();
    tauri::async_runtime::spawn(async move {
        // At launch, once the window has settled.
        tokio::time::sleep(Duration::from_secs(4)).await;
        if enabled(&app) && svc.signed_in().is_some() {
            let _ = load_profile(&app, &svc).await;
            let _ = run_sync(&app, &svc).await;
        }
        loop {
            tokio::select! {
                _ = svc.now.notified() => {}
                _ = svc.soon.notified() => tokio::time::sleep(DEBOUNCE).await,
            }
            if enabled(&app) && svc.signed_in().is_some() {
                let _ = run_sync(&app, &svc).await;
            }
        }
    });
}

/// Something changed locally: sync in 10 s.
pub fn nudge<R: Runtime>(app: &AppHandle<R>) {
    if let Some(s) = service(app) {
        if s.signed_in().is_some() && !s.held() {
            s.soon.notify_one();
        }
    }
}

/// The window came to the front: sync (at most once a minute).
pub fn focused<R: Runtime>(app: &AppHandle<R>) {
    let Some(s) = service(app) else { return };
    if s.signed_in().is_none() || !enabled(app) {
        return;
    }
    let now = time::now_ms();
    let mut last = s.last_focus.lock().unwrap_or_else(|e| e.into_inner());
    if now - *last >= FOCUS_EVERY_MS {
        *last = now;
        s.now.notify_one();
    }
}

fn this_device<R: Runtime>(app: &AppHandle<R>) -> ThisDevice {
    let p = app.state::<Arc<Prefs>>().get().sync;
    ThisDevice {
        id: p.install_id,
        name: p.device_name,
        app_version: app.package_info().version.to_string(),
    }
}

async fn load_profile<R: Runtime>(app: &AppHandle<R>, svc: &AccountService) -> Result<Profile, AccountError> {
    let (token, user) = svc.token().await?;
    let p = svc.client.profile(&token, &user).await?;
    *svc.profile.lock().unwrap_or_else(|e| e.into_inner()) = Some(p.clone());
    changed(app);
    Ok(p)
}

/// After any sign-in: keep the session, register this device, load the profile, sync now.
async fn finish_sign_in<R: Runtime>(app: &AppHandle<R>, svc: &Arc<AccountService>, session: Session) {
    svc.adopt(session).await;
    svc.sync.lock().unwrap_or_else(|e| e.into_inner()).beta = None;
    if let Ok((token, _)) = svc.token().await {
        if let Err(e) = svc
            .client
            .register_device(&token, &this_device(app), time::now_ms())
            .await
        {
            eprintln!("account: couldn't register this device: {e}");
        }
    }
    let _ = load_profile(app, svc).await;
    changed(app);
    svc.now.notify_one();
    if let Some(w) = app.get_webview_window("main") {
        let _ = w.unminimize();
        let _ = w.set_focus();
    }
}

async fn run_sync<R: Runtime>(app: &AppHandle<R>, svc: &AccountService) -> Result<SyncReport, AccountError> {
    {
        let mut st = svc.sync.lock().unwrap_or_else(|e| e.into_inner());
        if st.running {
            return Ok(SyncReport::default());
        }
        st.running = true;
    }
    changed(app);
    let result = async {
        let (token, user) = svc.token().await?;
        let report = engine::run(&svc.client, &token, &user, &svc.db, &time::now_ms).await?;
        let dev = this_device(app);
        if let Err(e) = svc.client.touch_device(&token, &dev.id, &dev.app_version).await {
            eprintln!("account: touch_device: {e}");
        }
        Ok::<_, AccountError>(report)
    }
    .await;
    {
        let mut st = svc.sync.lock().unwrap_or_else(|e| e.into_inner());
        st.running = false;
        // The waitlist isn't a sync error: the account screen shows it instead.
        match &result {
            Ok(_) => {
                st.beta = Some(BetaStatus::Approved);
                st.last_error = None;
            }
            Err(e) => match beta::status_of(e) {
                Some(b) => {
                    st.beta = Some(b);
                    st.last_error = None;
                }
                None => st.last_error = Some(e.to_string()),
            },
        }
    }
    if let Ok(r) = &result {
        if let Ok(json) = serde_json::to_string(r) {
            let conn = svc.db.lock().unwrap_or_else(|e| e.into_inner());
            let _ = store::meta_set(&conn, store::META_LAST_REPORT, &json);
        }
        if r.manga_changed {
            let _ = app.emit(crate::manga::commands::EVENT_LIBRARY_CHANGED, ());
        }
        if r.media_changed {
            let _ = app.emit(crate::media::commands::EVENT_MEDIA_CHANGED, ());
        }
    }
    changed(app);
    result
}

/// Sign-in links (`yorin://auth-callback`) and device approvals (`yorin://login?code=`). Returns whether the link
/// was ours.
pub fn deep_link<R: Runtime>(app: &AppHandle<R>, url: &str) -> bool {
    let Some(svc) = service(app) else { return false };
    if auth::is_callback(url) {
        let (app, url) = (app.clone(), url.to_string());
        tauri::async_runtime::spawn(async move {
            if let Err(e) = complete_callback(&app, &svc, &url).await {
                let _ = app.emit(EVENT_ACCOUNT, ());
                let _ = app.emit("account-error", e.to_string());
            }
        });
        return true;
    }
    if let Some(code) = qr::parse_login_link(url) {
        if enabled(app) && svc.signed_in().is_some() {
            if let Some(w) = app.get_webview_window("main") {
                let _ = w.unminimize();
                let _ = w.set_focus();
            }
            let _ = app.emit(EVENT_APPROVE, code);
        }
        return true;
    }
    false
}

async fn complete_callback<R: Runtime>(
    app: &AppHandle<R>,
    svc: &Arc<AccountService>,
    url: &str,
) -> Result<(), AccountError> {
    let pending = svc.pkce.lock().unwrap_or_else(|e| e.into_inner()).take();
    let Some((_, pkce, _)) = pending.filter(|(_, _, at)| time::now_ms() - at < SIGN_IN_WINDOW_MS) else {
        return Err(AccountError::Expired(
            "That sign-in link is from an earlier attempt. Try again.".into(),
        ));
    };
    let code = auth::parse_callback(url)?;
    let session = svc.client.exchange_code(&code, &pkce.verifier, time::now_ms()).await?;
    finish_sign_in(app, svc, session).await;
    Ok(())
}

// ── status ──────────────────────────────────────────────────────────────────────────────────

#[derive(Debug, Clone, Serialize, Type)]
#[serde(rename_all = "camelCase")]
pub struct CloudSync {
    pub running: bool,
    pub last_sync: Option<f64>,
    pub last_error: Option<String>,
    /// What the cloud holds: titles in the library, progress rows, categories.
    pub library: u32,
    pub progress: u32,
    pub categories: u32,
    /// The last sync: rows sent, received and applied here.
    pub last_pushed: u32,
    pub last_pulled: u32,
    pub last_applied: u32,
}

#[derive(Debug, Clone, Serialize, Type)]
#[serde(rename_all = "camelCase")]
pub struct AccountStatus {
    /// This build has an account backend; false in a build without `YORIN_ACCOUNT_URL` / `YORIN_ACCOUNT_KEY`.
    pub available: bool,
    /// Settings › Yorin account (beta) (always false while unavailable).
    pub enabled: bool,
    pub signed_in: bool,
    /// A browser sign-in is waiting for its link (`google` / `discord`).
    pub signing_in: Option<Provider>,
    pub user_id: Option<String>,
    pub email: Option<String>,
    /// The profile; before it loads, the provider's name and picture fill it in.
    pub profile: Option<Profile>,
    pub sync: CloudSync,
    pub device_id: String,
    /// The closed beta: `waitlist` or `blocked` once a sync was refused, `approved` after one went through, null
    /// before the first sync.
    pub beta: Option<BetaStatus>,
}

fn status<R: Runtime>(app: &AppHandle<R>, svc: &AccountService) -> AccountStatus {
    let user = svc.signed_in();
    let profile = svc
        .profile
        .lock()
        .unwrap_or_else(|e| e.into_inner())
        .clone()
        .or_else(|| {
            user.as_ref().map(|u| Profile {
                user_id: u.user_id.clone(),
                display_name: u.name.clone().unwrap_or_default(),
                avatar_url: u.avatar_url.clone(),
                friend_code: String::new(),
                share_activity: false,
            })
        });
    let (running, last_error, beta) = {
        let st = svc.sync.lock().unwrap_or_else(|e| e.into_inner());
        (st.running, st.last_error.clone(), st.beta)
    };
    let conn = svc.db.lock().unwrap_or_else(|e| e.into_inner());
    let counts = store::counts(&conn).unwrap_or_default();
    let last_sync = store::meta_i64(&conn, store::META_LAST_SYNC).unwrap_or(0);
    let last: serde_json::Value = store::meta_get(&conn, store::META_LAST_REPORT)
        .ok()
        .flatten()
        .and_then(|j| serde_json::from_str(&j).ok())
        .unwrap_or_default();
    drop(conn);
    let n = |k: &str| last.get(k).and_then(|v| v.as_u64()).unwrap_or(0) as u32;
    let signing_in = svc
        .pkce
        .lock()
        .unwrap_or_else(|e| e.into_inner())
        .as_ref()
        .filter(|(_, _, at)| time::now_ms() - at < SIGN_IN_WINDOW_MS)
        .map(|(p, _, _)| *p);
    AccountStatus {
        available: svc.available,
        enabled: svc.available && enabled(app),
        signed_in: user.is_some(),
        signing_in,
        user_id: user.as_ref().map(|u| u.user_id.clone()),
        email: user.as_ref().and_then(|u| u.email.clone()),
        profile,
        sync: CloudSync {
            running,
            last_sync: (user.is_some() && last_sync > 0).then_some(last_sync as f64),
            last_error,
            library: counts.library,
            progress: counts.progress,
            categories: counts.categories,
            last_pushed: n("pushed"),
            last_pulled: n("pulled"),
            last_applied: n("applied"),
        },
        device_id: this_device(app).id,
        beta: user.as_ref().and(beta),
    }
}

type Svc<'a> = State<'a, Arc<AccountService>>;

#[tauri::command]
#[specta::specta]
pub async fn account_status<R: Runtime>(app: AppHandle<R>, svc: Svc<'_>) -> Result<AccountStatus, AppError> {
    Ok(status(&app, &svc))
}

/// The beta switch. Turning it on syncs at once when signed in; off stops syncing (the session stays).
#[tauri::command]
#[specta::specta]
pub async fn account_set_enabled<R: Runtime>(
    app: AppHandle<R>,
    svc: Svc<'_>,
    prefs: State<'_, Arc<Prefs>>,
    enabled: bool,
) -> Result<AccountStatus, AppError> {
    if enabled && !svc.available {
        return Err(AppError::Source(NOT_CONFIGURED.into()));
    }
    prefs.update(|p| p.account.enabled = enabled)?;
    if enabled && svc.signed_in().is_some() {
        svc.now.notify_one();
    }
    changed(&app);
    Ok(status(&app, &svc))
}

/// Opens the provider's sign-in page in the browser; the app finishes when `yorin://auth-callback` comes back.
#[tauri::command]
#[specta::specta]
pub async fn account_sign_in<R: Runtime>(app: AppHandle<R>, svc: Svc<'_>, provider: Provider) -> Result<(), AppError> {
    use tauri_plugin_opener::OpenerExt;
    use yorin_track::oauth;
    let pkce = Pkce::new();
    // The browser comes back to a one-shot listener on the loopback address (the same port tracker logins use), so
    // sign-in works whether or not the `yorin://` link is registered (dev runs, Linux without a desktop entry).
    let redirect = format!("http://127.0.0.1:{}/callback/{LOOPBACK_SLUG}", oauth::LOOPBACK_PORT);
    let url = auth::authorize_url(&svc.client.base, provider, &pkce.challenge, &redirect);
    *svc.pkce.lock().unwrap_or_else(|e| e.into_inner()) = Some((provider, pkce, time::now_ms()));
    let cancel = Arc::new(AtomicBool::new(false));
    if let Some(old) = svc
        .sign_in_cancel
        .lock()
        .unwrap_or_else(|e| e.into_inner())
        .replace(cancel.clone())
    {
        old.store(true, Ordering::Relaxed);
    }
    {
        let (app, svc) = (app.clone(), svc.inner().clone());
        tauri::async_runtime::spawn(async move {
            let caught = tauri::async_runtime::spawn_blocking(move || {
                oauth::catch_redirect(
                    oauth::LOOPBACK_PORT,
                    LOOPBACK_SLUG,
                    Duration::from_millis(SIGN_IN_WINDOW_MS as u64),
                    cancel,
                )
            })
            .await;
            let target = match caught {
                Ok(Ok(target)) => target,
                Ok(Err(yorin_track::TrackError::Api(m))) if m == "Login cancelled" => return,
                Ok(Err(e)) => {
                    let _ = app.emit("account-error", e.to_string());
                    return;
                }
                Err(_) => return,
            };
            if let Err(e) = complete_callback(&app, &svc, &format!("http://127.0.0.1{target}")).await {
                let _ = app.emit(EVENT_ACCOUNT, ());
                let _ = app.emit("account-error", e.to_string());
            }
        });
    }
    app.opener()
        .open_url(url, None::<&str>)
        .map_err(|e| AppError::Io(e.to_string()))?;
    changed(&app);
    Ok(())
}

/// The sign-in address pasted by hand (when the link can't reach the app, e.g. dev runs).
#[tauri::command]
#[specta::specta]
pub async fn account_complete_link<R: Runtime>(app: AppHandle<R>, svc: Svc<'_>, link: String) -> Result<(), AppError> {
    let svc = svc.inner().clone();
    complete_callback(&app, &svc, link.trim()).await.map_err(Into::into)
}

#[tauri::command]
#[specta::specta]
pub async fn account_cancel_sign_in<R: Runtime>(app: AppHandle<R>, svc: Svc<'_>) -> Result<(), AppError> {
    svc.pkce.lock().unwrap_or_else(|e| e.into_inner()).take();
    if let Some(c) = svc.sign_in_cancel.lock().unwrap_or_else(|e| e.into_inner()).take() {
        c.store(true, Ordering::Relaxed);
    }
    if let Some(run) = svc.qr.lock().unwrap_or_else(|e| e.into_inner()).take() {
        run.cancel.store(true, Ordering::Relaxed);
    }
    changed(&app);
    Ok(())
}

#[derive(Debug, Clone, Serialize, Type)]
#[serde(rename_all = "camelCase")]
pub struct QrLogin {
    /// The QR code (SVG, dark on white).
    pub svg: String,
    pub link: String,
    /// The 4 digits the phone shows too.
    pub pair_code: String,
    pub expires_at: f64,
}

/// "Sign in with your phone": shows a code the signed-in phone scans, and polls every 2 s until it approves
/// (then signs in and emits `account-changed`), the code expires (`account-qr-expired`) or the dialog closes.
#[tauri::command]
#[specta::specta]
pub async fn account_qr_start<R: Runtime>(app: AppHandle<R>, svc: Svc<'_>) -> Result<QrLogin, AppError> {
    let svc = svc.inner().clone();
    let device = this_device(&app);
    let start = svc.client.qr_start(&device.name, "desktop", time::now_ms()).await?;
    let cancel = Arc::new(AtomicBool::new(false));
    if let Some(old) = svc
        .qr
        .lock()
        .unwrap_or_else(|e| e.into_inner())
        .replace(QrRun { cancel: cancel.clone() })
    {
        old.cancel.store(true, Ordering::Relaxed);
    }
    let login = QrLogin {
        svg: qr::qr_svg(&start.link())?,
        link: start.link(),
        pair_code: start.pair_code.clone(),
        expires_at: start.expires_at as f64,
    };
    let (app2, svc2) = (app.clone(), svc.clone());
    tauri::async_runtime::spawn(async move {
        loop {
            tokio::time::sleep(Duration::from_millis(qr::POLL_INTERVAL_MS)).await;
            if cancel.load(Ordering::Relaxed) {
                return;
            }
            if time::now_ms() > start.expires_at + 5_000 {
                let _ = app2.emit("account-qr-expired", ());
                return;
            }
            match svc2.client.qr_step(&start.code, time::now_ms()).await {
                Ok(None) => {}
                Ok(Some(session)) => {
                    svc2.qr.lock().unwrap_or_else(|e| e.into_inner()).take();
                    finish_sign_in(&app2, &svc2, session).await;
                    return;
                }
                Err(AccountError::Expired(_)) => {
                    let _ = app2.emit("account-qr-expired", ());
                    return;
                }
                // Offline for a moment: keep polling until the code expires.
                Err(e) if e.is_transient() => {}
                Err(e) => {
                    let _ = app2.emit("account-error", e.to_string());
                    return;
                }
            }
        }
    });
    Ok(login)
}

/// Signs the device behind a `yorin://login` code in to this account (after the user confirmed).
#[tauri::command]
#[specta::specta]
pub async fn account_approve(svc: Svc<'_>, code: String) -> Result<Approved, AppError> {
    let (token, _) = svc.token().await?;
    Ok(svc.client.qr_approve(&code, &token).await?)
}

#[tauri::command]
#[specta::specta]
pub async fn account_sign_out<R: Runtime>(app: AppHandle<R>, svc: Svc<'_>) -> Result<AccountStatus, AppError> {
    if let Ok((token, _)) = svc.token().await {
        let _ = svc.client.logout(&token).await;
    }
    sign_out_locally(&svc).await?;
    changed(&app);
    Ok(status(&app, &svc))
}

async fn sign_out_locally(svc: &AccountService) -> Result<(), AppError> {
    *svc.session.lock().await = None;
    svc.set_session(None);
    *svc.profile.lock().unwrap_or_else(|e| e.into_inner()) = None;
    {
        let mut st = svc.sync.lock().unwrap_or_else(|e| e.into_inner());
        st.last_error = None;
        st.beta = None;
    }
    let conn = svc.db.lock().unwrap_or_else(|e| e.into_inner());
    store::forget_account(&conn)?;
    Ok(())
}

/// Deletes the account and everything in the cloud (`confirm` must be "DELETE"), then signs out here. Local data
/// stays.
#[tauri::command]
#[specta::specta]
pub async fn account_delete<R: Runtime>(
    app: AppHandle<R>,
    svc: Svc<'_>,
    confirm: String,
) -> Result<AccountStatus, AppError> {
    if confirm.trim() != "DELETE" {
        return Err(AppError::Source("Type DELETE to confirm".into()));
    }
    let (token, _) = svc.token().await?;
    svc.client.delete_account(&token).await?;
    sign_out_locally(&svc).await?;
    changed(&app);
    Ok(status(&app, &svc))
}

/// Saves everything the account holds (JSON) to `path`.
#[tauri::command]
#[specta::specta]
pub async fn account_export(svc: Svc<'_>, path: String) -> Result<(), AppError> {
    let (token, _) = svc.token().await?;
    let json = svc.client.export_account(&token).await?;
    let tmp = format!("{path}.part");
    tokio::fs::write(&tmp, json).await?;
    tokio::fs::rename(&tmp, &path).await?;
    Ok(())
}

#[tauri::command]
#[specta::specta]
pub async fn account_profile_update<R: Runtime>(
    app: AppHandle<R>,
    svc: Svc<'_>,
    display_name: Option<String>,
    share_activity: Option<bool>,
) -> Result<AccountStatus, AppError> {
    let (token, user) = svc.token().await?;
    svc.client
        .update_profile(&token, &user, display_name.as_deref(), share_activity)
        .await?;
    load_profile(&app, &svc).await?;
    Ok(status(&app, &svc))
}

#[tauri::command]
#[specta::specta]
pub async fn account_devices(svc: Svc<'_>) -> Result<Vec<Device>, AppError> {
    let (token, _) = svc.token().await?;
    Ok(svc.client.devices(&token).await?)
}

#[tauri::command]
#[specta::specta]
pub async fn account_device_remove(svc: Svc<'_>, id: String) -> Result<Vec<Device>, AppError> {
    let (token, _) = svc.token().await?;
    svc.client.remove_device(&token, &id).await?;
    Ok(svc.client.devices(&token).await?)
}

#[tauri::command]
#[specta::specta]
pub async fn account_sync_now<R: Runtime>(app: AppHandle<R>, svc: Svc<'_>) -> Result<AccountStatus, AppError> {
    if !enabled(&app) {
        return Err(AppError::Source("Turn on Yorin account (beta) first".into()));
    }
    match run_sync(&app, &svc).await {
        // Still on the waitlist: the status says so; not a failure to toast.
        Err(e) if beta::status_of(&e).is_some() => {}
        r => {
            r?;
        }
    }
    Ok(status(&app, &svc))
}

/// Redeems a closed-beta invite code. On `approved` it syncs at once.
#[tauri::command]
#[specta::specta]
pub async fn account_redeem_invite<R: Runtime>(
    app: AppHandle<R>,
    svc: Svc<'_>,
    code: String,
) -> Result<Redeem, AppError> {
    let (token, _) = svc.token().await?;
    let r = svc.client.redeem_invite(&token, &code).await?;
    {
        let mut st = svc.sync.lock().unwrap_or_else(|e| e.into_inner());
        match r {
            Redeem::Approved => st.beta = Some(BetaStatus::Approved),
            Redeem::Blocked => st.beta = Some(BetaStatus::Blocked),
            _ => {}
        }
    }
    if r == Redeem::Approved {
        svc.now.notify_one();
    }
    changed(&app);
    Ok(r)
}

// ── friends ─────────────────────────────────────────────────────────────────────────────────

#[tauri::command]
#[specta::specta]
pub async fn account_friends(svc: Svc<'_>) -> Result<Vec<Friend>, AppError> {
    let (token, _) = svc.token().await?;
    Ok(svc.client.friends(&token).await?)
}

#[tauri::command]
#[specta::specta]
pub async fn account_friend_request(svc: Svc<'_>, code: String) -> Result<FriendRequest, AppError> {
    let (token, _) = svc.token().await?;
    Ok(svc.client.request_friend(&token, &code).await?)
}

#[tauri::command]
#[specta::specta]
pub async fn account_friend_accept(svc: Svc<'_>, user_id: String) -> Result<Vec<Friend>, AppError> {
    let (token, _) = svc.token().await?;
    svc.client.accept_friend(&token, &user_id).await?;
    Ok(svc.client.friends(&token).await?)
}

/// Removes a friend, declines a request or withdraws one.
#[tauri::command]
#[specta::specta]
pub async fn account_friend_remove(svc: Svc<'_>, user_id: String) -> Result<Vec<Friend>, AppError> {
    let (token, me) = svc.token().await?;
    svc.client.remove_friend(&token, &me, &user_id).await?;
    Ok(svc.client.friends(&token).await?)
}

#[tauri::command]
#[specta::specta]
pub async fn account_inbox(svc: Svc<'_>) -> Result<Vec<Recommendation>, AppError> {
    let (token, me) = svc.token().await?;
    Ok(svc.client.inbox(&token, &me).await?)
}

#[tauri::command]
#[specta::specta]
pub async fn account_recommendation_seen(svc: Svc<'_>, id: String) -> Result<(), AppError> {
    let (token, _) = svc.token().await?;
    Ok(svc.client.mark_seen(&token, &id).await?)
}

#[tauri::command]
#[specta::specta]
pub async fn account_feed(svc: Svc<'_>) -> Result<Vec<Activity>, AppError> {
    let (token, _) = svc.token().await?;
    Ok(svc.client.feed(&token).await?)
}

/// `manga` or `media`, and the local id.
#[derive(Debug, Clone, Copy, Serialize, Deserialize, Type, PartialEq, Eq)]
#[serde(rename_all = "lowercase")]
pub enum TitleOwner {
    Manga,
    Media,
}

impl From<TitleOwner> for Owner {
    fn from(o: TitleOwner) -> Self {
        match o {
            TitleOwner::Manga => Owner::Manga,
            TitleOwner::Media => Owner::Media,
        }
    }
}

/// Recommends a local title to friends, with an optional note. Returns how many were sent.
#[tauri::command]
#[specta::specta]
pub async fn account_recommend(
    svc: Svc<'_>,
    friends: Vec<String>,
    owner: TitleOwner,
    id: u32,
    note: String,
) -> Result<u32, AppError> {
    let (kind, item) = {
        let conn = svc.db.lock().unwrap_or_else(|e| e.into_inner());
        store::shared_item(&conn, owner.into(), id as i64)?
    }
    .ok_or_else(|| AppError::NotFound("That title isn't here any more".into()))?;
    let (token, _) = svc.token().await?;
    let mut sent = 0;
    for f in &friends {
        svc.client.recommend(&token, f, &kind, &item, &note).await?;
        sent += 1;
    }
    Ok(sent)
}

/// Where a recommended or posted title opens.
#[derive(Debug, Clone, Serialize, Type)]
#[serde(tag = "type", rename_all = "camelCase")]
pub enum OpenTarget {
    Manga {
        id: u32,
    },
    Media {
        kind: String,
        id: u32,
    },
    /// Not here and its source isn't installed: search for it in this mode (`manga`, `anime`, `movies`).
    Search {
        query: String,
        mode: String,
    },
}

/// Opens a shared title: the library row, else a row from its source when installed (or Cinemeta by IMDb id for
/// movies and shows), else a search.
#[tauri::command]
#[specta::specta]
pub async fn account_open_item(
    svc: Svc<'_>,
    manga: State<'_, Arc<MangaState>>,
    media: State<'_, Arc<MediaState>>,
    kind: String,
    item: SharedItem,
) -> Result<OpenTarget, AppError> {
    let source: Option<i64> = item.source_id.parse().ok();
    let key = if !item.item_key.is_empty() {
        item.item_key.clone()
    } else if let Some(s) = source {
        if kind == "manga" {
            keys::manga_item(s, &item.url)
        } else {
            keys::media_item(s, &item.url)
        }
    } else {
        String::new()
    };
    let conn = svc.db.lock().unwrap_or_else(|e| e.into_inner());
    if let Some((owner, id, k)) = store::find_local(&conn, &key)? {
        return Ok(match owner {
            Owner::Manga => OpenTarget::Manga { id: id as u32 },
            Owner::Media => OpenTarget::Media { kind: k, id: id as u32 },
        });
    }
    let title = if item.title.is_empty() {
        item.url.clone()
    } else {
        item.title.clone()
    };
    let cover = item.cover.as_deref().filter(|c| c.starts_with("http"));
    if kind == "manga" {
        if let Some(s) = source.filter(|s| manga.source(*s).is_ok() && !item.url.is_empty()) {
            let row = yorin_db::manga::network_to_local(
                &conn,
                s,
                &yorin_db::manga::NetworkManga {
                    url: item.url.clone(),
                    title,
                    artist: None,
                    author: None,
                    description: None,
                    genre: None,
                    status: 0,
                    thumbnail_url: cover.map(str::to_string),
                    update_strategy: 0,
                },
            )?;
            return Ok(OpenTarget::Manga { id: row.id as u32 });
        }
        return Ok(OpenTarget::Search {
            query: item.title,
            mode: "manga".into(),
        });
    }
    let media_kind = match kind.as_str() {
        "movie" => yorin_db::media::MediaKind::Movie,
        "tv" => yorin_db::media::MediaKind::Tv,
        _ => yorin_db::media::MediaKind::Anime,
    };
    let stremio = yorin_stremio::library::SOURCE_ID;
    let installed = source.is_some_and(|s| s == stremio || media.sources.get(s).is_some());
    if let (true, Some(s)) = (installed && !item.url.is_empty(), source) {
        let row = yorin_db::media::upsert(&conn, s, &item.url, media_kind, &title, cover)?;
        return Ok(OpenTarget::Media {
            kind,
            id: row.id as u32,
        });
    }
    if kind != "anime" {
        if let Some(imdb) = item.external_ids.get("imdb").filter(|i| i.starts_with("tt")) {
            let url = yorin_stremio::library::entry_url(if kind == "movie" { "movie" } else { "series" }, imdb);
            let row = yorin_db::media::upsert(&conn, stremio, &url, media_kind, &title, cover)?;
            return Ok(OpenTarget::Media {
                kind,
                id: row.id as u32,
            });
        }
    }
    Ok(OpenTarget::Search {
        query: item.title,
        mode: if kind == "anime" {
            "anime".into()
        } else {
            "movies".into()
        },
    })
}

// ── the feed ────────────────────────────────────────────────────────────────────────────────

/// Posts "added" or "finished" for a local title when the user shares activity (each title once per kind).
pub fn activity<R: Runtime>(app: &AppHandle<R>, kind: &'static str, owner: Owner, id: i64) {
    let Some(svc) = service(app) else { return };
    if !enabled(app) || svc.signed_in().is_none() || svc.held() {
        return;
    }
    let sharing = svc
        .profile
        .lock()
        .unwrap_or_else(|e| e.into_inner())
        .as_ref()
        .is_some_and(|p| p.share_activity);
    if !sharing {
        return;
    }
    tauri::async_runtime::spawn(async move {
        let item = {
            let conn = svc.db.lock().unwrap_or_else(|e| e.into_inner());
            if kind == "finished" && !store::is_finished(&conn, owner, id).unwrap_or(false) {
                return;
            }
            let Ok(Some((item_kind, item))) = store::shared_item(&conn, owner, id) else {
                return;
            };
            let mark = format!("posted:{kind}:{}", item.item_key);
            if store::meta_get(&conn, &mark).ok().flatten().is_some() {
                return;
            }
            Some((item_kind, item, mark))
        };
        let Some((item_kind, item, mark)) = item else { return };
        let Ok((token, _)) = svc.token().await else { return };
        match svc.client.post_activity(&token, kind, &item_kind, &item).await {
            Ok(()) => {
                let conn = svc.db.lock().unwrap_or_else(|e| e.into_inner());
                let _ = store::meta_set(&conn, &mark, &time::now_ms().to_string());
            }
            Err(e) => eprintln!("account: couldn't post activity: {e}"),
        }
    });
}

/// After reading or watching: "finished" for the chapter's / episode's title, when it is.
pub fn unit_finished<R: Runtime>(app: &AppHandle<R>, owner: Owner, unit_id: i64) {
    let Some(svc) = service(app) else { return };
    let title = {
        let conn = svc.db.lock().unwrap_or_else(|e| e.into_inner());
        let sql = match owner {
            Owner::Manga => "SELECT manga_id FROM chapters WHERE _id = ?",
            Owner::Media => "SELECT media_id FROM media_episode WHERE _id = ?",
        };
        conn.query_row(sql, [unit_id], |r| r.get::<_, i64>(0)).ok()
    };
    if let Some(t) = title {
        activity(app, "finished", owner, t);
    }
}
