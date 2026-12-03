//! Browser logins: PKCE, state, the redirect parser, the app's URL-scheme redirects and the loopback catcher.
//!
//! The built-in clients are the iOS app's public ones, so nobody has to register anything: AniList (implicit grant,
//! back to `tachiyomi-ios://…` with the token in the fragment), MyAnimeList (PKCE plain, back to
//! `tachiyomi://myanimelist-auth`) and Trakt (PKCE S256, back to `tachiyomi://trakt-auth`, or its out-of-band code
//! page). The desktop app registers both schemes (tauri-plugin-deep-link) and routes them into the login. A custom
//! client (env var or `trackers.json`) redirects to the loopback `http://127.0.0.1:47811/callback/<t>` instead. The
//! login sheet always takes a pasted code or address as well.

use std::{
    io::{Read, Write},
    net::{TcpListener, TcpStream},
    sync::{
        atomic::{AtomicBool, Ordering},
        Arc,
    },
    time::{Duration, Instant},
};

use base64::Engine;
use sha2::{Digest, Sha256};

use crate::{model::TrackerId, TrackError};

pub const LOOPBACK_PORT: u16 = 47811;

/// The path segment per tracker in the loopback redirect.
pub fn slug(tracker: TrackerId) -> &'static str {
    match tracker {
        TrackerId::AniList => "anilist",
        TrackerId::MyAnimeList => "mal",
        TrackerId::Kitsu => "kitsu",
        TrackerId::MangaUpdates => "mangaupdates",
        TrackerId::Trakt => "trakt",
        TrackerId::Simkl => "simkl",
    }
}

/// The redirect to register on the tracker's desktop client.
pub fn loopback_redirect(tracker: TrackerId) -> String {
    format!("http://127.0.0.1:{LOOPBACK_PORT}/callback/{}", slug(tracker))
}

/// The URL schemes the desktop app registers for login redirects (the iOS app's).
pub const APP_SCHEMES: [&str; 2] = ["tachiyomi", "tachiyomi-ios"];

/// Where the built-in (iOS) clients send the browser back. AniList's is decided by its registration (only the scheme
/// matters); MyAnimeList and Trakt name theirs.
pub const ANILIST_APP_REDIRECT: &str = "tachiyomi-ios://anilist-auth";
pub const MAL_APP_REDIRECT: &str = "tachiyomi://myanimelist-auth";
pub const TRAKT_APP_REDIRECT: &str = "tachiyomi://trakt-auth";
/// Trakt's out-of-band redirect: the page shows a code to paste.
pub const TRAKT_OOB_REDIRECT: &str = "urn:ietf:wg:oauth:2.0:oob";

/// The client ids the desktop uses. Resolved by the app from build-time env vars, then the user's `trackers.json`,
/// then these defaults: the public ids the iOS app ships (AniList, MyAnimeList, Trakt, Simkl). With a built-in id the
/// login comes back through the app's URL scheme; a custom id comes back to the loopback unless `redirects` says
/// otherwise.
#[derive(Debug, Clone, PartialEq, Default)]
pub struct Clients {
    pub anilist: Option<String>,
    pub mal: Option<String>,
    pub trakt: Option<String>,
    pub simkl: Option<String>,
    /// Overrides the loopback redirect per tracker (e.g. AniList's `https://anilist.co/api/v2/oauth/pin`).
    pub redirects: Vec<(TrackerId, String)>,
}

pub const ANILIST_MOBILE_CLIENT_ID: &str = "56585";
pub const MAL_MOBILE_CLIENT_ID: &str = "28e86daacfeb9c1e58fe0003b06fa31a";
pub const TRAKT_MOBILE_CLIENT_ID: &str = "nPyMAMtI9Gyh_0R0r2IGiR-7pDtmsfOUfCTg07-Ftb0";
pub const SIMKL_MOBILE_CLIENT_ID: &str = "bea5702c4608d728052096ea3e16018078ca0af4ac9845a1098596bda9bca096";

impl Clients {
    pub fn defaults() -> Self {
        Self {
            anilist: Some(ANILIST_MOBILE_CLIENT_ID.into()),
            mal: Some(MAL_MOBILE_CLIENT_ID.into()),
            trakt: Some(TRAKT_MOBILE_CLIENT_ID.into()),
            simkl: Some(SIMKL_MOBILE_CLIENT_ID.into()),
            redirects: vec![],
        }
    }

