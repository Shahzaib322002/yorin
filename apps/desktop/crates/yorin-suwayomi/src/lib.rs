//! Suwayomi-Server for Yorin desktop (`docs/SUWAYOMI.md`): Android (Tachiyomi/Keiyoushi) extensions run on a server
//! the user hosts, and each source installed there becomes a normal manga source. Checked against
//! `contracts/fixtures/suwayomi` (`expected.json` is the answer key iOS and Android test against too).
//!
//! The API is Suwayomi-Server's GraphQL endpoint (`POST <base>/api/graphql`). Schema files, under
//! `server/src/main/kotlin/suwayomi/tachidesk/graphql/` in Suwayomi-Server (verified on stable v2.4.2373 and master):
//! `queries/InfoQuery.kt` (`aboutServer`), `queries/SourceQuery.kt` (`sources`), `mutations/SourceMutation.kt`
//! (`fetchSourceManga`), `mutations/MangaMutation.kt` (`fetchManga`), `mutations/ChapterMutation.kt`
//! (`fetchChapters`, `fetchChapterPages`), `queries/ExtensionQuery.kt` and `mutations/ExtensionMutation.kt`
//! (`extensions`, `fetchExtensions`, `updateExtension`), with the fields from `types/MangaType.kt`,
//! `types/ChapterType.kt`, `types/SourceType.kt` and `types/ExtensionType.kt`. Every Kotlin `Long` is the
//! `LongString` scalar: a JSON string, in answers and in variables.
//!
//! - [`server`]: addresses, the server and source ids, Basic auth, absolute URLs.
//! - [`queries`]: the GraphQL documents, exactly as the spec lists them.
//! - [`models`]: the answers parsed into manga, chapters, pages, sources and extensions (the shared rules).
//! - [`client`]: the async client over an abstract [`Http`] (the one `yorin-shares` defines).
//!
//! The password is a secret: it only ever travels in the `Authorization` header, never in a URL, and nothing here
//! logs it.

pub mod client;
pub mod models;
pub mod queries;
pub mod server;

pub use client::{BrowseType, ExtensionAction, SuwayomiClient, SuwayomiError};
pub use models::{About, Chapter, Extension, Manga, MangasPage, Source};
pub use server::{absolute, basic_auth, graphql_url, normalize_url, server_id, source_id};
pub use yorin_shares::{BoxFuture, Http};
