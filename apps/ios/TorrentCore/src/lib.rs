//! Yorin for iOS: torrent streaming behind a C API (`include/YorinTorrentFFI/yorin_torrent.h`).
//!
//! The engine is `yorin-torrent`, shared with the desktop app: the session never listens (no port, no UPnP, no LSD),
//! upload is off unless a small cap is chosen, only the chosen file downloads, and closing a stream removes the
//! torrent and its data. Swift decides *whether* a torrent may start (the setting and the VPN rule); this library
//! only runs what it is asked to.
//!
//! Every function blocks and must be called off the main thread, never from inside the library's own runtime.

pub mod server;
pub mod service;

use std::{
    ffi::{c_char, CStr},
    path::PathBuf,
};

use service::{service, Settings};
use yorin_torrent::{Phase, TorrentSpec};

/// `yorin_torrent_status` output. `phase`: 0 finding peers, 1 streaming, 2 complete, 3 paused, 4 failed.
#[repr(C)]
#[derive(Debug, Default, Clone, Copy)]
pub struct YorinTorrentStatus {
    pub phase: i32,
    pub peers: u32,
    pub seeders: u32,
    pub down_bps: u64,
    pub up_bps: u64,
    /// Bytes of the chosen file on disk, and its length (0 until resolved).
    pub have: u64,
    pub len: u64,
    pub uploaded: u64,
}

unsafe fn text(p: *const c_char) -> Option<String> {
    if p.is_null() {
        return None;
    }
    let s = CStr::from_ptr(p).to_string_lossy().trim().to_string();
    (!s.is_empty()).then_some(s)
}

/// Writes `s` NUL-terminated into `out` (cut to fit).
unsafe fn write_out(out: *mut c_char, cap: usize, s: &str) {
    if out.is_null() || cap == 0 {
        return;
    }
    let bytes = s.as_bytes();
    let mut n = bytes.len().min(cap - 1);
    while n > 0 && !s.is_char_boundary(n) {
        n -= 1;
    }
    std::ptr::copy_nonoverlapping(bytes.as_ptr(), out as *mut u8, n);
    *out.add(n) = 0;
}

/// The spec from the add-on's fields: `sources` newline-separated (`tracker:<url>`, bare tracker URLs; others are
/// ignored), `file_idx` < 0 for none, `season`/`episode` 0 for none.
pub fn spec(
    info_hash: &str,
    file_idx: i64,
    sources: &str,
    filename: Option<String>,
    season: u32,
    episode: u32,
    name: Option<String>,
) -> Option<TorrentSpec> {
    let sources: Vec<String> = sources
        .lines()
        .map(str::trim)
        .filter(|l| !l.is_empty())
        .map(String::from)
        .collect();
    let mut spec = TorrentSpec::new(info_hash, (file_idx >= 0).then_some(file_idx), &sources)?;
    spec.filename = filename;
    spec.episode = (episode > 0).then_some((season, episode));
    spec.name = name;
    Some(spec)
}

/// Sets the cache folder and empties it (call at launch). Nothing starts.
///
/// # Safety
/// `cache_dir` is a NUL-terminated UTF-8 path.
#[no_mangle]
pub unsafe extern "C" fn yorin_torrent_init(cache_dir: *const c_char) {
    if let Some(dir) = text(cache_dir) {
        service().init(PathBuf::from(dir));
    }
}

/// Upload cap in KB/s (0: no upload) and cache cap in GB, for the next engine start.
#[no_mangle]
pub extern "C" fn yorin_torrent_configure(upload_kbps: u32, cache_gb: u32) {
    service().configure(Settings { upload_kbps, cache_gb });
}

/// Starts a torrent. Returns its id (> 0) and writes the loopback URL into `out`; on failure returns 0 and writes
/// the reason.
///
/// # Safety
/// Strings are NUL-terminated UTF-8 (`sources`, `filename` and `name` may be NULL); `out` holds `out_len` bytes.
#[no_mangle]
#[allow(clippy::too_many_arguments)]
pub unsafe extern "C" fn yorin_torrent_open(
    info_hash: *const c_char,
    file_idx: i64,
    sources: *const c_char,
    filename: *const c_char,
    season: u32,
    episode: u32,
    name: *const c_char,
    out: *mut c_char,
    out_len: usize,
) -> u64 {
    let filename = text(filename);
    let Some(spec) = text(info_hash).and_then(|h| {
        spec(
            &h,
            file_idx,
            &text(sources).unwrap_or_default(),
            filename.clone(),
            season,
            episode,
            text(name),
        )
    }) else {
        write_out(out, out_len, "This torrent stream has no valid info hash");
        return 0;
    };
    let url_name = filename
        .as_deref()
        .map(|f| f.rsplit(['/', '\\']).next().unwrap_or(f))
        .unwrap_or("stream");
    match service().open(spec, url_name) {
        Ok((id, url)) => {
            write_out(out, out_len, &url);
            id
        }
        Err(e) => {
            write_out(out, out_len, &e);
            0
        }
    }
}

