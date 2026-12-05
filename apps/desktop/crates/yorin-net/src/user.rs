//! The client for servers the user adds themselves (Jellyfin, Emby): they usually live on the home network, so it
//! skips the source guard. It only ever talks to the server the user typed in: a redirect is followed only when it
//! stays on the same origin, and it keeps no cookies.

use std::{sync::Arc, time::Duration};

use url::Url;

use crate::{map_reqwest, read_capped, NetError, Request, Response, DEFAULT_TIMEOUT, MAX_TIMEOUT};

pub struct UserNet {
    http: reqwest::Client,
}

/// `scheme://host:port` of a URL.
pub fn origin_of(url: &Url) -> String {
    url.origin().ascii_serialization()
}

impl UserNet {
    pub fn new() -> Result<Self, NetError> {
        crate::install_crypto_provider();
        let http = reqwest::Client::builder()
            .no_proxy()
            .connect_timeout(Duration::from_secs(10))
            .pool_idle_timeout(Duration::from_secs(60))
            .redirect(same_origin_redirects())
            .build()
            .map_err(|e| NetError::Network(e.to_string()))?;
        Ok(Self { http })
    }

    /// Sends `req` (http or https only), capped at 20 MB.
    pub async fn send(&self, req: Request) -> Result<Response, NetError> {
        let url = Url::parse(&req.url).map_err(|_| NetError::InvalidUrl(req.url.clone()))?;
        if url.scheme() != "http" && url.scheme() != "https" {
            return Err(NetError::InvalidUrl(req.url.clone()));
        }
        let method =
            reqwest::Method::from_bytes(req.method.as_bytes()).map_err(|_| NetError::InvalidUrl(req.method.clone()))?;
        let mut rb = self
            .http
            .request(method, url)
            .timeout(req.timeout.unwrap_or(DEFAULT_TIMEOUT).min(MAX_TIMEOUT));
        for (k, v) in &req.headers {
            rb = rb.header(k.as_str(), v.as_str());
        }
        if let Some(body) = req.body {
            rb = rb.body(body);
        }
        let mut resp = rb.send().await.map_err(map_reqwest)?;
        let status = resp.status().as_u16();
        let final_url = resp.url().to_string();
        let headers = resp
            .headers()
            .iter()
            .filter_map(|(k, v)| Some((k.as_str().to_ascii_lowercase(), v.to_str().ok()?.to_string())))
            .collect();
        let body = read_capped(&mut resp).await?;
        Ok(Response {
            status,
            url: final_url,
            headers,
            set_cookie: vec![],
            body,
        })
    }
}

/// Follows at most 5 redirects, each on the original origin.
pub(crate) fn same_origin_redirects() -> reqwest::redirect::Policy {
    reqwest::redirect::Policy::custom(|attempt| {
        let first = attempt.previous().first().map(origin_of);
        if attempt.previous().len() > 5 || first.as_deref() != Some(origin_of(attempt.url()).as_str()) {
            attempt.stop()
        } else {
            attempt.follow()
        }
    })
}

/// A shared [`UserNet`], built once.
pub fn shared() -> Option<Arc<UserNet>> {
    static NET: std::sync::OnceLock<Option<Arc<UserNet>>> = std::sync::OnceLock::new();
    NET.get_or_init(|| UserNet::new().ok().map(Arc::new)).clone()
}

static TRUSTED: std::sync::RwLock<Vec<String>> = std::sync::RwLock::new(Vec::new());

/// Remembers a server the user added (its origin), so its artwork loads through [`UserNet`].
pub fn trust_origin(origin: &str) {
    if let Ok(mut t) = TRUSTED.write() {
        if !t.iter().any(|o| o == origin) {
            t.push(origin.to_string());
        }
    }
}

pub fn forget_origin(origin: &str) {
    if let Ok(mut t) = TRUSTED.write() {
        t.retain(|o| o != origin);
    }
}

/// Is `url` on a server the user added?
pub fn is_trusted(url: &str) -> bool {
    let Ok(u) = Url::parse(url) else {
        return false;
    };
    let origin = origin_of(&u);
    TRUSTED.read().map(|t| t.contains(&origin)).unwrap_or(false)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn trusted_origins() {
        trust_origin("http://192.168.1.20:8096");
        assert!(is_trusted("http://192.168.1.20:8096/Items/x/Images/Primary?tag=1"));
        assert!(!is_trusted("http://192.168.1.20:8097/Items/x"));
        assert!(!is_trusted("https://192.168.1.20:8096/Items/x"));
        forget_origin("http://192.168.1.20:8096");
        assert!(!is_trusted("http://192.168.1.20:8096/Items/x"));
    }
}
