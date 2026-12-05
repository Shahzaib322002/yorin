//! `yorin://` (Windows: `http://yorin.localhost/`): covers, reader pages and extension icons, fetched by Rust with
//! the source's headers and cookies and cached on disk, so the webview never needs CORS, source headers or
//! network access of its own (plan §2.11). Big payloads never go through IPC.
//!
//! - `cover/<mangaId>?v=…`: the manga's thumbnail (Local: the first page of its oldest chapter).
//! - `page/<chapterId>/<index>`: a page of a chapter opened with `reader_open`.
//! - `icon?u=<url>`: an extension icon from a known repo.
//! - `suwayomi/<serverId>?u=<url>`: a source or extension icon on a Suwayomi server (with its auth header).

use std::{path::PathBuf, sync::Arc};

use tauri::http::{header, Response, StatusCode};
use yorin_db::manga as db;
use yorin_js::models::Page;
use yorin_net::{FetchKind, Request};

use super::{sha256_hex, MangaState, LOCAL_SOURCE_ID};
use crate::commands::AppError;

type Bytes = Vec<u8>;

fn sniff(bytes: &[u8]) -> &'static str {
    match bytes {
        [0xFF, 0xD8, ..] => "image/jpeg",
        [0x89, b'P', b'N', b'G', ..] => "image/png",
        [b'G', b'I', b'F', ..] => "image/gif",
        [b'R', b'I', b'F', b'F', _, _, _, _, b'W', b'E', b'B', b'P', ..] => "image/webp",
        [_, _, _, _, b'f', b't', b'y', b'p', b'a', b'v', b'i', b'f', ..] => "image/avif",
        _ if bytes.starts_with(b"<svg") || bytes.starts_with(b"<?xml") => "image/svg+xml",
        _ => "application/octet-stream",
    }
}

fn respond(result: Result<Bytes, AppError>) -> Response<Bytes> {
    match result {
        Ok(body) => Response::builder()
            .status(StatusCode::OK)
            .header(header::CONTENT_TYPE, sniff(&body))
            .header(header::CACHE_CONTROL, "max-age=31536000, immutable")
            .header(header::ACCESS_CONTROL_ALLOW_ORIGIN, "*")
            .body(body)
            .unwrap_or_default(),
        Err(e) => Response::builder()
            .status(match e {
                AppError::NotFound(_) => StatusCode::NOT_FOUND,
                _ => StatusCode::BAD_GATEWAY,
            })
            .header(header::CONTENT_TYPE, "text/plain")
            .body(e.to_string().into_bytes())
            .unwrap_or_default(),
    }
}

pub async fn handle(state: Arc<MangaState>, path: String, query: String) -> Response<Bytes> {
    let parts: Vec<&str> = path.trim_start_matches('/').split('/').collect();
    let result = match parts.as_slice() {
        ["cover", id] => cover(&state, id.parse().unwrap_or(-1)).await,
        ["page", chapter, index] => page(&state, chapter.parse().unwrap_or(-1), index.parse().unwrap_or(-1)).await,
        ["icon"] => icon(&state, &query).await,
        ["suwayomi", server] => suwayomi_icon(&state, server.parse().unwrap_or(-1), &query).await,
        ["img"] => image(&state, &query).await,
        _ => Err(AppError::NotFound(path.clone())),
    };
    respond(result)
}

fn cache_path(state: &MangaState, kind: &str, key: &str) -> PathBuf {
    let h = sha256_hex(key.as_bytes());
    state.cache_dir.join(kind).join(&h[..2]).join(h)
}

async fn cached(state: &MangaState, kind: &str, key: &str) -> Option<Bytes> {
    tokio::fs::read(cache_path(state, kind, key)).await.ok()
}

async fn store(state: &MangaState, kind: &str, key: &str, bytes: &[u8]) {
    let path = cache_path(state, kind, key);
    if let Some(dir) = path.parent() {
        let _ = tokio::fs::create_dir_all(dir).await;
    }
    let _ = tokio::fs::write(path, bytes).await;
}

async fn fetch_image(
    state: &MangaState,
    url: &str,
    headers: Vec<(String, String)>,
    site: Option<String>,
) -> Result<Bytes, AppError> {
    let resp = state
        .net
        .send(Request {
            headers,
            fetch: Some(FetchKind::Image),
            site,
            ensure_success: true,
            ..Request::get(url)
        })
        .await?;
    let body = resp.body.to_vec();
    // A hotlink or challenge page answered with 200 is not an image: fail (so the webview shows its placeholder)
    // instead of caching HTML as a cover forever.
    if !looks_like_image(&body) {
        return Err(AppError::NotFound(format!("not an image: {url}")));
    }
    Ok(body)
}

