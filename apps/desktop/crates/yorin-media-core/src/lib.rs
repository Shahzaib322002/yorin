//! Pure media logic for Yorin desktop (plan §3.4), a port of iOS `MediaCore` (`Packages/MangaKit/Sources/MediaCore`)
//! checked against the same shared fixtures (`contracts/fixtures`) as the iOS and Android tests, so the three apps
//! make the same decisions:
//!
//! - [`models`]: streams, containers (`StreamContainer::sniff`), subtitle refs, skip segments.
//! - [`skip`]: AniSkip/source skip types, auto-skip and the "Skip …" pill.
//! - [`progress`]: the watched rule, the jump guard, resume positions, the next episode, the write throttle.
//! - [`ranker`]: quality labels and stream ranking for autoplay and failover.
//! - [`hls`]: master playlist parsing (variants, audio, subtitles).
//! - [`subtitles`]: SRT/WebVTT/ASS parsing, encodings, the cue index, two-tap sync and WebVTT output for hls.js.
//! - [`episodes`]: ani.zip episode mapping (`EpisodeMapper`).
//! - [`aniskip`], [`opensubtitles`]: request URLs and response parsing (HTTP stays in the app).
//! - [`language`]: language display names and codes.
//! - [`release`]: what an add-on's stream text says (quality, size, debrid, codec, audio and subtitle languages).
//! - [`audio`]: the audio language preference: stream buckets, Play's language keys, the "no English" notice.
//! - [`titles`]: the title similarity matcher (`TitleSimilarity`, kept identical to iOS/Android).
//! - [`anime_detect`]: whether a Stremio title is anime (`docs/stremio-anime-detect.md`).
//! - [`anime_match`]: picking a source's result for the title AniList identifies (`docs/anime-match.md`).

pub mod anime_detect;
pub mod anime_match;
pub mod aniskip;
pub mod audio;
pub mod episodes;
pub mod hls;
pub mod language;
pub mod models;
pub mod opensubtitles;
pub mod progress;
pub mod ranker;
pub mod release;
pub mod skip;
pub mod subtitles;
pub mod titles;

pub use models::{MediaStream, SkipSegment, SkipType, StreamContainer, StreamKind, SubtitleRef};