/// Ends a stream: the torrent and its data are removed.
#[no_mangle]
pub extern "C" fn yorin_torrent_close(id: u64) {
    service().close(id);
}

/// Ends every stream (the player closed). The engine stops a minute later unless another stream opens.
#[no_mangle]
pub extern "C" fn yorin_torrent_close_all() {
    service().close_all();
}

/// Stops everything now and empties the cache (torrent streaming turned off).
#[no_mangle]
pub extern "C" fn yorin_torrent_stop() {
    service().stop();
}

/// A stream's status; false when it isn't open. `error` (may be NULL) gets the failure reason, or "".
///
/// # Safety
/// `out` points to a `YorinTorrentStatus`; `error` holds `error_len` bytes.
#[no_mangle]
pub unsafe extern "C" fn yorin_torrent_status(
    id: u64,
    out: *mut YorinTorrentStatus,
    error: *mut c_char,
    error_len: usize,
) -> bool {
    let Some(s) = service().status(id) else {
        return false;
    };
    if !out.is_null() {
        *out = YorinTorrentStatus {
            phase: match s.phase {
                Phase::FindingPeers => 0,
                Phase::Streaming => 1,
                Phase::Complete => 2,
                Phase::Paused => 3,
                Phase::Failed => 4,
            },
            peers: s.peers,
            seeders: s.seeders,
            down_bps: s.down_bps,
            up_bps: s.up_bps,
            have: s.have,
            len: s.len,
            uploaded: s.uploaded,
        };
    }
    write_out(error, error_len, s.error.as_deref().unwrap_or(""));
    true
}

/// Pauses every torrent (the VPN went away).
#[no_mangle]
pub extern "C" fn yorin_torrent_pause_all() {
    service().pause_all();
}

/// Resumes the open streams' torrents (the VPN is back).
#[no_mangle]
pub extern "C" fn yorin_torrent_resume_all() {
    service().resume_all();
}

/// Streams open now.
#[no_mangle]
pub extern "C" fn yorin_torrent_active() -> u32 {
    service().active() as u32
}

/// Bytes in the torrent cache.
#[no_mangle]
pub extern "C" fn yorin_torrent_cache_bytes() -> u64 {
    service().cache_bytes()
}

/// Deletes the cache (everything but what is playing); returns the bytes freed.
#[no_mangle]
pub extern "C" fn yorin_torrent_clear_cache() -> u64 {
    service().clear_cache()
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::ffi::CString;

    const HASH: &str = "08ada5a7a6183aae1e09d831df6748d566095a10";

    #[test]
    fn specs_from_addon_fields() {
        let s = spec(
            &HASH.to_uppercase(),
            3,
            "tracker:udp://t.example:1/announce\n\ndht:x\n",
            Some("Show.S01E02.mkv".into()),
            1,
            2,
            Some("Show".into()),
        )
        .unwrap();
        assert_eq!(s.info_hash, HASH);
        assert_eq!(s.file_idx, Some(3));
        assert_eq!(s.trackers[0], "udp://t.example:1/announce");
        assert_eq!(s.episode, Some((1, 2)));
        let s = spec(HASH, -1, "", None, 0, 0, None).unwrap();
        assert_eq!(s.file_idx, None);
        assert_eq!(s.episode, None);
        assert!(spec("nope", 0, "", None, 0, 0, None).is_none());
    }

    #[test]
    fn out_buffers_are_cut_and_terminated() {
        let mut buf = [1 as c_char; 6];
        unsafe { write_out(buf.as_mut_ptr(), buf.len(), "héllo world") };
        let s = unsafe { CStr::from_ptr(buf.as_ptr()) }.to_str().unwrap();
        assert_eq!(s, "héll");
        let bad = CString::new("nope").unwrap();
        let mut out = [0 as c_char; 128];
        let id = unsafe {
            yorin_torrent_open(
                bad.as_ptr(),
                -1,
                std::ptr::null(),
                std::ptr::null(),
                0,
                0,
                std::ptr::null(),
                out.as_mut_ptr(),
                out.len(),
            )
        };
        assert_eq!(id, 0);
        let msg = unsafe { CStr::from_ptr(out.as_ptr()) }.to_str().unwrap();
        assert!(msg.contains("info hash"));
        assert!(!unsafe { yorin_torrent_status(99, std::ptr::null_mut(), std::ptr::null_mut(), 0) });
    }
}
