//! Shared folders for Yorin desktop: WebDAV shares from a NAS or a PC (`docs/MEDIA_SERVERS.md`, Part 2). Checked
//! against `contracts/fixtures/webdav` (`expected.json` is the answer key iOS and Android test against too).
//!
//! - [`share`]: share URLs, the synthetic source id, Basic auth, file URLs.
//! - [`listing`]: the folder rules every platform shares: which files show (folders and videos), subtitles with the
//!   same base name, natural sort, search, and a title from a file name.
//! - [`propfind`]: the `PROPFIND` request and the `multistatus` answer.
//! - [`client`]: the async client over an abstract [`client::Http`].
//!
//! The password is a secret: it only ever travels in the `Authorization` header, never in a URL, and nothing here
//! logs it.

pub mod client;
pub mod listing;
pub mod propfind;
pub mod share;

pub use client::{BoxFuture, Http, ShareError, WebDavClient};
pub use listing::{file_title, Entry, Subtitle};
pub use share::{basic_auth, file_url, normalize_share_url, share_name, source_id};
