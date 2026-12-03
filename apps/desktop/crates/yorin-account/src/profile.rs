//! Profile, devices and account deletion (contract § Profile and device, § Delete account).

use serde::{Deserialize, Serialize};
use serde_json::{json, Map, Value};

use crate::{time, AccountError, Client, Result};

#[derive(Debug, Clone, PartialEq, Serialize, Deserialize, specta::Type)]
#[serde(rename_all = "camelCase")]
pub struct Profile {
    pub user_id: String,
    pub display_name: String,
    pub avatar_url: Option<String>,
    /// 8 letters and digits friends type to add you.
    pub friend_code: String,
    /// Post "added" and "finished" to friends' feeds.
    pub share_activity: bool,
}

#[derive(Debug, Clone, PartialEq, Serialize, Deserialize, specta::Type)]
#[serde(rename_all = "camelCase")]
pub struct Device {
    pub id: String,
    pub name: String,
    /// `ios`, `android`, `tv` or `desktop`.
    pub platform: String,
    pub app_version: String,
    /// Unix ms.
    pub last_seen: f64,
}

/// This install, as `devices` stores it.
#[derive(Debug, Clone, PartialEq)]
pub struct ThisDevice {
    /// The stable install id (a UUID).
    pub id: String,
    pub name: String,
    pub app_version: String,
}

/// The longest display name the server takes.
pub const NAME_MAX: usize = 40;

/// A display name the server accepts: trimmed, 1–40 characters.
pub fn clean_name(name: &str) -> Result<String> {
    let name = name.trim();
    if name.is_empty() {
        return Err(AccountError::Invalid("Enter a name".into()));
    }
    Ok(name.chars().take(NAME_MAX).collect())
}

fn profile_from(v: &Value) -> Option<Profile> {
    let s = |k: &str| v.get(k).and_then(Value::as_str);
    Some(Profile {
        user_id: s("user_id")?.to_string(),
        display_name: s("display_name").unwrap_or_default().to_string(),
        avatar_url: s("avatar_url").filter(|a| !a.is_empty()).map(str::to_string),
        friend_code: s("friend_code").unwrap_or_default().to_string(),
        share_activity: v.get("share_activity").and_then(Value::as_bool).unwrap_or(false),
    })
}

impl Client {
    pub async fn profile(&self, token: &str, user_id: &str) -> Result<Profile> {
        let req = self.request(
            "GET",
            &format!(
                "/rest/v1/profiles?user_id=eq.{user_id}&select=user_id,display_name,avatar_url,friend_code,share_activity"
            ),
        );
        let v = self.send(req, Some(token)).await?;
        v.as_array()
            .and_then(|a| a.first())
            .and_then(profile_from)
            .ok_or_else(|| AccountError::Invalid("Your profile isn't ready yet. Try again in a moment.".into()))
    }

    /// Changes the name and/or `share_activity`.
    pub async fn update_profile(
        &self,
        token: &str,
        user_id: &str,
        display_name: Option<&str>,
        share_activity: Option<bool>,
    ) -> Result<()> {
        let mut body = Map::new();
        if let Some(n) = display_name {
            body.insert("display_name".into(), json!(clean_name(n)?));
        }
        if let Some(s) = share_activity {
            body.insert("share_activity".into(), json!(s));
        }
        if body.is_empty() {
            return Ok(());
        }
        let req = self
            .request("PATCH", &format!("/rest/v1/profiles?user_id=eq.{user_id}"))
            .header("Prefer", "return=minimal")
            .json(&Value::Object(body));
        self.send(req, Some(token)).await.map(|_| ())
    }

    /// Registers this install (an upsert on its id) and marks it seen now.
    pub async fn register_device(&self, token: &str, device: &ThisDevice, now: i64) -> Result<()> {
        let req = self
            .request("POST", "/rest/v1/devices")
            .header("Prefer", "resolution=merge-duplicates,return=minimal")
            .json(&json!({
                "id": device.id.to_lowercase(),
                "name": device.name,
                "platform": "desktop",
                "app_version": device.app_version,
                "last_seen": time::iso(now),
            }));
        self.send(req, Some(token)).await.map(|_| ())
    }

    pub async fn devices(&self, token: &str) -> Result<Vec<Device>> {
        let req = self.request(
            "GET",
            "/rest/v1/devices?select=id,name,platform,app_version,last_seen&order=last_seen.desc",
        );
        let v = self.send(req, Some(token)).await?;
        Ok(v.as_array()
            .into_iter()
            .flatten()
            .filter_map(|d| {
                let s = |k: &str| d.get(k).and_then(Value::as_str).unwrap_or_default().to_string();
                Some(Device {
                    id: d.get("id")?.as_str()?.to_string(),
                    name: s("name"),
                    platform: s("platform"),
                    app_version: s("app_version"),
                    last_seen: time::parse_iso(&s("last_seen")).unwrap_or(0) as f64,
                })
            })
            .collect())
    }

