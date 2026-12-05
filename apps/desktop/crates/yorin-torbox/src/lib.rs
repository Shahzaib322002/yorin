//! TorBox, a debrid service, for Yorin desktop (`docs/TORBOX.md`): the add-ons' torrent streams that TorBox has
//! cached play as HTTPS streams. Checked against `contracts/fixtures/torbox` (`expected.json` is the answer key iOS
//! and Android test against too).
//!
//! - [`api`]: request URLs and bodies, parsing of every answer, the error kinds, the plan names.
//! - [`pick`]: which file of a cached torrent plays.
//! - [`client`]: the async client over an abstract [`client::Http`], with the session's torrent cache.
//!
//! The API key is a secret: it travels in the `Authorization` header, except for `requestdl`, which TorBox only
//! accepts as `token=` in the query. That URL is built here, sent, and dropped; nothing here logs a URL or the key,
//! and transport errors are reported without the URL.

pub mod api;
pub mod client;
pub mod pick;

pub use api::{Account, TbFile, TbTorrent, TorBoxError};
pub use client::{BoxFuture, Http, HttpRequest, Method, TorBoxClient};
pub use pick::pick_file;
