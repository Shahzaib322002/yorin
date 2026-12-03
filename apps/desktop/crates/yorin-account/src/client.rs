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

/// The message in GoTrue, PostgREST and function errors.
pub fn message(v: &Value) -> Option<String> {
    for key in ["error_description", "msg", "message", "error"] {
        if let Some(s) = v.get(key).and_then(Value::as_str).filter(|s| !s.is_empty()) {
            return Some(s.to_string());
        }
    }
    None
}