    /// The id for a tracker that needs one, or `NotConfigured` with what to do.
    pub fn id(&self, tracker: TrackerId) -> Result<&str, TrackError> {
        let id = match tracker {
            TrackerId::AniList => self.anilist.as_deref(),
            TrackerId::MyAnimeList => self.mal.as_deref(),
            TrackerId::Trakt => self.trakt.as_deref(),
            TrackerId::Simkl => self.simkl.as_deref(),
            _ => Some(""),
        };
        id.filter(|s| !s.is_empty() || matches!(tracker, TrackerId::Kitsu | TrackerId::MangaUpdates))
            .ok_or_else(|| {
                TrackError::NotConfigured(format!(
                    "{} needs a desktop client id. Register one with the redirect {} and set it in trackers.json (see the desktop README, \"Tracker clients\").",
                    tracker.name(),
                    loopback_redirect(tracker)
                ))
            })
    }

    pub fn configured(&self, tracker: TrackerId) -> bool {
        self.id(tracker).is_ok()
    }

    /// True when the tracker uses the iOS app's public client (and so its URL-scheme redirect).
    pub fn built_in(&self, tracker: TrackerId) -> bool {
        let (id, builtin) = match tracker {
            TrackerId::AniList => (self.anilist.as_deref(), ANILIST_MOBILE_CLIENT_ID),
            TrackerId::MyAnimeList => (self.mal.as_deref(), MAL_MOBILE_CLIENT_ID),
            TrackerId::Trakt => (self.trakt.as_deref(), TRAKT_MOBILE_CLIENT_ID),
            _ => return false,
        };
        id == Some(builtin)
    }

    /// The redirect a browser login uses: an explicit override, the app's URL scheme for a built-in client, or the
    /// loopback for a custom one.
    pub fn redirect(&self, tracker: TrackerId) -> String {
        if let Some((_, r)) = self.redirects.iter().find(|(t, _)| *t == tracker) {
            return r.clone();
        }
        match tracker {
            TrackerId::AniList if self.built_in(tracker) => ANILIST_APP_REDIRECT.into(),
            TrackerId::MyAnimeList if self.built_in(tracker) => MAL_APP_REDIRECT.into(),
            TrackerId::Trakt if self.built_in(tracker) => TRAKT_APP_REDIRECT.into(),
            _ => loopback_redirect(tracker),
        }
    }
}

/// True for a loopback redirect (caught by [`catch_redirect`]).
pub fn is_loopback(redirect: &str) -> bool {
    redirect.starts_with("http://127.0.0.1")
}

/// The tracker a deep link into the app is for: `tachiyomi://trakt-auth?…`, `tachiyomi://myanimelist-auth?…`,
/// `tachiyomi-ios://…#access_token=…` (AniList). None for anything else.
pub fn tracker_for_link(url: &str) -> Option<TrackerId> {
    let (scheme, rest) = url.split_once("://")?;
    let host = rest.split(['/', '?', '#']).next().unwrap_or("").to_ascii_lowercase();
    match (scheme.to_ascii_lowercase().as_str(), host.as_str()) {
        ("tachiyomi", "trakt-auth") => Some(TrackerId::Trakt),
        ("tachiyomi", "myanimelist-auth") => Some(TrackerId::MyAnimeList),
        ("tachiyomi", "anilist-auth") | ("tachiyomi-ios", _) => Some(TrackerId::AniList),
        _ => None,
    }
}

fn random_bytes(n: usize) -> Vec<u8> {
    let mut buf = vec![0u8; n];
    if getrandom::fill(&mut buf).is_err() {
        // Never expected; fall back to time-derived bytes rather than failing a login.
        let seed = crate::model::now_ms() as u64;
        for (i, b) in buf.iter_mut().enumerate() {
            *b = (seed.wrapping_mul(6364136223846793005).wrapping_add(i as u64) >> 33) as u8;
        }
    }
    buf
}

fn b64url(bytes: &[u8]) -> String {
    base64::engine::general_purpose::URL_SAFE_NO_PAD.encode(bytes)
}

/// A random state for the authorize URL.
pub fn random_state() -> String {
    b64url(&random_bytes(16))
}

/// A PKCE verifier: base64url of `bytes` random bytes (50 → 67 chars, inside RFC 7636's 43–128).
pub fn pkce_verifier() -> String {
    b64url(&random_bytes(48))
}

/// `BASE64URL(SHA256(verifier))`.
pub fn pkce_s256(verifier: &str) -> String {
    b64url(&Sha256::digest(verifier.as_bytes()))
}

/// What came back from a browser login.
#[derive(Debug, Clone, PartialEq, Default)]
pub struct Redirect {
    pub code: Option<String>,
    pub state: Option<String>,
    pub access_token: Option<String>,
    pub expires_in: Option<i64>,
    pub error: Option<String>,
}

