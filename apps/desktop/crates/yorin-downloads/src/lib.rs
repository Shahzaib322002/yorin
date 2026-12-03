//! Yorin downloads (plan §2.9, iOS `MediaDownloadEngine` / `DownloadManager`).
//!
//! - [`fetch`]: the transport the engine runs on ([`Fetch`]): the app implements it over the guarded `yorin-net`
//!   client with the stream's headers, tests over an in-memory map.
//! - [`hls`]: media playlists, the download plan (one video variant at the chosen quality plus the audio and
//!   subtitle renditions it refers to) and the local playlists with relative names, as iOS lays them out
//!   (`index.m3u8`, `v/index.m3u8`, `a0/…`, `s0/…`, segments `<n>.<ext>`). Clear AES-128 keys are saved next to
//!   the segments; SAMPLE-AES, other key formats and live playlists are refused. No remux: mpv and hls.js play the
//!   local HLS folder (through the loopback proxy's `/f/` route), so there is no ffmpeg sidecar and nothing to keep
//!   LGPL-clean.
//! - [`files`]: resumable single files (`Range`, a `.part` file kept across restarts) and the parallel file list
//!   runner HLS uses (each file written to `.part`, then renamed, so a killed app resumes where it stopped).
//! - [`cbz`]: chapters as Mihon-compatible CBZ with `ComicInfo.xml`, pages staged in a `.tmp` folder first.
//! - [`layout`]: Mihon's folder names (`<source>/<title>/<scanlator>_<chapter>.cbz`) and the media folders.
//! - [`queue`]: which items start next (downloads at once, per source, pause all), unit tested like iOS
//!   `MediaDownloadQueue`.
//! - [`storage`]: folder sizes and cleanup.
//! - [`auto`]: automatic downloads (new chapters per category, the rolling episode window).

pub mod auto;
pub mod cbz;
pub mod fetch;
pub mod files;
pub mod hls;
pub mod layout;
pub mod queue;
pub mod storage;

pub use fetch::{Body, BoxFuture, Cancel, DlError, Fetch, Fetched, Progress};
