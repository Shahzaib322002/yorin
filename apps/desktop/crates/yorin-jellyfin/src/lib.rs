//! Personal media servers for Yorin desktop: Jellyfin, and Emby, which speaks nearly the same API
//! (`docs/MEDIA_SERVERS.md`). Checked against `contracts/fixtures/jellyfin` (`expected.json` is the answer key iOS
//! and Android test against too).
//!
//! - [`server`]: server URL normalisation, the server kind, the synthetic source id.
//! - [`auth`]: the `MediaBrowser` auth header (Jellyfin) / `X-Emby-*` headers (Emby).
//! - [`paths`]: every request path.
//! - [`models`]: parsing and mapping (cards, details, episodes, streams), ticks, the watch-state merge and the
//!   playback report bodies.
//! - [`client`]: the async client over an abstract [`client::Http`].
//!
//! The access token is a secret: it only ever travels in a request header, never in a URL, and nothing here logs it.

pub mod auth;
pub mod client;
pub mod models;
pub mod paths;
pub mod server;

pub use auth::{ClientInfo, ServerKind};
pub use client::{BoxFuture, Http, JellyfinClient, JellyfinError, Method};
pub use models::{Card, Details, Episode, ItemCounts, Kind, Library, PlaybackInfo, ReportInput, Stream};
pub use server::{normalize_server_url, source_id, ServerInfo};
