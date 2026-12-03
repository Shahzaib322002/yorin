//! Friends, recommendations and the activity feed (contract § Friends).

use serde::{Deserialize, Serialize};
use serde_json::{json, Value};

use crate::{time, AccountError, Client, Result};

#[derive(Debug, Clone, PartialEq, Serialize, Deserialize, specta::Type)]
#[serde(rename_all = "camelCase")]
pub struct Friend {
    pub user_id: String,
    pub display_name: String,
    pub avatar_url: Option<String>,
    /// `pending` or `accepted`.
    pub status: String,
    /// A request they sent (pending and incoming: Accept / Decline).
    pub incoming: bool,
    /// Unix ms.
    pub created_at: f64,
}

/// What `request_friend` answered.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize, specta::Type)]
#[serde(rename_all = "snake_case")]
pub enum FriendRequest {
    Requested,
    /// They had asked you: you're friends now.
    Accepted,
    NotFound,
    #[serde(rename = "self")]
    Myself,
}

/// A title as recommendations and the feed carry it.
#[derive(Debug, Clone, PartialEq, Default, Serialize, Deserialize, specta::Type)]
pub struct SharedItem {
    pub title: String,
    #[serde(default)]
    pub cover: Option<String>,
    #[serde(default)]
    pub item_key: String,
    #[serde(default)]
    pub external_ids: std::collections::BTreeMap<String, String>,
    /// The decimal source id.
    #[serde(default)]
    pub source_id: String,
    #[serde(default)]
    pub url: String,
}

#[derive(Debug, Clone, PartialEq, Serialize, Deserialize, specta::Type)]
#[serde(rename_all = "camelCase")]
pub struct Recommendation {
    pub id: String,
    pub sender: String,
    pub recipient: String,
    /// `manga`, `anime`, `movie` or `tv`.
    pub kind: String,
    pub item: SharedItem,
    pub note: String,
    pub seen: bool,
    pub created_at: f64,
}

#[derive(Debug, Clone, PartialEq, Serialize, Deserialize, specta::Type)]
#[serde(rename_all = "camelCase")]
pub struct Activity {
    pub id: String,
    pub user_id: String,
    /// `added`, `finished`, `started` or `rated`.
    pub kind: String,
    /// The item, with its `kind` (manga, anime, movie, tv) when the poster gave one.
    pub item: SharedItem,
    pub item_kind: Option<String>,
    pub created_at: f64,
}

pub const NOTE_MAX: usize = 280;

fn ms(v: &Value, k: &str) -> f64 {
    v.get(k).and_then(Value::as_str).and_then(time::parse_iso).unwrap_or(0) as f64
}

fn s(v: &Value, k: &str) -> String {
    v.get(k).and_then(Value::as_str).unwrap_or_default().to_string()
}

/// Reads an item leniently: other apps may send numbers for ids.
pub fn item_from(v: &Value) -> SharedItem {
    let text = |x: &Value| match x {
        Value::String(s) => Some(s.clone()),
        Value::Number(n) => Some(n.to_string()),
        _ => None,
    };
    SharedItem {
        title: s(v, "title"),
        cover: v
            .get("cover")
            .and_then(Value::as_str)
            .filter(|c| !c.is_empty())
            .map(str::to_string),
        item_key: s(v, "item_key"),
        external_ids: v
            .get("external_ids")
            .and_then(Value::as_object)
            .map(|o| o.iter().filter_map(|(k, x)| Some((k.clone(), text(x)?))).collect())
            .unwrap_or_default(),
        source_id: v.get("source_id").and_then(text).unwrap_or_default(),
        url: s(v, "url"),
    }
}

