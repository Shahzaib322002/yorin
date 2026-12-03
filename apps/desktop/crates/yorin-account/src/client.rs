use std::sync::Arc;

use serde_json::Value;

use crate::{
    config::Project,
    http::{Http, HttpRequest, HttpResponse},
    AccountError, Result,
};

/// The project's REST, auth and function endpoints. Every request carries `apikey`; signed-in calls add the
/// user's Bearer token.
#[derive(Clone)]
pub struct Client {
    http: Arc<dyn Http>,
    pub base: String,
    key: String,
}

impl Client {
    pub fn new(http: Arc<dyn Http>, project: Project) -> Self {
        Self::with_project(http, project.url, project.key)
    }

    pub fn with_project(http: Arc<dyn Http>, base: &str, key: &str) -> Self {
        Self {
            http,
            base: base.trim_end_matches('/').to_string(),
            key: key.to_string(),
        }
    }

    pub fn request(&self, method: &str, path: &str) -> HttpRequest {
        HttpRequest::new(method, format!("{}{path}", self.base))
            .header("apikey", &self.key)
            .header("Accept", "application/json")
    }

    /// Sends `req` (with the user's token when given) and returns the JSON body (`Null` when empty).
    pub async fn send(&self, req: HttpRequest, token: Option<&str>) -> Result<Value> {
        let req = match token {
            Some(t) => req.header("Authorization", format!("Bearer {t}")),
            None => req,
        };
        let resp = self.http.send(req).await?;
        check(resp)
    }
}

/// 2xx → the body; 401 → signed out; 5xx and 429 → transient; anything else → the server's message.
pub fn check(resp: HttpResponse) -> Result<Value> {
    let body = resp.value();
    match resp.status {
        200..=299 => Ok(body),
        401 => Err(AccountError::SignedOut),
        403 if beta_code(&body) == Some("beta_waitlist") => Err(AccountError::Waitlist),
        403 if beta_code(&body) == Some("beta_blocked") => Err(AccountError::Blocked),
        429 | 500..=599 => Err(AccountError::Network(format!(
            "The Yorin server is busy (HTTP {}). Trying again later.",
            resp.status
        ))),
        status => Err(AccountError::Api {
            status,
            message: message(&body).unwrap_or_else(|| format!("The Yorin server refused this (HTTP {status})")),
        }),
    }
}

/// `beta_waitlist` / `beta_blocked` from a PostgREST error (`details`, or the start of `message`).
fn beta_code(v: &Value) -> Option<&'static str> {
    ["details", "message"].iter().find_map(|k| {
        let s = v.get(*k)?.as_str()?;
        ["beta_waitlist", "beta_blocked"].into_iter().find(|c| s.starts_with(c))
    })
}

/// The message in GoTrue, PostgREST and function errors. A leading machine code (`quota_exceeded: …`) is dropped.
pub fn message(v: &Value) -> Option<String> {
    for key in ["error_description", "msg", "message", "error"] {
        if let Some(s) = v.get(key).and_then(Value::as_str).filter(|s| !s.is_empty()) {
            return Some(human(s));
        }
    }
    None
}

/// `quota_exceeded: this account …` → `This account …`.
fn human(s: &str) -> String {
    match s.split_once(": ") {
        Some((code, rest)) if !code.is_empty() && code.chars().all(|c| c.is_ascii_lowercase() || c == '_') => {
            let mut c = rest.chars();
            c.next()
                .map(|f| f.to_uppercase().chain(c).collect())
                .unwrap_or_default()
        }
        _ => s.to_string(),
    }
}
