//! Sign-in with PKCE through the system browser, token refresh, sign-out and the magic-link exchange the QR login
//! ends with (contract § Auth).

use base64::Engine;
use serde::{Deserialize, Serialize};
use serde_json::{json, Value};
use sha2::{Digest, Sha256};

use crate::{config::REDIRECT, AccountError, Client, Result};

/// Refresh this long before the access token expires.
pub const REFRESH_MARGIN_MS: i64 = 60_000;

#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize, specta::Type)]
#[serde(rename_all = "lowercase")]
pub enum Provider {
    Google,
    Discord,
}

impl Provider {
    pub fn as_str(self) -> &'static str {
        match self {
            Provider::Google => "google",
            Provider::Discord => "discord",
        }
    }
}

/// The user's session. Kept by the app in the OS keyring, never in files or logs.
#[derive(Clone, PartialEq, Serialize, Deserialize)]
pub struct Session {
    pub access_token: String,
    pub refresh_token: String,
    /// Unix ms.
    pub expires_at: i64,
    pub user_id: String,
    pub email: Option<String>,
    /// The provider's name and picture (`user_metadata`), for the first paint before the profile loads.
    #[serde(default)]
    pub name: Option<String>,
    #[serde(default)]
    pub avatar_url: Option<String>,
}

impl std::fmt::Debug for Session {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        f.debug_struct("Session")
            .field("user_id", &self.user_id)
            .field("expires_at", &self.expires_at)
            .finish_non_exhaustive()
    }
}

impl Session {
    pub fn needs_refresh(&self, now: i64) -> bool {
        now >= self.expires_at - REFRESH_MARGIN_MS
    }

    /// From a GoTrue token response (`access_token`, `refresh_token`, `expires_in` or `expires_at`, `user`).
    pub fn from_response(v: &Value, now: i64) -> Result<Self> {
        let s = |k: &str| v.get(k).and_then(Value::as_str).map(str::to_string);
        let (Some(access_token), Some(refresh_token)) = (s("access_token"), s("refresh_token")) else {
            return Err(AccountError::Invalid("The sign-in answer had no session".into()));
        };
        let expires_at = match (
            v.get("expires_at").and_then(Value::as_i64),
            v.get("expires_in").and_then(Value::as_i64),
        ) {
            (Some(at), _) => at * 1000,
            (None, Some(secs)) => now + secs * 1000,
            (None, None) => now + 3_600_000,
        };
        let user = v.get("user").cloned().unwrap_or(Value::Null);
        let user_id = user
            .get("id")
            .and_then(Value::as_str)
            .ok_or_else(|| AccountError::Invalid("The sign-in answer had no user".into()))?
            .to_string();
        let meta = user.get("user_metadata").cloned().unwrap_or(Value::Null);
        let meta_str = |keys: &[&str]| {
            keys.iter()
                .find_map(|k| meta.get(*k).and_then(Value::as_str).filter(|s| !s.is_empty()))
                .map(str::to_string)
        };
        Ok(Self {
            access_token,
            refresh_token,
            expires_at,
            user_id,
            email: user.get("email").and_then(Value::as_str).map(str::to_string),
            name: meta_str(&["full_name", "name", "user_name"]),
            avatar_url: meta_str(&["avatar_url", "picture"]),
        })
    }
}

fn random_bytes(n: usize) -> Vec<u8> {
    let mut buf = vec![0u8; n];
    getrandom::fill(&mut buf).expect("the OS random source");
    buf
}

pub fn b64url(bytes: &[u8]) -> String {
    base64::engine::general_purpose::URL_SAFE_NO_PAD.encode(bytes)
}

/// A PKCE pair (RFC 7636, S256).
#[derive(Clone, PartialEq)]
pub struct Pkce {
    pub verifier: String,
    pub challenge: String,
}

impl Pkce {
    pub fn new() -> Self {
        Self::from_verifier(b64url(&random_bytes(48)))
    }

    pub fn from_verifier(verifier: String) -> Self {
        let challenge = b64url(&Sha256::digest(verifier.as_bytes()));
        Self { verifier, challenge }
    }
}

impl Default for Pkce {
    fn default() -> Self {
        Self::new()
    }
}

/// The page the system browser opens. `redirect` is where the browser comes back: the desktop's loopback address
/// (`http://127.0.0.1:47811/callback/yorin`, which works in dev runs too) or `yorin://auth-callback`.
pub fn authorize_url(base: &str, provider: Provider, challenge: &str, redirect: &str) -> String {
    let mut url = url::Url::parse(&format!("{}/auth/v1/authorize", base.trim_end_matches('/'))).expect("base url");
    url.query_pairs_mut()
        .append_pair("provider", provider.as_str())
        .append_pair("redirect_to", redirect)
        .append_pair("code_challenge", challenge)
        .append_pair("code_challenge_method", "s256");
    url.to_string()
}

/// Whether `link` is the sign-in redirect (`yorin://auth-callback…`).
pub fn is_callback(link: &str) -> bool {
    link.trim().starts_with(REDIRECT)
}

/// The `code` of the redirect, or the provider's error (`error_description`), from the query or the fragment.
pub fn parse_callback(link: &str) -> Result<String> {
    let link = link.trim();
    let params = link
        .split_once('?')
        .map(|(_, q)| q)
        .into_iter()
        .chain(link.split_once('#').map(|(_, f)| f))
        .flat_map(|q| url::form_urlencoded::parse(q.split('#').next().unwrap_or_default().as_bytes()).into_owned())
        .collect::<Vec<_>>();
    let get = |k: &str| params.iter().find(|(n, _)| n == k).map(|(_, v)| v.clone());
    if let Some(code) = get("code").filter(|c| !c.is_empty()) {
        return Ok(code);
    }
    let reason = get("error_description").or_else(|| get("error"));
    Err(AccountError::Invalid(match reason {
        Some(r) => format!("Sign-in didn't finish: {r}"),
        None => "The sign-in link has no code".into(),
    }))
}