/// Reads a redirect address (query and fragment), or a pasted bare code/token.
pub fn parse_redirect(input: &str) -> Redirect {
    let input = input.trim();
    let looks_like_url = input.contains("://") || input.starts_with('/') || input.contains('?') || input.contains('#');
    if !looks_like_url {
        // A pasted code (Trakt's out-of-band page) or token (AniList's PIN page): long tokens are JWTs.
        let is_token = input.len() > 200 || input.matches('.').count() == 2;
        return Redirect {
            code: (!is_token && !input.is_empty()).then(|| input.to_string()),
            access_token: is_token.then(|| input.to_string()),
            ..Default::default()
        };
    }
    let mut r = Redirect::default();
    let after_path = input.split_once('?').map(|(_, q)| q).unwrap_or("");
    let (query, fragment) = match after_path.split_once('#') {
        Some((q, f)) => (q, f),
        None => match input.split_once('#') {
            Some((_, f)) => ("", f),
            None => (after_path, ""),
        },
    };
    for part in [query, fragment] {
        for (k, v) in url::form_urlencoded::parse(part.as_bytes()) {
            let v = v.into_owned();
            match k.as_ref() {
                "code" => r.code = Some(v),
                "state" => r.state = Some(v),
                "access_token" => r.access_token = Some(v),
                "expires_in" => r.expires_in = v.parse().ok(),
                "error_description" => r.error = Some(v),
                "error" if r.error.is_none() => r.error = Some(v),
                _ => {}
            }
        }
    }
    r
}

const DONE_PAGE: &str = "<!doctype html><meta charset=utf-8><title>Yorin</title><style>body{font:16px system-ui;background:#0f0f14;color:#eee;display:grid;place-items:center;height:100vh;margin:0}</style><p>You're logged in. You can close this tab and go back to Yorin.</p>";

/// Turns `#access_token=…` (AniList's implicit grant) into a query the server can read.
const FRAGMENT_PAGE: &str = "<!doctype html><meta charset=utf-8><title>Yorin</title><script>if(location.hash.length>1){location.replace(location.pathname+'?'+location.hash.slice(1))}else{document.write('Nothing to do here.')}</script>";

/// Waits for one browser redirect to `/callback/<slug>` on the loopback port and returns its path and query. Stops
/// at `timeout` or when `cancel` is set. Blocking: run it on a blocking thread.
pub fn catch_redirect(port: u16, slug: &str, timeout: Duration, cancel: Arc<AtomicBool>) -> Result<String, TrackError> {
    let listener = TcpListener::bind(("127.0.0.1", port))
        .map_err(|e| TrackError::Network(format!("Couldn't listen on 127.0.0.1:{port} for the login: {e}")))?;
    listener
        .set_nonblocking(true)
        .map_err(|e| TrackError::Network(e.to_string()))?;
    let deadline = Instant::now() + timeout;
    let prefix = format!("/callback/{slug}");
    loop {
        if cancel.load(Ordering::Relaxed) {
            return Err(TrackError::Api("Login cancelled".into()));
        }
        if Instant::now() >= deadline {
            return Err(TrackError::Api("The login timed out. Try again.".into()));
        }
        match listener.accept() {
            Ok((stream, _)) => {
                if let Some(target) = handle(stream, &prefix) {
                    return Ok(target);
                }
            }
            Err(e) if e.kind() == std::io::ErrorKind::WouldBlock => std::thread::sleep(Duration::from_millis(80)),
            Err(e) => return Err(TrackError::Network(e.to_string())),
        }
    }
}

