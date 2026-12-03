//! Opt-in torrent streaming for Yorin desktop, on librqbit (rqbit, Apache-2.0).
//!
//! Only streams that Stremio add-ons already return are played (`infoHash` + `fileIdx` + `sources`); there is no
//! torrent search and nothing is ever downloaded automatically.
//!
//! - [`magnet`]: magnet links from an add-on's fields plus public trackers.
//! - [`select`]: which file to play (`fileIdx`, the add-on's file name, the episode in a season pack, the largest
//!   video).
//! - [`vpn`]: the best-effort "VPN connected" check behind "Only when a VPN is connected".
//! - [`cache`]: the per-torrent cache folders, the size cap and cleanup.
//! - [`engine`]: the session (no listening port, upload off or capped, one file selected, delete on close).

pub mod cache;
pub mod engine;
pub mod magnet;
pub mod select;
pub mod vpn;

pub use engine::{Engine, EngineConfig, Phase, Status, TorrentStream};
pub use magnet::TorrentSpec;
