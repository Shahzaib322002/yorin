//! The closed beta (contract § Closed beta): only approved accounts sync or use friends. Others get HTTP 403 with
//! `details` `beta_waitlist` or `beta_blocked` ([`AccountError::Waitlist`], [`AccountError::Blocked`]) and can
//! redeem an invite code.

use serde::{Deserialize, Serialize};
use serde_json::json;

use crate::{AccountError, Client, Result};

/// Whether this account may sync.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize, specta::Type)]
#[serde(rename_all = "snake_case")]
pub enum BetaStatus {
    Approved,
    Waitlist,
    Blocked,
}

/// What `redeem_invite` answered.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize, specta::Type)]
#[serde(rename_all = "snake_case")]
pub enum Redeem {
    /// Approved now (or already was): sync.
    Approved,
    Invalid,
    Expired,
    UsedUp,
    Blocked,
}

impl Redeem {
    /// What to tell the user when the code didn't work.
    pub fn message(self) -> &'static str {
        match self {
            Redeem::Approved => "You're in",
            Redeem::Invalid => "That code doesn't exist. Check it and try again.",
            Redeem::Expired => "That code has expired.",
            Redeem::UsedUp => "That code has been used up.",
            Redeem::Blocked => "Sync isn't available for this account.",
        }
    }
}

/// The beta status an error stands for, if it is a beta refusal.
pub fn status_of(e: &AccountError) -> Option<BetaStatus> {
    match e {
        AccountError::Waitlist => Some(BetaStatus::Waitlist),
        AccountError::Blocked => Some(BetaStatus::Blocked),
        _ => None,
    }
}

/// An invite code as the server matches it: letters and digits, upper case.
pub fn clean_code(code: &str) -> String {
    code.chars()
        .filter(|c| c.is_ascii_alphanumeric())
        .collect::<String>()
        .to_uppercase()
}

impl Client {
    pub async fn beta_status(&self, token: &str) -> Result<BetaStatus> {
        let req = self.request("POST", "/rest/v1/rpc/beta_status").json(&json!({}));
        Ok(match self.send(req, Some(token)).await?.as_str() {
            Some("approved") => BetaStatus::Approved,
            Some("blocked") => BetaStatus::Blocked,
            _ => BetaStatus::Waitlist,
        })
    }

    pub async fn redeem_invite(&self, token: &str, code: &str) -> Result<Redeem> {
        let code = clean_code(code);
        if code.len() < 6 {
            return Err(AccountError::Invalid("Enter the invite code you were given".into()));
        }
        let req = self
            .request("POST", "/rest/v1/rpc/redeem_invite")
            .json(&json!({ "p_code": code }));
        Ok(match self.send(req, Some(token)).await?.as_str() {
            Some("approved") => Redeem::Approved,
            Some("expired") => Redeem::Expired,
            Some("used_up") => Redeem::UsedUp,
            Some("blocked") => Redeem::Blocked,
            _ => Redeem::Invalid,
        })
    }
}

#[cfg(test)]
mod tests {
    use std::sync::Arc;

    use super::*;
    use crate::http::{HttpResponse, MockHttp};

    #[tokio::test]
    async fn waitlist_errors_status_and_redeem() {
        let http = Arc::new(MockHttp::new(|req| {
            let u = req.url.as_str();
            if u.ends_with("/rpc/sync_pull") {
                return HttpResponse::json(
                    403,
                    &json!({ "code": "PT403", "message": "beta_waitlist: this account is on the Yorin beta waitlist",
                             "details": "beta_waitlist", "hint": "redeem_invite" }),
                );
            }
            if u.ends_with("/rpc/friend_list") {
                return HttpResponse::json(
                    403,
                    &json!({ "code": "PT403", "message": "beta_blocked: this account can't use Yorin sync", "details": "beta_blocked" }),
                );
            }
            if u.ends_with("/rpc/beta_status") {
                return HttpResponse::json(200, &json!("waitlist"));
            }
            if u.ends_with("/rpc/redeem_invite") {
                return HttpResponse::json(
                    200,
                    &json!(if req.body_json()["p_code"] == "ABCD2345" {
                        "approved"
                    } else {
                        "used_up"
                    }),
                );
            }
            HttpResponse::json(403, &json!({ "message": "permission denied" }))
        }));
        let c = Client::with_project(http.clone(), "https://x.supabase.co", "pk");
        let e = c.sync_pull("t", 0).await.unwrap_err();
        assert_eq!(e, AccountError::Waitlist);
        assert_eq!(status_of(&e), Some(BetaStatus::Waitlist));
        assert!(!e.is_transient());
        assert_eq!(c.friends("t").await.unwrap_err(), AccountError::Blocked);
        // Any other 403 stays an ordinary refusal.
        assert!(matches!(
            c.devices("t").await.unwrap_err(),
            AccountError::Api { status: 403, .. }
        ));
        assert_eq!(c.beta_status("t").await.unwrap(), BetaStatus::Waitlist);
        assert_eq!(c.redeem_invite("t", " abcd-2345 ").await.unwrap(), Redeem::Approved);
        assert_eq!(c.redeem_invite("t", "ZZZZ2222").await.unwrap(), Redeem::UsedUp);
        assert!(c.redeem_invite("t", "ab").await.is_err());
        let sent = http.requests();
        assert_eq!(
            sent.iter()
                .find(|r| r.url.ends_with("/rpc/redeem_invite"))
                .unwrap()
                .body_json()["p_code"],
            "ABCD2345"
        );
    }

    #[tokio::test]
    async fn quota_error_shows_the_server_message() {
        let http = Arc::new(MockHttp::new(|_| {
            HttpResponse::json(
                413,
                &json!({ "code": "PT413", "message": "quota_exceeded: this account has reached the sync limit of 100000 chapters and episodes", "details": "quota_exceeded" }),
            )
        }));
        let c = Client::with_project(http, "https://x.supabase.co", "pk");
        let e = c.sync_push("t", &[]).await.unwrap_err();
        assert!(
            e.to_string().starts_with("This account has reached the sync limit"),
            "{e}"
        );
        assert!(!e.is_transient());
    }
}