fn handle(mut stream: TcpStream, prefix: &str) -> Option<String> {
    let _ = stream.set_nonblocking(false);
    let _ = stream.set_read_timeout(Some(Duration::from_secs(5)));
    let mut buf = [0u8; 8192];
    let n = stream.read(&mut buf).ok()?;
    let head = String::from_utf8_lossy(&buf[..n]);
    let target = head.lines().next()?.split_whitespace().nth(1)?.to_string();
    let path = target.split('?').next().unwrap_or("");
    let (status, page, result) = if path != prefix {
        ("404 Not Found", "Not found", None)
    } else if !target.contains('?') {
        ("200 OK", FRAGMENT_PAGE, None)
    } else {
        ("200 OK", DONE_PAGE, Some(target.clone()))
    };
    let resp = format!(
        "HTTP/1.1 {status}\r\nContent-Type: text/html; charset=utf-8\r\nContent-Length: {}\r\nConnection: close\r\nCache-Control: no-store\r\n\r\n{page}",
        page.len()
    );
    let _ = stream.write_all(resp.as_bytes());
    result
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn pkce_matches_rfc7636_example() {
        // RFC 7636 appendix B.
        assert_eq!(
            pkce_s256("dBjftJeZ4CVP-mB92K27uhbUJU1p1r_wW1gFWFOEjXk"),
            "E9Melhoa2OwvFrEMTJguCHaoeK1t8URWbuGJSstw-cM"
        );
        let v = pkce_verifier();
        assert!((43..=128).contains(&v.len()));
        assert_ne!(random_state(), random_state());
    }

    #[test]
    fn parses_redirects_and_pastes() {
        let r = parse_redirect("/callback/mal?code=abc&state=xyz");
        assert_eq!((r.code.as_deref(), r.state.as_deref()), (Some("abc"), Some("xyz")));
        let r = parse_redirect(
            "http://127.0.0.1:47811/callback/anilist#access_token=tok&token_type=Bearer&expires_in=31536000",
        );
        assert_eq!(r.access_token.as_deref(), Some("tok"));
        assert_eq!(r.expires_in, Some(31_536_000));
        let r = parse_redirect("/callback/trakt?error=access_denied&error_description=The+user+denied");
        assert_eq!(r.error.as_deref(), Some("The user denied"));
        assert_eq!(parse_redirect(" 1a2b3c ").code.as_deref(), Some("1a2b3c"));
        assert_eq!(
            parse_redirect("aaa.bbb.ccc").access_token.as_deref(),
            Some("aaa.bbb.ccc")
        );
    }

    #[test]
    fn built_in_clients_use_the_app_schemes_and_custom_ones_the_loopback() {
        let c = Clients::defaults();
        for t in [
            TrackerId::AniList,
            TrackerId::MyAnimeList,
            TrackerId::Trakt,
            TrackerId::Kitsu,
        ] {
            assert!(c.configured(t), "{t:?}");
        }
        assert_eq!(c.redirect(TrackerId::Trakt), "tachiyomi://trakt-auth");
        assert_eq!(c.redirect(TrackerId::MyAnimeList), "tachiyomi://myanimelist-auth");
        assert!(c.redirect(TrackerId::AniList).starts_with("tachiyomi-ios://"));
        let custom = Clients {
            trakt: Some("mine".into()),
            anilist: None,
            ..Clients::defaults()
        };
        assert_eq!(
            custom.redirect(TrackerId::Trakt),
            "http://127.0.0.1:47811/callback/trakt"
        );
        assert!(is_loopback(&custom.redirect(TrackerId::Trakt)));
        assert!(matches!(
            custom.id(TrackerId::AniList),
            Err(TrackError::NotConfigured(_))
        ));
        let pinned = Clients {
            redirects: vec![(TrackerId::Trakt, TRAKT_OOB_REDIRECT.into())],
            ..Clients::defaults()
        };
        assert_eq!(pinned.redirect(TrackerId::Trakt), TRAKT_OOB_REDIRECT);
    }

    #[test]
    fn deep_links_route_to_their_tracker() {
        assert_eq!(
            tracker_for_link("tachiyomi://trakt-auth?code=c&state=s"),
            Some(TrackerId::Trakt)
        );
        assert_eq!(
            tracker_for_link("tachiyomi://myanimelist-auth?code=c&state=s"),
            Some(TrackerId::MyAnimeList)
        );
        assert_eq!(
            tracker_for_link("tachiyomi-ios://anilist-auth#access_token=t"),
            Some(TrackerId::AniList)
        );
        assert_eq!(tracker_for_link("tachiyomi://manga/12"), None);
        assert_eq!(tracker_for_link("yorin://title/anime/1"), None);
        let r = parse_redirect("tachiyomi-ios://anilist-auth#access_token=tok&token_type=Bearer&expires_in=5");
        assert_eq!((r.access_token.as_deref(), r.expires_in), (Some("tok"), Some(5)));
        let r = parse_redirect("tachiyomi://trakt-auth?code=test&state=x");
        assert_eq!((r.code.as_deref(), r.state.as_deref()), (Some("test"), Some("x")));
    }

    #[test]
    fn loopback_catches_the_redirect_and_the_fragment_bounce() {
        let cancel = Arc::new(AtomicBool::new(false));
        let port = 47_899;
        let handle = std::thread::spawn({
            let cancel = cancel.clone();
            move || catch_redirect(port, "anilist", Duration::from_secs(10), cancel)
        });
        let get = |path: &str| -> String {
            for _ in 0..50 {
                if let Ok(mut s) = TcpStream::connect(("127.0.0.1", port)) {
                    let _ = write!(s, "GET {path} HTTP/1.1\r\nHost: x\r\n\r\n");
                    let mut out = String::new();
                    let _ = s.read_to_string(&mut out);
                    return out;
                }
                std::thread::sleep(Duration::from_millis(20));
            }
            panic!("loopback never listened");
        };
        assert!(get("/favicon.ico").contains("404"));
        assert!(get("/callback/anilist").contains("location.hash"));
        assert!(get("/callback/anilist?access_token=t").contains("logged in"));
        assert_eq!(handle.join().unwrap().unwrap(), "/callback/anilist?access_token=t");
    }
}
