//! "Sign in with your phone" (contract § QR login): this computer is the new device that shows a QR code and the
//! pair code; a signed-in device approves it. Also the approving side, for a `yorin://login?code=` link opened here.

use serde::{Deserialize, Serialize};
use serde_json::{json, Value};

use crate::{auth::Session, config::LOGIN_LINK, time, AccountError, Client, Result};

/// Poll every 2 s; the server's request lives 5 min.
pub const POLL_INTERVAL_MS: u64 = 2_000;
pub const LIFETIME_MS: i64 = 5 * 60_000;

#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
pub struct QrStart {
    pub code: String,
    pub pair_code: String,
    /// Unix ms.
    pub expires_at: i64,
}

impl QrStart {
    /// What the QR code holds.
    pub fn link(&self) -> String {
        login_link(&self.code)
    }
}

pub fn login_link(code: &str) -> String {
    let mut url = url::Url::parse(LOGIN_LINK).expect("login link");
    url.query_pairs_mut().append_pair("code", code);
    url.to_string()
}

/// The code of a `yorin://login?code=…` link.
pub fn parse_login_link(link: &str) -> Option<String> {
    let rest = link.trim().strip_prefix(LOGIN_LINK)?;
    let query = rest.strip_prefix('/').unwrap_or(rest).strip_prefix('?')?;
    url::form_urlencoded::parse(query.as_bytes())
        .find(|(k, _)| k == "code")
        .map(|(_, v)| v.into_owned())
        .filter(|c| (20..=64).contains(&c.len()))
}

#[derive(Debug, Clone, PartialEq)]
pub enum PollStatus {
    Pending,
    Expired,
    Approved { token_hash: String },
}

#[derive(Debug, Clone, PartialEq, Serialize, Deserialize, specta::Type)]
#[serde(rename_all = "camelCase")]
pub struct Approved {
    pub device_name: String,
    pub platform: String,
    pub pair_code: String,
}

impl Client {
    async fn device_login(&self, body: Value, token: Option<&str>) -> Result<Value> {
        self.send(self.request("POST", "/functions/v1/device-login").json(&body), token)
            .await
    }

    /// Step 1 on the new device.
    pub async fn qr_start(&self, device_name: &str, platform: &str, now: i64) -> Result<QrStart> {
        let v = self
            .device_login(
                json!({ "action": "start", "device_name": device_name, "platform": platform }),
                None,
            )
            .await?;
        let s = |k: &str| v.get(k).and_then(Value::as_str).map(str::to_string);
        let (Some(code), Some(pair_code)) = (s("code"), s("pair_code")) else {
            return Err(AccountError::Invalid("The server didn't start a login".into()));
        };
        let expires_at = s("expires_at")
            .and_then(|t| time::parse_iso(&t))
            .unwrap_or(now + LIFETIME_MS);
        Ok(QrStart {
            code,
            pair_code,
            expires_at,
        })
    }

    /// One poll. A request the server no longer knows is expired.
    pub async fn qr_poll(&self, code: &str) -> Result<PollStatus> {
        let v = match self.device_login(json!({ "action": "poll", "code": code }), None).await {
            Ok(v) => v,
            Err(AccountError::Api { status: 410, .. }) => return Ok(PollStatus::Expired),
            Err(e) => return Err(e),
        };
        Ok(match v.get("status").and_then(Value::as_str) {
            Some("approved") => match v.get("token_hash").and_then(Value::as_str) {
                Some(t) => PollStatus::Approved {
                    token_hash: t.to_string(),
                },
                None => PollStatus::Pending,
            },
            Some("expired") => PollStatus::Expired,
            _ => PollStatus::Pending,
        })
    }

    /// One poll and, once approved, the magic-link exchange: `Some(session)` when signed in.
    pub async fn qr_step(&self, code: &str, now: i64) -> Result<Option<Session>> {
        match self.qr_poll(code).await? {
            PollStatus::Pending => Ok(None),
            PollStatus::Expired => Err(AccountError::Expired(
                "The code expired. Show a new one to try again.".into(),
            )),
            PollStatus::Approved { token_hash } => self.verify_magiclink(&token_hash, now).await.map(Some),
        }
    }

    /// The approving side: signs the device behind `code` in to this account.
    pub async fn qr_approve(&self, code: &str, access_token: &str) -> Result<Approved> {
        let v = match self
            .device_login(json!({ "action": "approve", "code": code }), Some(access_token))
            .await
        {
            Ok(v) => v,
            Err(AccountError::Api { status: 410, .. }) => {
                return Err(AccountError::Expired("That sign-in code expired.".into()))
            }
            Err(AccountError::Api { status: 409, .. }) => {
                return Err(AccountError::Invalid("That sign-in code was already used.".into()))
            }
            Err(e) => return Err(e),
        };
        let s = |k: &str| v.get(k).and_then(Value::as_str).unwrap_or_default().to_string();
        Ok(Approved {
            device_name: s("device_name"),
            platform: s("platform"),
            pair_code: s("pair_code"),
        })
    }
}