impl Client {
    /// `POST /auth/v1/token?grant_type=pkce` with the browser's code.
    pub async fn exchange_code(&self, code: &str, verifier: &str, now: i64) -> Result<Session> {
        let req = self
            .request("POST", "/auth/v1/token?grant_type=pkce")
            .json(&json!({ "auth_code": code, "code_verifier": verifier }));
        let v = self.send(req, None).await?;
        Session::from_response(&v, now)
    }

    /// `POST /auth/v1/token?grant_type=refresh_token`. A refused refresh token means signed out.
    pub async fn refresh(&self, refresh_token: &str, now: i64) -> Result<Session> {
        let req = self
            .request("POST", "/auth/v1/token?grant_type=refresh_token")
            .json(&json!({ "refresh_token": refresh_token }));
        match self.send(req, None).await {
            Ok(v) => Session::from_response(&v, now),
            Err(AccountError::Api {
                status: 400 | 403 | 404,
                ..
            }) => Err(AccountError::SignedOut),
            Err(e) => Err(e),
        }
    }

    /// `POST /auth/v1/logout`. A session the server already dropped counts as signed out.
    pub async fn logout(&self, access_token: &str) -> Result<()> {
        match self
            .send(self.request("POST", "/auth/v1/logout"), Some(access_token))
            .await
        {
            Ok(_) | Err(AccountError::SignedOut) | Err(AccountError::Api { .. }) => Ok(()),
            Err(e) => Err(e),
        }
    }

    /// `POST /auth/v1/verify` with the QR login's `token_hash`: this device's own session.
    pub async fn verify_magiclink(&self, token_hash: &str, now: i64) -> Result<Session> {
        let req = self
            .request("POST", "/auth/v1/verify")
            .json(&json!({ "type": "magiclink", "token_hash": token_hash }));
        let v = self.send(req, None).await?;
        Session::from_response(&v, now)
    }
}

#[cfg(test)]
mod tests {
    use std::sync::Arc;

    use super::*;
    use crate::http::{HttpResponse, MockHttp};

    #[test]
    fn pkce_matches_rfc7636() {
        let p = Pkce::from_verifier("dBjftJeZ4CVP-mB92K27uhbUJU1p1r_wW1gFWFOEjXk".into());
        assert_eq!(p.challenge, "E9Melhoa2OwvFrEMTJguCHaoeK1t8URWbuGJSstw-cM");
        let fresh = Pkce::new();
        assert!((43..=128).contains(&fresh.verifier.len()));
        assert_ne!(fresh.verifier, Pkce::new().verifier);
    }

    #[test]
    fn authorize_url_has_the_contract_params() {
        let u = authorize_url("https://x.supabase.co", Provider::Discord, "abc", REDIRECT);
        assert_eq!(
            u,
            "https://x.supabase.co/auth/v1/authorize?provider=discord&redirect_to=yorin%3A%2F%2Fauth-callback\
             &code_challenge=abc&code_challenge_method=s256"
        );
    }

    #[test]
    fn callback_code_and_errors() {
        assert_eq!(parse_callback("yorin://auth-callback?code=c0de").unwrap(), "c0de");
        assert_eq!(parse_callback("yorin://auth-callback#code=x&state=1").unwrap(), "x");
        let e = parse_callback("yorin://auth-callback?error=access_denied&error_description=User+said+no").unwrap_err();
        assert_eq!(e.to_string(), "Sign-in didn't finish: User said no");
        assert!(is_callback("yorin://auth-callback?code=1"));
        assert!(!is_callback("yorin://login?code=1"));
    }

    fn token_body() -> Value {
        json!({
            "access_token": "at", "refresh_token": "rt", "expires_in": 3600,
            "user": { "id": "u1", "email": "a@b.c", "user_metadata": { "full_name": "Ann", "avatar_url": "https://i/a.png" } }
        })
    }

    #[tokio::test]
    async fn exchange_and_refresh() {
        let http = Arc::new(MockHttp::new(|req| {
            if req.url.ends_with("grant_type=refresh_token") && req.body_json()["refresh_token"] == "dead" {
                return HttpResponse::json(
                    400,
                    &json!({ "error": "invalid_grant", "error_description": "Invalid Refresh Token" }),
                );
            }
            HttpResponse::json(200, &token_body())
        }));
        let c = Client::with_project(http.clone(), "https://x.supabase.co", "pk");
        let s = c.exchange_code("code", "verifier", 1_000).await.unwrap();
        assert_eq!(
            (s.user_id.as_str(), s.expires_at, s.name.as_deref()),
            ("u1", 3_601_000, Some("Ann"))
        );
        let req = &http.requests()[0];
        assert_eq!(req.url, "https://x.supabase.co/auth/v1/token?grant_type=pkce");
        assert_eq!(req.header_value("apikey"), Some("pk"));
        assert_eq!(
            req.body_json(),
            json!({ "auth_code": "code", "code_verifier": "verifier" })
        );

        assert!(!s.needs_refresh(3_540_000 - 1));
        assert!(s.needs_refresh(3_541_000));
        assert_eq!(c.refresh("rt", 0).await.unwrap().access_token, "at");
        assert_eq!(c.refresh("dead", 0).await.unwrap_err(), AccountError::SignedOut);
    }

    #[test]
    fn session_debug_hides_tokens() {
        let s = Session::from_response(&token_body(), 0).unwrap();
        let shown = format!("{s:?}");
        assert!(!shown.contains("at\"") && !shown.contains("rt"));
    }
}