    /// Forgets a device in the list (its sessions stay until they expire or sign out).
    pub async fn remove_device(&self, token: &str, id: &str) -> Result<()> {
        let req = self.request("DELETE", &format!("/rest/v1/devices?id=eq.{}", id.to_lowercase()));
        self.send(req, Some(token)).await.map(|_| ())
    }

    /// After each successful sync: this device was seen now (`touch_device`).
    pub async fn touch_device(&self, token: &str, id: &str, app_version: &str) -> Result<()> {
        let req = self
            .request("POST", "/rest/v1/rpc/touch_device")
            .json(&json!({ "p_id": id.to_lowercase(), "p_app_version": app_version }));
        self.send(req, Some(token)).await.map(|_| ())
    }

    /// `GET /functions/v1/export-account`: everything the account holds, as JSON (pretty-printed for the file).
    pub async fn export_account(&self, token: &str) -> Result<String> {
        let v = self
            .send(self.request("GET", "/functions/v1/export-account"), Some(token))
            .await?;
        if v.is_null() {
            return Err(AccountError::Invalid("The export came back empty".into()));
        }
        Ok(serde_json::to_string_pretty(&v)?)
    }

    /// `POST /functions/v1/delete-account` with `{confirm:"DELETE"}`.
    pub async fn delete_account(&self, token: &str) -> Result<()> {
        let req = self
            .request("POST", "/functions/v1/delete-account")
            .json(&json!({ "confirm": "DELETE" }));
        self.send(req, Some(token)).await.map(|_| ())
    }
}

#[cfg(test)]
mod tests {
    use std::sync::Arc;

    use super::*;
    use crate::http::{HttpResponse, MockHttp};

    #[tokio::test]
    async fn profile_device_and_delete() {
        let http = Arc::new(MockHttp::new(|req| match (req.method.as_str(), req.url.as_str()) {
            ("GET", u) if u.contains("/rest/v1/profiles?user_id=eq.u1") => HttpResponse::json(
                200,
                &json!([{ "user_id": "u1", "display_name": "Ann", "avatar_url": null, "friend_code": "ABCD2345", "share_activity": false }]),
            ),
            ("GET", u) if u.contains("/rest/v1/devices") => HttpResponse::json(
                200,
                &json!([{ "id": "d1", "name": "Mac", "platform": "desktop", "app_version": "0.2.0", "last_seen": "2026-12-02T10:00:00+00:00" }]),
            ),
            _ => HttpResponse::empty(204),
        }));
        let c = Client::with_project(http.clone(), "https://x.supabase.co", "pk");
        let p = c.profile("t", "u1").await.unwrap();
        assert_eq!((p.display_name.as_str(), p.friend_code.as_str()), ("Ann", "ABCD2345"));
        c.update_profile("t", "u1", Some("  Ann B  "), Some(true))
            .await
            .unwrap();
        let dev = ThisDevice {
            id: "ABCDEF00-0000-4000-8000-000000000000".into(),
            name: "Mac".into(),
            app_version: "0.2.0".into(),
        };
        c.register_device("t", &dev, 0).await.unwrap();
        assert_eq!(c.devices("t").await.unwrap()[0].platform, "desktop");
        c.delete_account("t").await.unwrap();
        c.touch_device("t", &dev.id, "0.2.0").await.unwrap();

        let reqs = http.requests();
        assert_eq!(
            reqs[5].body_json(),
            json!({ "p_id": "abcdef00-0000-4000-8000-000000000000", "p_app_version": "0.2.0" })
        );
        assert!(reqs[5].url.ends_with("/rest/v1/rpc/touch_device"));
        assert_eq!(reqs[1].method, "PATCH");
        assert_eq!(
            reqs[1].body_json(),
            json!({ "display_name": "Ann B", "share_activity": true })
        );
        assert_eq!(
            reqs[2].header_value("Prefer"),
            Some("resolution=merge-duplicates,return=minimal")
        );
        assert_eq!(reqs[2].body_json()["id"], "abcdef00-0000-4000-8000-000000000000");
        assert_eq!(reqs[2].body_json()["last_seen"], "1970-01-01T00:00:00.000Z");
        assert_eq!(reqs[4].body_json(), json!({ "confirm": "DELETE" }));
        assert_eq!(reqs[4].header_value("Authorization"), Some("Bearer t"));
        assert!(clean_name("   ").is_err());
        assert_eq!(clean_name(&"x".repeat(60)).unwrap().len(), 40);
    }
}
