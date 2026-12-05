//! Stremio add-ons for Yorin desktop (plan §2.1 `yorin-stremio`, `docs/media-stremio.md`), a port of the rules in
//! iOS `MediaCore/Stremio` and Android's `mihon.feature.media.stremio`, checked against `contracts/fixtures/stremio`:
//!
//! - [`manifest`]: `manifest.json` parsing and "which add-on answers" ([`manifest::Manifest::answers`]).
//! - [`routes`]: resource URLs, the configure page, install-link normalisation.
//! - [`addons`]: installed add-ons ([`addons::AddonRef`]), selection in position order, configured-URL secrets and
//!   their `stremio-secret://` placeholders.
//! - [`models`]: catalog / meta / stream / subtitle responses.
//! - [`streams`]: what streams become (playable, trailers, external links, torrents), merging, subtitles.
//! - [`library`]: library mapping (source id, `type/id` urls, episodes, external ids, web links).
//! - [`bridge`]: anime → Stremio ids (`kitsu:`, `mal:`, `tt…:S:E`) for an entry episode.
//! - [`anime`]: AniList/MAL → Kitsu (Kitsu mappings) and IMDb (ani.zip), anime-capable add-ons (all of them are asked).
//! - [`defaults`]: the bundled Cinemeta and OpenSubtitles v3 manifests.
//! - [`client`]: the async client over an abstract [`client::Fetch`], with the disk cache and timeouts.
//! - [`fixture`]: the debug-only "Test Streams" add-on.
//!
//! Torrents (`infoHash`, `magnet:`) are never resolved here: they are counted and kept apart with what a torrent
//! engine needs (`yorin-torrent` plays them when the user turned torrent streaming on).

pub mod addons;
pub mod anime;
pub mod bridge;
pub mod client;
pub mod defaults;
pub mod fixture;
mod json;
pub mod library;
pub mod manifest;
pub mod models;
pub mod routes;
pub mod streams;

pub use addons::AddonRef;
pub use client::{BoxFuture, Fetch, Outcome, StremioClient, StremioError};
pub use manifest::Manifest;