/// The QR code of `text` as SVG: dark modules on a light square with the quiet zone, so it scans in either theme.
pub fn qr_svg(text: &str) -> Result<String> {
    let code = qrcode::QrCode::with_error_correction_level(text.as_bytes(), qrcode::EcLevel::M)
        .map_err(|e| AccountError::Invalid(e.to_string()))?;
    let width = code.width();
    let quiet = 2;
    let size = width + quiet * 2;
    let mut path = String::new();
    for (i, color) in code.to_colors().iter().enumerate() {
        if *color == qrcode::Color::Dark {
            let (x, y) = (i % width + quiet, i / width + quiet);
            path.push_str(&format!("M{x} {y}h1v1h-1z"));
        }
    }
    Ok(format!(
        "<svg xmlns=\"http://www.w3.org/2000/svg\" viewBox=\"0 0 {size} {size}\" shape-rendering=\"crispEdges\">\
         <rect width=\"{size}\" height=\"{size}\" fill=\"#fff\"/><path d=\"{path}\" fill=\"#000\"/></svg>"
    ))
}

#[cfg(test)]
mod tests {
    use std::sync::{
        atomic::{AtomicUsize, Ordering},
        Arc,
    };

    use super::*;
    use crate::http::{HttpResponse, MockHttp};

    const CODE: &str = "abcdefghijklmnopqrstuvwxyz012345";

    #[test]
    fn links() {
        let link = login_link(CODE);
        assert_eq!(link, format!("yorin://login?code={CODE}"));
        assert_eq!(parse_login_link(&link).as_deref(), Some(CODE));
        assert_eq!(parse_login_link("yorin://login/?code=short"), None);
        assert_eq!(parse_login_link("yorin://auth-callback?code=x"), None);
        let svg = qr_svg(&link).unwrap();
        assert!(svg.starts_with("<svg") && svg.contains("<path d=\"M"));
    }

    /// Start, two pending polls, approval, then the magic-link exchange.
    #[tokio::test]
    async fn new_device_flow() {
        let polls = Arc::new(AtomicUsize::new(0));
        let p = polls.clone();
        let http = Arc::new(MockHttp::new(move |req| {
            if req.url.ends_with("/auth/v1/verify") {
                assert_eq!(req.body_json(), json!({ "type": "magiclink", "token_hash": "th" }));
                return HttpResponse::json(
                    200,
                    &json!({ "access_token": "a", "refresh_token": "r", "expires_in": 3600, "user": { "id": "u" } }),
                );
            }
            assert!(req.url.ends_with("/functions/v1/device-login"));
            assert!(req.header_value("Authorization").is_none());
            let body = req.body_json();
            match body["action"].as_str().unwrap() {
                "start" => {
                    assert_eq!(
                        (body["device_name"].as_str(), body["platform"].as_str()),
                        (Some("Mac"), Some("desktop"))
                    );
                    HttpResponse::json(
                        200,
                        &json!({ "code": CODE, "pair_code": "0420", "expires_at": "2026-12-02T10:05:00.000Z" }),
                    )
                }
                "poll" => {
                    assert_eq!(body["code"], CODE);
                    if p.fetch_add(1, Ordering::SeqCst) < 2 {
                        HttpResponse::json(200, &json!({ "status": "pending" }))
                    } else {
                        HttpResponse::json(
                            200,
                            &json!({ "status": "approved", "token_hash": "th", "email": "x@y.z" }),
                        )
                    }
                }
                other => panic!("unexpected {other}"),
            }
        }));
        let c = Client::with_project(http.clone(), "https://x.supabase.co", "pk");
        let start = c.qr_start("Mac", "desktop", 0).await.unwrap();
        assert_eq!(start.pair_code, "0420");
        assert_eq!(start.expires_at, time::parse_iso("2026-12-02T10:05:00Z").unwrap());
        let mut session = None;
        for _ in 0..5 {
            if let Some(s) = c.qr_step(&start.code, 0).await.unwrap() {
                session = Some(s);
                break;
            }
        }
        assert_eq!(session.unwrap().user_id, "u");
        assert_eq!(polls.load(Ordering::SeqCst), 3);
    }

    #[tokio::test]
    async fn expiry_and_approval() {
        let http = Arc::new(MockHttp::new(|req| {
            let body = req.body_json();
            match body["action"].as_str().unwrap() {
                "poll" => HttpResponse::json(200, &json!({ "status": "expired" })),
                "approve" if body["code"] == "used-used-used-used-used" => {
                    HttpResponse::json(409, &json!({ "error": "used" }))
                }
                "approve" => {
                    assert_eq!(req.header_value("Authorization"), Some("Bearer tok"));
                    HttpResponse::json(
                        200,
                        &json!({ "ok": true, "device_name": "Living room", "platform": "tv", "pair_code": "1234" }),
                    )
                }
                _ => unreachable!(),
            }
        }));
        let c = Client::with_project(http, "https://x.supabase.co", "pk");
        assert!(matches!(c.qr_step(CODE, 0).await, Err(AccountError::Expired(_))));
        let a = c.qr_approve(CODE, "tok").await.unwrap();
        assert_eq!((a.device_name.as_str(), a.pair_code.as_str()), ("Living room", "1234"));
        assert!(matches!(
            c.qr_approve("used-used-used-used-used", "tok").await,
            Err(AccountError::Invalid(_))
        ));
    }
}