async fn fetch_user_image(url: &str) -> Result<Bytes, AppError> {
    let net = yorin_net::user::shared().ok_or_else(|| AppError::NotFound("img".into()))?;
    let resp = net.send(Request::get(url)).await?;
    if !(200..300).contains(&resp.status) || !looks_like_image(&resp.body) {
        return Err(AppError::NotFound("not an image".into()));
    }
    Ok(resp.body.to_vec())
}

fn looks_like_image(body: &[u8]) -> bool {
    if body.is_empty() {
        return false;
    }
    if sniff(body) != "application/octet-stream" {
        return true;
    }
    let head = String::from_utf8_lossy(&body[..body.len().min(256)])
        .trim_start()
        .to_ascii_lowercase();
    !(head.starts_with("<!doctype") || head.starts_with("<html") || head.starts_with("<head") || head.starts_with('{'))
}

async fn cover(state: &MangaState, id: i64) -> Result<Bytes, AppError> {
    let manga = db::manga(&state.conn(), id)?.ok_or_else(|| AppError::NotFound(format!("manga {id}")))?;
    let thumb = manga
        .thumbnail_url
        .clone()
        .ok_or_else(|| AppError::NotFound("no cover".into()))?;
    let source: i64 = manga.source_id.parse().unwrap_or(-1);
    if source == LOCAL_SOURCE_ID {
        return state
            .local_cover(&manga.url)
            .ok_or_else(|| AppError::NotFound("no local cover".into()));
    }
    if let Some(hit) = cached(state, "covers", &thumb).await {
        return Ok(hit);
    }
    if state.suwayomi.is_source(source) {
        let bytes = super::suwayomi::source_image(state, source, &thumb).await?;
        if !looks_like_image(&bytes) {
            return Err(AppError::NotFound("not an image".into()));
        }
        store(state, "covers", &thumb, &bytes).await;
        return Ok(bytes);
    }
    let base = state
        .source(source)
        .ok()
        .map(|(e, i)| e.ext.sources[i].info.base_url.clone())
        .or_else(|| state.aidoku.get(source).map(|s| s.base_url.clone()));
    let mut headers = vec![];
    if let Some(b) = &base {
        headers.push(("Referer".to_string(), format!("{}/", b.trim_end_matches('/'))));
    }
    let bytes = fetch_image(state, &thumb, headers, base).await?;
    store(state, "covers", &thumb, &bytes).await;
    Ok(bytes)
}

async fn page(state: &MangaState, chapter_id: i64, index: i64) -> Result<Bytes, AppError> {
    let page: Page = state
        .pages
        .lock()
        .unwrap_or_else(|e| e.into_inner())
        .get(&chapter_id)
        .and_then(|p| p.get(index as usize).cloned())
        .ok_or_else(|| AppError::NotFound("open the chapter first".into()))?;
    if let Some(local) = page.url.strip_prefix("local:") {
        let path = local.to_string();
        return tokio::task::spawn_blocking(move || MangaState::read_local_page(&path))
            .await
            .map_err(|e| AppError::Io(e.to_string()))?;
    }
    let key = format!(
        "{chapter_id}/{index}/{}/{}",
        page.url,
        page.image_url.clone().unwrap_or_default()
    );
    if let Some(hit) = cached(state, "pages", &key).await {
        return Ok(hit);
    }
    let chapter = db::chapter(&state.conn(), chapter_id)?.ok_or_else(|| AppError::NotFound("chapter".into()))?;
    let manga = db::manga(&state.conn(), chapter.manga_id as i64)?.ok_or_else(|| AppError::NotFound("manga".into()))?;
    let bytes = source_page(state, manga.source_id.parse().unwrap_or(-1), page).await?;
    store(state, "pages", &key, &bytes).await;
    Ok(bytes)
}

/// A page image through its source (image URL, image request headers), for the reader and for downloads.
pub async fn source_page(state: &MangaState, source_id: i64, mut page: Page) -> Result<Bytes, AppError> {
    if state.suwayomi.is_source(source_id) {
        let url = page.image_url.unwrap_or(page.url);
        let bytes = super::suwayomi::source_image(state, source_id, &url).await?;
        if !looks_like_image(&bytes) {
            return Err(AppError::NotFound(format!("not an image: {url}")));
        }
        return Ok(bytes);
    }
    if state.aidoku.is_source(source_id) {
        let bytes = super::aidoku::page_image(state, source_id, &page).await?;
        if !looks_like_image(&bytes) {
            return Err(AppError::NotFound("not an image".into()));
        }
        return Ok(bytes);
    }
    let (ext, idx) = state.source(source_id)?;
    if page.image_url.as_deref().unwrap_or_default().is_empty() {
        page.image_url = Some(ext.ext.image_url(idx, &page).await?);
    }
    let request = ext.ext.image_request(idx, &page).await?;
    let site = Some(ext.ext.sources[idx].info.base_url.clone());
    fetch_image(state, &request.url, request.headers.into_iter().collect(), site).await
}