impl Client {
    pub async fn request_friend(&self, token: &str, code: &str) -> Result<FriendRequest> {
        let code: String = code
            .chars()
            .filter(|c| c.is_ascii_alphanumeric())
            .collect::<String>()
            .to_uppercase();
        if code.len() != 8 {
            return Err(AccountError::Invalid("A friend code is 8 letters and digits".into()));
        }
        let req = self
            .request("POST", "/rest/v1/rpc/request_friend")
            .json(&json!({ "p_code": code }));
        let v = self.send(req, Some(token)).await?;
        Ok(match v.as_str() {
            Some("requested") => FriendRequest::Requested,
            Some("accepted") => FriendRequest::Accepted,
            Some("self") => FriendRequest::Myself,
            _ => FriendRequest::NotFound,
        })
    }

    pub async fn friends(&self, token: &str) -> Result<Vec<Friend>> {
        let req = self.request("POST", "/rest/v1/rpc/friend_list").json(&json!({}));
        let v = self.send(req, Some(token)).await?;
        Ok(v.as_array()
            .into_iter()
            .flatten()
            .map(|f| Friend {
                user_id: s(f, "user_id"),
                display_name: s(f, "display_name"),
                avatar_url: f.get("avatar_url").and_then(Value::as_str).map(str::to_string),
                status: s(f, "status"),
                incoming: f.get("incoming").and_then(Value::as_bool).unwrap_or(false),
                created_at: ms(f, "created_at"),
            })
            .collect())
    }

    pub async fn accept_friend(&self, token: &str, user: &str) -> Result<()> {
        let req = self
            .request("POST", "/rest/v1/rpc/accept_friend")
            .json(&json!({ "p_user": user }));
        self.send(req, Some(token)).await.map(|_| ())
    }

    /// Removes a friend, or declines / withdraws a request.
    pub async fn remove_friend(&self, token: &str, me: &str, them: &str) -> Result<()> {
        let req = self.request(
            "DELETE",
            &format!(
                "/rest/v1/friendships?or=(and(requester.eq.{me},addressee.eq.{them}),and(requester.eq.{them},addressee.eq.{me}))"
            ),
        );
        self.send(req, Some(token)).await.map(|_| ())
    }

    pub async fn recommend(
        &self,
        token: &str,
        recipient: &str,
        kind: &str,
        item: &SharedItem,
        note: &str,
    ) -> Result<()> {
        let note: String = note.trim().chars().take(NOTE_MAX).collect();
        let req = self
            .request("POST", "/rest/v1/recommendations")
            .header("Prefer", "return=minimal")
            .json(&json!({ "recipient": recipient, "kind": kind, "item": item, "note": note }));
        self.send(req, Some(token)).await.map(|_| ())
    }

    pub async fn inbox(&self, token: &str, me: &str) -> Result<Vec<Recommendation>> {
        let req = self.request(
            "GET",
            &format!("/rest/v1/recommendations?recipient=eq.{me}&order=created_at.desc&limit=50"),
        );
        let v = self.send(req, Some(token)).await?;
        Ok(v.as_array()
            .into_iter()
            .flatten()
            .map(|r| Recommendation {
                id: s(r, "id"),
                sender: s(r, "sender"),
                recipient: s(r, "recipient"),
                kind: s(r, "kind"),
                item: item_from(r.get("item").unwrap_or(&Value::Null)),
                note: s(r, "note"),
                seen: r.get("seen").and_then(Value::as_bool).unwrap_or(false),
                created_at: ms(r, "created_at"),
            })
            .collect())
    }

    pub async fn mark_seen(&self, token: &str, id: &str) -> Result<()> {
        let req = self
            .request("PATCH", &format!("/rest/v1/recommendations?id=eq.{id}"))
            .header("Prefer", "return=minimal")
            .json(&json!({ "seen": true }));
        self.send(req, Some(token)).await.map(|_| ())
    }

    pub async fn feed(&self, token: &str) -> Result<Vec<Activity>> {
        let req = self.request("GET", "/rest/v1/activity?order=created_at.desc&limit=50");
        let v = self.send(req, Some(token)).await?;
        Ok(v.as_array()
            .into_iter()
            .flatten()
            .map(|a| {
                let item = a.get("item").unwrap_or(&Value::Null);
                Activity {
                    id: s(a, "id"),
                    user_id: s(a, "user_id"),
                    kind: s(a, "kind"),
                    item: item_from(item),
                    item_kind: item.get("kind").and_then(Value::as_str).map(str::to_string),
                    created_at: ms(a, "created_at"),
                }
            })
            .collect())
    }

    /// Posts to the feed. Only call it while `share_activity` is on (the server refuses otherwise).
    pub async fn post_activity(&self, token: &str, kind: &str, item_kind: &str, item: &SharedItem) -> Result<()> {
        let mut item = serde_json::to_value(item)?;
        item["kind"] = json!(item_kind);
        let req = self
            .request("POST", "/rest/v1/activity")
            .header("Prefer", "return=minimal")
            .json(&json!({ "kind": kind, "item": item }));
        self.send(req, Some(token)).await.map(|_| ())
    }
}

#[cfg(test)]
mod tests {
    use std::sync::Arc;

    use super::*;
    use crate::http::{HttpResponse, MockHttp};

    #[tokio::test]
    async fn friends_and_recommendations() {
        let http = Arc::new(MockHttp::new(|req| {
            let u = req.url.as_str();
            if u.ends_with("/rpc/request_friend") {
                return HttpResponse::json(
                    200,
                    &json!(if req.body_json()["p_code"] == "ABCD2345" {
                        "requested"
                    } else {
                        "not_found"
                    }),
                );
            }
            if u.ends_with("/rpc/friend_list") {
                return HttpResponse::json(
                    200,
                    &json!([{ "user_id": "u2", "display_name": "Bo", "avatar_url": null, "status": "pending", "incoming": true, "created_at": "2026-12-02T10:00:00+00:00" }]),
                );
            }
            if u.contains("/recommendations?recipient=eq.me") {
                return HttpResponse::json(
                    200,
                    &json!([{ "id": "r1", "sender": "u2", "recipient": "me", "kind": "anime", "note": "watch it", "seen": false,
                              "created_at": "2026-12-02T10:00:00+00:00",
                              "item": { "title": "Frieren", "item_key": "media:1:/f", "source_id": 1, "url": "/f", "external_ids": { "anilist": 154587 } } }]),
                );
            }
            HttpResponse::empty(204)
        }));
        let c = Client::with_project(http.clone(), "https://x.supabase.co", "pk");
        assert_eq!(
            c.request_friend("t", "abcd-2345").await.unwrap(),
            FriendRequest::Requested
        );
        assert_eq!(
            c.request_friend("t", "ZZZZ2222").await.unwrap(),
            FriendRequest::NotFound
        );
        assert!(c.request_friend("t", "abc").await.is_err());
        let f = c.friends("t").await.unwrap();
        assert!(f[0].incoming && f[0].status == "pending");
        c.remove_friend("t", "me", "u2").await.unwrap();
        let inbox = c.inbox("t", "me").await.unwrap();
        assert_eq!(inbox[0].item.source_id, "1");
        assert_eq!(inbox[0].item.external_ids["anilist"], "154587");
        c.mark_seen("t", "r1").await.unwrap();
        c.recommend("t", "u2", "anime", &inbox[0].item, " hi ").await.unwrap();
        c.post_activity("t", "added", "anime", &inbox[0].item).await.unwrap();

        let reqs = http.requests();
        let del = reqs.iter().find(|r| r.method == "DELETE").unwrap();
        assert!(del.url.ends_with(
            "/rest/v1/friendships?or=(and(requester.eq.me,addressee.eq.u2),and(requester.eq.u2,addressee.eq.me))"
        ));
        let rec = reqs
            .iter()
            .find(|r| r.method == "POST" && r.url.ends_with("/rest/v1/recommendations"))
            .unwrap();
        assert_eq!(rec.body_json()["note"], "hi");
        assert_eq!(rec.body_json()["item"]["item_key"], "media:1:/f");
        let act = reqs.iter().find(|r| r.url.ends_with("/rest/v1/activity")).unwrap();
        assert_eq!(act.body_json()["item"]["kind"], "anime");
        assert_eq!(act.body_json()["kind"], "added");
    }
}