async fn icon(state: &MangaState, query: &str) -> Result<Bytes, AppError> {
    let url = url::form_urlencoded::parse(query.as_bytes())
        .find(|(k, _)| k == "u")
        .map(|(_, v)| v.into_owned())
        .ok_or_else(|| AppError::NotFound("icon".into()))?;
    let known = db::repos(&state.conn())?
        .iter()
        .any(|r| url.starts_with(&super::repo_base(&r.url)));
    if !known {
        return Err(AppError::NotFound("not a repo icon".into()));
    }
    if let Some(hit) = cached(state, "icons", &url).await {
        return Ok(hit);
    }
    let bytes = fetch_image(state, &url, vec![], None).await?;
    store(state, "icons", &url, &bytes).await;
    Ok(bytes)
}

/// An icon on a Suwayomi server the user added (the auth header goes to that server only).
async fn suwayomi_icon(state: &MangaState, server_id: i64, query: &str) -> Result<Bytes, AppError> {
    let url = url::form_urlencoded::parse(query.as_bytes())
        .find(|(k, _)| k == "u")
        .map(|(_, v)| v.into_owned())
        .ok_or_else(|| AppError::NotFound("icon".into()))?;
    let server = state
        .suwayomi
        .server(server_id)
        .ok_or_else(|| AppError::NotFound("server".into()))?;
    if let Some(hit) = cached(state, "icons", &url).await {
        return Ok(hit);
    }
    let bytes = super::suwayomi::fetch_image(state, &server, &url).await?;
    if !looks_like_image(&bytes) {
        return Err(AppError::NotFound("not an image".into()));
    }
    store(state, "icons", &url, &bytes).await;
    Ok(bytes)
}

/// A remote image for media pages (posters, backdrops, stills), fetched through the guarded client and cached.
async fn image(state: &MangaState, query: &str) -> Result<Bytes, AppError> {
    let url = url::form_urlencoded::parse(query.as_bytes())
        .find(|(k, _)| k == "u")
        .map(|(_, v)| v.into_owned())
        .filter(|u| u.starts_with("https://") || u.starts_with("http://"))
        .ok_or_else(|| AppError::NotFound("img".into()))?;
    if let Some(hit) = cached(state, "media-img", &url).await {
        return Ok(hit);
    }
    // Artwork from a server the user added (Jellyfin on the home network) skips the source guard.
    let bytes = if yorin_net::user::is_trusted(&url) {
        fetch_user_image(&url).await?
    } else {
        fetch_image(state, &url, vec![], None).await?
    };
    store(state, "media-img", &url, &bytes).await;
    Ok(bytes)
}

/// `yorin://img?u=…` for a remote image (`None` stays `None`; data: and yorin: URLs pass through).
pub fn img_url(remote: Option<&str>) -> Option<String> {
    let u = remote.filter(|u| !u.is_empty())?;
    if !(u.starts_with("http://") || u.starts_with("https://")) {
        return Some(u.to_string());
    }
    Some(format!(
        "{}img?u={}",
        MangaState::asset_base(),
        url::form_urlencoded::byte_serialize(u.as_bytes()).collect::<String>()
    ))
}

pub fn icon_url(remote: Option<&str>) -> Option<String> {
    remote.map(|u| {
        format!(
            "{}icon?u={}",
            MangaState::asset_base(),
            url::form_urlencoded::byte_serialize(u.as_bytes()).collect::<String>()
        )
    })
}

#[cfg(test)]
mod tests {
    use super::looks_like_image;

    #[test]
    fn html_and_empty_bodies_are_not_images() {
        assert!(looks_like_image(&[0xFF, 0xD8, 0xFF, 0xE0]));
        assert!(looks_like_image(b"\x89PNG\r\n"));
        assert!(!looks_like_image(b""));
        assert!(!looks_like_image(
            b"  <!DOCTYPE html><html>Hotlinking is not allowed</html>"
        ));
        assert!(!looks_like_image(b"{\"error\":\"not found\"}"));
    }
}
