//! The backup messages: Tachiyomi/J2K/Mihon's manga models, Aniyomi's anime models and Shiori's 7700 extras.
//!
//! Every `decode`/`encode` pair is a port of the iOS model of the same name (`BackupModels.swift`,
//! `BackupAnimeModels.swift`, `BackupShioriExtras.swift`, `Backup.swift`), field order included, because the
//! encoder's output is pinned byte for byte by the golden fixtures in `contracts/fixtures/backup/`.
//! The field numbers are the table in `docs/media-backup-format.md` (iOS `BackupFieldPlan.swift`).
//!
//! Integers that Swift holds as `Int` are `i64` here (Swift's `Int` is 64-bit), so a decode → encode round
//! trip is lossless for any value a fork may write. Fields kotlinx declares without a default (manga/anime
//! 1/2, chapter/episode 1/2, tracking 1/2, anime source id) are always written.

use crate::proto::{fields, Writer};
use crate::Error;

/// Top-level field numbers (`BackupFieldPlan.Top`).
pub mod top {
    pub const MANGA: u64 = 1;
    pub const CATEGORIES: u64 = 2;
    /// Aniyomi's old layout, read only.
    pub const LEGACY_ANIME: u64 = 3;
    pub const LEGACY_ANIME_CATEGORIES: u64 = 4;
    /// The old "broken" source list: name in field 0, id in field 1. Read only.
    pub const BROKEN_SOURCES: u64 = 100;
    pub const SOURCES: u64 = 101;
    pub const LEGACY_ANIME_SOURCES: u64 = 103;
    pub const IS_LEGACY: u64 = 500;
    pub const ANIME: u64 = 501;
    pub const ANIME_CATEGORIES: u64 = 502;
    pub const ANIME_SOURCES: u64 = 503;
    pub const SHIORI_EXTRAS: u64 = 7700;
    /// Never written at the top level: Aniyomi's old layout (3/4/103) and its extensions/custom buttons.
    pub const NEVER_WRITE: [u64; 5] = [3, 4, 103, 504, 506];
}

/// `ShioriExtras.formatVersion`.
pub const EXTRAS_FORMAT_VERSION: i64 = 1;

/// A `.tachibk`: manga (1, 2, 100/101), Aniyomi's anime (500–503, or 3/4/103 in its old layout), our extras.
#[derive(Debug, Clone, PartialEq, Default)]
pub struct Backup {
    pub manga: Vec<BackupManga>,
    pub categories: Vec<BackupCategory>,
    pub sources: Vec<BackupSource>,
    /// Aniyomi's anime (top-level 501, or 3 in its old layout).
    pub anime: Vec<BackupAnime>,
    /// Anime categories (502, or 4); `BackupAnime::categories` holds their `order`.
    pub anime_categories: Vec<BackupCategory>,
    /// Anime source names (503, or 103).
    pub anime_sources: Vec<BackupSource>,
    /// Ours (7700).
    pub extras: Option<ShioriExtras>,
}

impl Backup {
    /// Whether Aniyomi's media fields (500–503) get written.
    pub fn has_media(&self) -> bool {
        !self.anime.is_empty() || !self.anime_categories.is_empty() || !self.anime_sources.is_empty()
    }

    /// Decodes uncompressed protobuf.
    pub fn from_protobuf(data: &[u8]) -> Result<Backup, Error> {
        let mut backup = Backup::default();
        let mut is_legacy = true;
        let mut legacy = Backup::default();
        fields(data, |field, value| {
            match field {
                top::MANGA => backup.manga.push(BackupManga::decode(value.data())?),
                top::CATEGORIES => backup.categories.push(BackupCategory::decode(value.data())?),
                top::BROKEN_SOURCES => backup.sources.push(BackupSource::decode(value.data(), 0, 1)?),
                top::SOURCES => backup.sources.push(BackupSource::decode(value.data(), 1, 2)?),
                top::IS_LEGACY => is_legacy = value.bool(),
                top::ANIME => backup.anime.push(BackupAnime::decode(value.data())?),
                top::ANIME_CATEGORIES => backup.anime_categories.push(BackupCategory::decode(value.data())?),
                top::ANIME_SOURCES => backup.anime_sources.push(BackupSource::decode(value.data(), 1, 2)?),
                top::LEGACY_ANIME => legacy.anime.push(BackupAnime::decode(value.data())?),
                top::LEGACY_ANIME_CATEGORIES => legacy.anime_categories.push(BackupCategory::decode(value.data())?),
                top::LEGACY_ANIME_SOURCES => legacy.anime_sources.push(BackupSource::decode(value.data(), 1, 2)?),
                top::SHIORI_EXTRAS => backup.extras = Some(ShioriExtras::decode(value.data())?),
                _ => {}
            }
            Ok(())
        })?;
        // Aniyomi's rule: a backup that doesn't say `isLegacy = false` may carry the old layout, in front.
        if is_legacy {
            legacy.anime.append(&mut backup.anime);
            backup.anime = legacy.anime;
            legacy.anime_categories.append(&mut backup.anime_categories);
            backup.anime_categories = legacy.anime_categories;
            legacy.anime_sources.append(&mut backup.anime_sources);
            backup.anime_sources = legacy.anime_sources;
        }
        Ok(backup)
    }

    /// Uncompressed protobuf. The manga fields come first, byte for byte as before media existed; media
    /// fields follow only when there is media, so a manga-only backup is unchanged.
    pub fn to_protobuf(&self) -> Vec<u8> {
        let mut w = Writer::new();
        self.write_manga_fields(&mut w);
        if self.has_media() {
            w.bool(top::IS_LEGACY, false, true);
        }
        for entry in &self.anime {
            w.bytes(top::ANIME, &entry.encode());
        }
        for category in &self.anime_categories {
            w.bytes(top::ANIME_CATEGORIES, &category.encode(true));
        }
        for source in &self.anime_sources {
            w.message(top::ANIME_SOURCES, |m| {
                m.string(1, &source.name, false);
                m.int(2, source.source_id, true);
            });
        }
        if let Some(extras) = self.extras.as_ref().filter(|e| !e.is_empty()) {
            w.bytes(top::SHIORI_EXTRAS, &extras.encode());
        }
        w.data
    }

    /// Fields 1/2/101 alone: what stock Mihon sees (the fixtures' `mangaOnlySha256`).
    pub fn manga_protobuf(&self) -> Vec<u8> {
        let mut w = Writer::new();
        self.write_manga_fields(&mut w);
        w.data
    }

    fn write_manga_fields(&self, w: &mut Writer) {
        for manga in &self.manga {
            w.bytes(top::MANGA, &manga.encode());
        }
        for category in &self.categories {
            w.bytes(top::CATEGORIES, &category.encode(false));
        }
        for source in &self.sources {
            w.message(top::SOURCES, |m| {
                m.string(1, &source.name, false);
                m.int(2, source.source_id, false);
            });
        }
    }
}

#[derive(Debug, Clone, PartialEq)]
pub struct BackupManga {
    pub source: i64,
    pub url: String,
    pub title: String,
    pub artist: Option<String>,
    pub author: Option<String>,
    pub description: Option<String>,
    pub genre: Vec<String>,
    pub status: i64,
    pub thumbnail_url: Option<String>,
    pub date_added: i64,
    pub chapters: Vec<BackupChapter>,
    /// Category `order` values, as J2K stores them.
    pub categories: Vec<i64>,
    pub tracking: Vec<BackupTracking>,
    /// kotlinx's default is true, so an absent 100 means "in the library".
    pub favorite: bool,
    pub chapter_flags: i64,
    pub viewer_flags: Option<i64>,
    pub history: Vec<BackupHistory>,
    pub update_strategy: i64,
    pub excluded_scanlators: Vec<String>,
}

impl BackupManga {
    pub fn new(source: i64, url: impl Into<String>) -> Self {
        BackupManga {
            source,
            url: url.into(),
            title: String::new(),
            artist: None,
            author: None,
            description: None,
            genre: Vec::new(),
            status: 0,
            thumbnail_url: None,
            date_added: 0,
            chapters: Vec::new(),
            categories: Vec::new(),
            tracking: Vec::new(),
            favorite: true,
            chapter_flags: 0,
            viewer_flags: None,
            history: Vec::new(),
            update_strategy: 0,
            excluded_scanlators: Vec::new(),
        }
    }

    pub(crate) fn decode(data: &[u8]) -> Result<Self, Error> {
        let mut m = BackupManga::new(0, "");
        let mut legacy_viewer = 0;
        fields(data, |field, v| {
            match field {
                1 => m.source = v.int64(),
                2 => m.url = v.string(),
                3 => m.title = v.string(),
                4 => m.artist = Some(v.string()),
                5 => m.author = Some(v.string()),
                6 => m.description = Some(v.string()),
                7 => m.genre.push(v.string()),
                8 => m.status = v.int64(),
                9 => m.thumbnail_url = Some(v.string()),
                13 => m.date_added = v.int64(),
                14 => legacy_viewer = v.int64(),
                16 => m.chapters.push(BackupChapter::decode(v.data())?),
                17 => m.categories.extend(v.packed_varints().into_iter().map(|c| c as i64)),
                18 => m.tracking.push(BackupTracking::decode(v.data())?),
                100 => m.favorite = v.bool(),
                101 => m.chapter_flags = v.int64(),
                // The old "broken" history: url 0, last read 1, duration 2.
                102 => m.history.push(BackupHistory::decode(v.data(), 0, 1, 2)?),
                103 => m.viewer_flags = Some(v.int64()),
                104 => m.history.push(BackupHistory::decode(v.data(), 1, 2, 3)?),
                105 => m.update_strategy = v.int64(),
                108 => m.excluded_scanlators.push(v.string()),
                _ => {}
            }
            Ok(())
        })?;
        if m.viewer_flags.is_none() && legacy_viewer != 0 {
            m.viewer_flags = Some(legacy_viewer);
        }
        Ok(m)
    }

    pub(crate) fn encode(&self) -> Vec<u8> {
        let mut w = Writer::new();
        w.int(1, self.source, true);
        w.string(2, &self.url, true);
        w.string(3, &self.title, false);
        w.opt_string(4, self.artist.as_deref());
        w.opt_string(5, self.author.as_deref());
        w.opt_string(6, self.description.as_deref());
        for genre in &self.genre {
            w.string(7, genre, true);
        }
        w.int(8, self.status, false);
        w.opt_string(9, self.thumbnail_url.as_deref());
        w.int(13, self.date_added, false);
        for chapter in &self.chapters {
            w.bytes(16, &chapter.encode());
        }
        for category in &self.categories {
            w.int(17, *category, true);
        }
        for track in &self.tracking {
            w.bytes(18, &track.encode());
        }
        w.bool(100, self.favorite, true);
        w.int(101, self.chapter_flags, false);
        if let Some(viewer) = self.viewer_flags {
            w.int(103, viewer, true);
        }
        for history in &self.history {
            w.bytes(104, &history.encode());
        }
        w.int(105, self.update_strategy, false);
        for scanlator in &self.excluded_scanlators {
            w.string(108, scanlator, true);
        }
        w.data
    }
}

#[derive(Debug, Clone, PartialEq, Default)]
pub struct BackupChapter {
    pub url: String,
    pub name: String,
    pub scanlator: Option<String>,
    pub read: bool,
    pub bookmark: bool,
    pub last_page_read: i64,
    pub date_fetch: i64,
    pub date_upload: i64,
    pub chapter_number: f32,
    pub source_order: i64,
    pub pages_left: i64,
}

impl BackupChapter {
    pub fn new(url: impl Into<String>, name: impl Into<String>) -> Self {
        BackupChapter {
            url: url.into(),
            name: name.into(),
            ..Default::default()
        }
    }

    pub(crate) fn decode(data: &[u8]) -> Result<Self, Error> {
        let mut c = BackupChapter::default();
        fields(data, |field, v| {
            match field {
                1 => c.url = v.string(),
                2 => c.name = v.string(),
                3 => c.scanlator = Some(v.string()),
                4 => c.read = v.bool(),
                5 => c.bookmark = v.bool(),
                6 => c.last_page_read = v.int64(),
                7 => c.date_fetch = v.int64(),
                8 => c.date_upload = v.int64(),
                9 => c.chapter_number = v.float(),
                10 => c.source_order = v.int64(),
                800 => c.pages_left = v.int64(),
                _ => {}
            }
            Ok(())
        })?;
        Ok(c)
    }

    pub(crate) fn encode(&self) -> Vec<u8> {
        let mut w = Writer::new();
        w.string(1, &self.url, true);
        w.string(2, &self.name, true);
        w.opt_string(3, self.scanlator.as_deref());
        w.bool(4, self.read, false);
        w.bool(5, self.bookmark, false);
        w.int(6, self.last_page_read, false);
        w.int(7, self.date_fetch, false);
        w.int(8, self.date_upload, false);
        w.float(9, self.chapter_number);
        w.int(10, self.source_order, false);
        w.int(800, self.pages_left, false);
        w.data
    }
}

/// A manga or anime category. `id` (field 3) is read always and written only for anime categories, so
/// manga categories keep their pre-media bytes.
#[derive(Debug, Clone, PartialEq, Default)]
pub struct BackupCategory {
    pub name: String,
    pub order: i64,
    pub flags: i64,
    pub id: i64,
}

impl BackupCategory {
    pub fn new(name: impl Into<String>, order: i64) -> Self {
        BackupCategory {
            name: name.into(),
            order,
            ..Default::default()
        }
    }

    pub(crate) fn decode(data: &[u8]) -> Result<Self, Error> {
        let mut c = BackupCategory::default();
        fields(data, |field, v| {
            match field {
                1 => c.name = v.string(),
                2 => c.order = v.int64(),
                3 => c.id = v.int64(),
                100 => c.flags = v.int64(),
                _ => {}
            }
            Ok(())
        })?;
        Ok(c)
    }

    pub(crate) fn encode(&self, include_id: bool) -> Vec<u8> {
        let mut w = Writer::new();
        w.string(1, &self.name, true);
        w.int(2, self.order, false);
        if include_id {
            w.int(3, self.id, false);
        }
        w.int(100, self.flags, false);
        w.data
    }
}

/// Manga history and Aniyomi's `BackupAnimeHistory` (same layout): 1 url, 2 last read/seen, 3 duration ms.
#[derive(Debug, Clone, PartialEq, Default)]
pub struct BackupHistory {
    pub url: String,
    pub last_read: i64,
    pub read_duration: i64,
}

impl BackupHistory {
    pub fn new(url: impl Into<String>, last_read: i64, read_duration: i64) -> Self {
        BackupHistory {
            url: url.into(),
            last_read,
            read_duration,
        }
    }

    pub(crate) fn decode(data: &[u8], url_field: u64, last_field: u64, duration_field: u64) -> Result<Self, Error> {
        let mut h = BackupHistory::default();
        fields(data, |field, v| {
            if field == url_field {
                h.url = v.string();
            } else if field == last_field {
                h.last_read = v.int64();
            } else if field == duration_field {
                h.read_duration = v.int64();
            }
            Ok(())
        })?;
        Ok(h)
    }

    pub(crate) fn encode(&self) -> Vec<u8> {
        let mut w = Writer::new();
        w.string(1, &self.url, true);
        w.int(2, self.last_read, true);
        w.int(3, self.read_duration, false);
        w.data
    }
}

/// Manga `BackupTracking` and Aniyomi's `BackupAnimeTracking` share the layout (only the names differ:
/// last chapter read / last episode seen, total chapters / episodes, reading / watching dates).
#[derive(Debug, Clone, PartialEq, Default)]
pub struct BackupTracking {
    pub sync_id: i64,
    pub library_id: i64,
    pub media_id: i64,
    pub tracking_url: String,
    pub title: String,
    pub last_chapter_read: f32,
    pub total_chapters: i64,
    pub score: f32,
    pub status: i64,
    pub started_date: i64,
    pub finished_date: i64,
    pub is_private: bool,
}

impl BackupTracking {
    pub fn new(sync_id: i64) -> Self {
        BackupTracking {
            sync_id,
            ..Default::default()
        }
    }

    pub(crate) fn decode(data: &[u8]) -> Result<Self, Error> {
        let mut t = BackupTracking::default();
        let mut legacy_media_id = 0;
        fields(data, |field, v| {
            match field {
                1 => t.sync_id = v.int64(),
                2 => t.library_id = v.int64(),
                3 => legacy_media_id = v.int64(),
                4 => t.tracking_url = v.string(),
                5 => t.title = v.string(),
                6 => t.last_chapter_read = v.float(),
                7 => t.total_chapters = v.int64(),
                8 => t.score = v.float(),
                9 => t.status = v.int64(),
                10 => t.started_date = v.int64(),
                11 => t.finished_date = v.int64(),
                12 => t.is_private = v.bool(),
                100 => t.media_id = v.int64(),
                _ => {}
            }
            Ok(())
        })?;
        // Old backups only have the 32-bit id in field 3.
        if t.media_id == 0 {
            t.media_id = legacy_media_id;
        }
        Ok(t)
    }

    pub(crate) fn encode(&self) -> Vec<u8> {
        let mut w = Writer::new();
        w.int(1, self.sync_id, true);
        // Mihon, J2K and Aniyomi declare libraryId with no default: leaving it out at 0 fails the whole backup.
        w.int(2, self.library_id, true);
        w.string(4, &self.tracking_url, false);
        w.string(5, &self.title, false);
        w.float(6, self.last_chapter_read);
        w.int(7, self.total_chapters, false);
        w.float(8, self.score);
        w.int(9, self.status, false);
        w.int(10, self.started_date, false);
        w.int(11, self.finished_date, false);
        w.bool(12, self.is_private, false);
        w.int(100, self.media_id, false);
        w.data
    }
}

/// A manga or anime source name (`BackupSource`, `BackupAnimeSource`).
#[derive(Debug, Clone, PartialEq, Default)]
pub struct BackupSource {
    pub name: String,
    pub source_id: i64,
}

impl BackupSource {
    pub fn new(name: impl Into<String>, source_id: i64) -> Self {
        BackupSource {
            name: name.into(),
            source_id,
        }
    }

    pub(crate) fn decode(data: &[u8], name_field: u64, id_field: u64) -> Result<Self, Error> {
        let mut s = BackupSource::default();
        fields(data, |field, v| {
            if field == name_field {
                s.name = v.string();
            } else if field == id_field {
                s.source_id = v.int64();
            }
            Ok(())
        })?;
        Ok(s)
    }
}

/// Aniyomi's `BackupAnime` plus our 7700–7703. Movies are one entry with one episode.
#[derive(Debug, Clone, PartialEq)]
pub struct BackupAnime {
    pub source: i64,
    pub url: String,
    pub title: String,
    /// Aniyomi's; we keep no artist/author for media, so they only pass through on re-encode.
    pub artist: Option<String>,
    pub author: Option<String>,
    pub description: Option<String>,
    pub genre: Vec<String>,
    pub status: i64,
    pub thumbnail_url: Option<String>,
    pub date_added: i64,
    pub episodes: Vec<BackupEpisode>,
    /// Category `order` values, as for manga.
    pub categories: Vec<i64>,
    pub tracking: Vec<BackupTracking>,
    pub favorite: bool,
    pub episode_flags: i64,
    pub viewer_flags: i64,
    pub history: Vec<BackupHistory>,
    pub update_strategy: i64,
    pub last_modified_at: i64,
    pub favorite_modified_at: Option<i64>,
    pub version: i64,
    pub background_url: Option<String>,
    /// Season links: `id` is the entry's id in the writing app, `parent_id` its parent's.
    pub parent_id: Option<i64>,
    pub id: Option<i64>,
    /// Read only (504): never written, we hold no season flags.
    pub season_flags: i64,
    /// -1 when unknown (Aniyomi's default).
    pub season_number: f64,
    /// Read only (506): never written.
    pub season_source_order: i64,
    pub fetch_type: i64,
    /// Ours: 0 anime, 1 TV, 2 movie, 3 other.
    pub kind: i64,
    pub external_ids: Vec<BackupExternalId>,
    pub year: Option<i64>,
    pub stremio_ref: Option<BackupStremioRef>,
}

impl BackupAnime {
    pub fn new(source: i64, url: impl Into<String>) -> Self {
        BackupAnime {
            source,
            url: url.into(),
            title: String::new(),
            artist: None,
            author: None,
            description: None,
            genre: Vec::new(),
            status: 0,
            thumbnail_url: None,
            date_added: 0,
            episodes: Vec::new(),
            categories: Vec::new(),
            tracking: Vec::new(),
            favorite: true,
            episode_flags: 0,
            viewer_flags: 0,
            history: Vec::new(),
            update_strategy: 0,
            last_modified_at: 0,
            favorite_modified_at: None,
            version: 0,
            background_url: None,
            parent_id: None,
            id: None,
            season_flags: 0,
            season_number: -1.0,
            season_source_order: 0,
            fetch_type: 0,
            kind: 0,
            external_ids: Vec::new(),
            year: None,
            stremio_ref: None,
        }
    }

    pub(crate) fn decode(data: &[u8]) -> Result<Self, Error> {
        let mut a = BackupAnime::new(0, "");
        fields(data, |field, v| {
            match field {
                1 => a.source = v.int64(),
                2 => a.url = v.string(),
                3 => a.title = v.string(),
                4 => a.artist = Some(v.string()),
                5 => a.author = Some(v.string()),
                6 => a.description = Some(v.string()),
                7 => a.genre.push(v.string()),
                8 => a.status = v.int64(),
                9 => a.thumbnail_url = Some(v.string()),
                13 => a.date_added = v.int64(),
                16 => a.episodes.push(BackupEpisode::decode(v.data())?),
                17 => a.categories.extend(v.packed_varints().into_iter().map(|c| c as i64)),
                18 => a.tracking.push(BackupTracking::decode(v.data())?),
                100 => a.favorite = v.bool(),
                101 => a.episode_flags = v.int64(),
                103 => a.viewer_flags = v.int64(),
                104 => a.history.push(BackupHistory::decode(v.data(), 1, 2, 3)?),
                105 => a.update_strategy = v.int64(),
                106 => a.last_modified_at = v.int64(),
                107 => a.favorite_modified_at = Some(v.int64()),
                109 => a.version = v.int64(),
                500 => a.background_url = Some(v.string()),
                502 => a.parent_id = Some(v.int64()),
                503 => a.id = Some(v.int64()),
                504 => a.season_flags = v.int64(),
                505 => a.season_number = v.double(),
                506 => a.season_source_order = v.int64(),
                507 => a.fetch_type = v.int64(),
                7700 => a.kind = v.int64(),
                7701 => a.external_ids.push(BackupExternalId::decode(v.data())?),
                7702 => a.year = Some(v.int64()),
                7703 => a.stremio_ref = Some(BackupStremioRef::decode(v.data())?),
                _ => {}
            }
            Ok(())
        })?;
        Ok(a)
    }

    /// Never writes 4/5 unless a decoded backup carried them, and never 501 (broken in Aniyomi), 504 or 506.
    pub(crate) fn encode(&self) -> Vec<u8> {
        let mut w = Writer::new();
        w.int(1, self.source, true);
        w.string(2, &self.url, true);
        w.string(3, &self.title, false);
        w.opt_string(4, self.artist.as_deref());
        w.opt_string(5, self.author.as_deref());
        w.opt_string(6, self.description.as_deref());
        for genre in &self.genre {
            w.string(7, genre, true);
        }
        w.int(8, self.status, false);
        w.opt_string(9, self.thumbnail_url.as_deref());
        w.int(13, self.date_added, false);
        for episode in &self.episodes {
            w.bytes(16, &episode.encode());
        }
        for category in &self.categories {
            w.int(17, *category, true);
        }
        for track in &self.tracking {
            w.bytes(18, &track.encode());
        }
        w.bool(100, self.favorite, true);
        w.int(101, self.episode_flags, false);
        w.int(103, self.viewer_flags, false);
        for history in &self.history {
            w.bytes(104, &history.encode());
        }
        w.int(105, self.update_strategy, false);
        w.int(106, self.last_modified_at, false);
        if let Some(at) = self.favorite_modified_at {
            w.int(107, at, true);
        }
        w.int(109, self.version, false);
        w.opt_string(500, self.background_url.as_deref());
        if let Some(parent) = self.parent_id {
            w.int(502, parent, true);
        }
        if let Some(id) = self.id {
            w.int(503, id, true);
        }
        if self.season_number != -1.0 {
            w.double(505, self.season_number, true);
        }
        w.int(507, self.fetch_type, false);
        w.int(7700, self.kind, false);
        for external in &self.external_ids {
            w.bytes(7701, &external.encode());
        }
        if let Some(year) = self.year {
            w.int(7702, year, true);
        }
        if let Some(stremio) = &self.stremio_ref {
            w.bytes(7703, &stremio.encode());
        }
        w.data
    }
}

/// Aniyomi's `BackupEpisode` plus our 7700. Positions are milliseconds despite the names.
#[derive(Debug, Clone, PartialEq)]
pub struct BackupEpisode {
    pub url: String,
    pub name: String,
    pub scanlator: Option<String>,
    pub seen: bool,
    pub bookmark: bool,
    /// Milliseconds.
    pub last_second_seen: i64,
    pub date_fetch: i64,
    pub date_upload: i64,
    pub episode_number: f32,
    pub source_order: i64,
    pub last_modified_at: i64,
    pub version: i64,
    /// Milliseconds.
    pub total_seconds: i64,
    pub fillermark: bool,
    pub summary: Option<String>,
    pub preview_url: Option<String>,
    /// Ours; -1 when unknown.
    pub season_number: f64,
}

impl BackupEpisode {
    pub fn new(url: impl Into<String>, name: impl Into<String>) -> Self {
        BackupEpisode {
            url: url.into(),
            name: name.into(),
            scanlator: None,
            seen: false,
            bookmark: false,
            last_second_seen: 0,
            date_fetch: 0,
            date_upload: 0,
            episode_number: 0.0,
            source_order: 0,
            last_modified_at: 0,
            version: 0,
            total_seconds: 0,
            fillermark: false,
            summary: None,
            preview_url: None,
            season_number: -1.0,
        }
    }

    pub(crate) fn decode(data: &[u8]) -> Result<Self, Error> {
        let mut e = BackupEpisode::new("", "");
        fields(data, |field, v| {
            match field {
                1 => e.url = v.string(),
                2 => e.name = v.string(),
                3 => e.scanlator = Some(v.string()),
                4 => e.seen = v.bool(),
                5 => e.bookmark = v.bool(),
                6 => e.last_second_seen = v.int64(),
                7 => e.date_fetch = v.int64(),
                8 => e.date_upload = v.int64(),
                9 => e.episode_number = v.float(),
                10 => e.source_order = v.int64(),
                11 => e.last_modified_at = v.int64(),
                12 => e.version = v.int64(),
                16 => e.total_seconds = v.int64(),
                501 => e.fillermark = v.bool(),
                502 => e.summary = Some(v.string()),
                503 => e.preview_url = Some(v.string()),
                7700 => e.season_number = v.double(),
                _ => {}
            }
            Ok(())
        })?;
        Ok(e)
    }

    pub(crate) fn encode(&self) -> Vec<u8> {
        let mut w = Writer::new();
        w.string(1, &self.url, true);
        w.string(2, &self.name, true);
        w.opt_string(3, self.scanlator.as_deref());
        w.bool(4, self.seen, false);
        w.bool(5, self.bookmark, false);
        w.int(6, self.last_second_seen, false);
        w.int(7, self.date_fetch, false);
        w.int(8, self.date_upload, false);
        w.float(9, self.episode_number);
        w.int(10, self.source_order, false);
        w.int(11, self.last_modified_at, false);
        w.int(12, self.version, false);
        w.int(16, self.total_seconds, false);
        w.bool(501, self.fillermark, false);
        w.opt_string(502, self.summary.as_deref());
        w.opt_string(503, self.preview_url.as_deref());
        if self.season_number != -1.0 {
            w.double(7700, self.season_number, true);
        }
        w.data
    }
}

/// `BackupAnime.7701`: an id on another service (`mal`, `anilist`, `kitsu`, `simkl`, `trakt`, `tmdb`, `imdb`,
/// `tvdb`, `anidb`).
#[derive(Debug, Clone, PartialEq, Default)]
pub struct BackupExternalId {
    pub provider: String,
    pub value: String,
}

impl BackupExternalId {
    pub fn new(provider: impl Into<String>, value: impl Into<String>) -> Self {
        BackupExternalId {
            provider: provider.into(),
            value: value.into(),
        }
    }

    pub(crate) fn decode(data: &[u8]) -> Result<Self, Error> {
        let mut x = BackupExternalId::default();
        fields(data, |field, v| {
            match field {
                1 => x.provider = v.string(),
                2 => x.value = v.string(),
                _ => {}
            }
            Ok(())
        })?;
        Ok(x)
    }

    pub(crate) fn encode(&self) -> Vec<u8> {
        let mut w = Writer::new();
        w.string(1, &self.provider, true);
        w.string(2, &self.value, true);
        w.data
    }
}

/// `BackupAnime.7703`: the Stremio meta an entry came from (`type` "series"/"movie", `id` "tt0944947").
#[derive(Debug, Clone, PartialEq, Default)]
pub struct BackupStremioRef {
    pub kind: String,
    pub id: String,
}

impl BackupStremioRef {
    pub fn new(kind: impl Into<String>, id: impl Into<String>) -> Self {
        BackupStremioRef {
            kind: kind.into(),
            id: id.into(),
        }
    }

    pub(crate) fn decode(data: &[u8]) -> Result<Self, Error> {
        let mut r = BackupStremioRef::default();
        fields(data, |field, v| {
            match field {
                1 => r.kind = v.string(),
                2 => r.id = v.string(),
                _ => {}
            }
            Ok(())
        })?;
        Ok(r)
    }

    pub(crate) fn encode(&self) -> Vec<u8> {
        let mut w = Writer::new();
        w.string(1, &self.kind, true);
        w.string(2, &self.id, true);
        w.data
    }
}

/// Top-level 7700: what Shiori backs up that no Tachiyomi fork has a field for.
#[derive(Debug, Clone, PartialEq)]
pub struct ShioriExtras {
    pub format_version: i64,
    /// Which app wrote it: `shiori-ios`, `shiori-android`, `shiori-desktop` ([`crate::DESKTOP_APP_ID`]).
    pub app_id: String,
    pub stremio_addons: Vec<BackupStremioAddon>,
    pub media_source_repos: Vec<BackupMediaSourceRepo>,
    /// Media (watching) settings, by preference key.
    pub settings: Vec<BackupSetting>,
}

impl ShioriExtras {
    pub fn new(app_id: impl Into<String>) -> Self {
        ShioriExtras {
            format_version: EXTRAS_FORMAT_VERSION,
            app_id: app_id.into(),
            stremio_addons: Vec::new(),
            media_source_repos: Vec::new(),
            settings: Vec::new(),
        }
    }

    pub fn is_empty(&self) -> bool {
        self.stremio_addons.is_empty() && self.media_source_repos.is_empty() && self.settings.is_empty()
    }

    pub(crate) fn decode(data: &[u8]) -> Result<Self, Error> {
        let mut x = ShioriExtras::new("");
        x.format_version = 0;
        fields(data, |field, v| {
            match field {
                1 => x.format_version = v.int64(),
                2 => x.app_id = v.string(),
                3 => x.stremio_addons.push(BackupStremioAddon::decode(v.data())?),
                4 => x.media_source_repos.push(BackupMediaSourceRepo::decode(v.data())?),
                5 => x.settings.push(BackupSetting::decode(v.data())?),
                _ => {}
            }
            Ok(())
        })?;
        Ok(x)
    }

    pub(crate) fn encode(&self) -> Vec<u8> {
        let mut w = Writer::new();
        w.int(1, self.format_version, true);
        w.string(2, &self.app_id, false);
        for addon in &self.stremio_addons {
            w.bytes(3, &addon.encode());
        }
        for repo in &self.media_source_repos {
            w.bytes(4, &repo.encode());
        }
        for setting in &self.settings {
            w.bytes(5, &setting.encode());
        }
        w.data
    }
}

/// A Stremio add-on (`stremio_addon`). `enabled` is always written, so readers defaulting either way agree;
/// a missing `enabled` decodes as false, as on iOS.
#[derive(Debug, Clone, PartialEq, Default)]
pub struct BackupStremioAddon {
    pub transport_url: String,
    pub manifest_json: String,
    pub position: i64,
    pub enabled: bool,
    pub added_at: i64,
}

impl BackupStremioAddon {
    pub(crate) fn decode(data: &[u8]) -> Result<Self, Error> {
        let mut a = BackupStremioAddon::default();
        fields(data, |field, v| {
            match field {
                1 => a.transport_url = v.string(),
                2 => a.manifest_json = v.string(),
                3 => a.position = v.int64(),
                4 => a.enabled = v.bool(),
                5 => a.added_at = v.int64(),
                _ => {}
            }
            Ok(())
        })?;
        Ok(a)
    }

    pub(crate) fn encode(&self) -> Vec<u8> {
        let mut w = Writer::new();
        w.string(1, &self.transport_url, true);
        w.string(2, &self.manifest_json, false);
        w.int(3, self.position, false);
        w.bool(4, self.enabled, true);
        w.int(5, self.added_at, false);
        w.data
    }
}

/// A media source repo (`media_source_repo`): `kind` is `shiori` (signed index) or `zangetsu`.
#[derive(Debug, Clone, PartialEq, Default)]
pub struct BackupMediaSourceRepo {
    pub url: String,
    pub name: String,
    pub kind: String,
    pub signing_key: Option<String>,
}

impl BackupMediaSourceRepo {
    pub(crate) fn decode(data: &[u8]) -> Result<Self, Error> {
        let mut r = BackupMediaSourceRepo::default();
        fields(data, |field, v| {
            match field {
                1 => r.url = v.string(),
                2 => r.name = v.string(),
                3 => r.kind = v.string(),
                4 => r.signing_key = Some(v.string()),
                _ => {}
            }
            Ok(())
        })?;
        Ok(r)
    }

    pub(crate) fn encode(&self) -> Vec<u8> {
        let mut w = Writer::new();
        w.string(1, &self.url, true);
        w.string(2, &self.name, false);
        w.string(3, &self.kind, false);
        w.opt_string(4, self.signing_key.as_deref());
        w.data
    }
}

/// A setting value; its field number is its type, so it is always written, even when false, 0 or empty.
#[derive(Debug, Clone, PartialEq)]
pub enum SettingValue {
    Bool(bool),
    /// `sint64` (zigzag).
    Int(i64),
    Double(f64),
    String(String),
    /// An empty list can't be told apart from "no value" and decodes as an empty list.
    Strings(Vec<String>),
}

#[derive(Debug, Clone, PartialEq)]
pub struct BackupSetting {
    pub key: String,
    pub value: SettingValue,
}

impl BackupSetting {
    pub fn new(key: impl Into<String>, value: SettingValue) -> Self {
        BackupSetting { key: key.into(), value }
    }

    pub(crate) fn decode(data: &[u8]) -> Result<Self, Error> {
        let mut key = String::new();
        let mut value = SettingValue::Strings(Vec::new());
        let mut strings = Vec::new();
        fields(data, |field, v| {
            match field {
                1 => key = v.string(),
                2 => value = SettingValue::Bool(v.bool()),
                3 => value = SettingValue::Int(v.sint64()),
                4 => value = SettingValue::Double(v.double()),
                5 => value = SettingValue::String(v.string()),
                6 => {
                    strings.push(v.string());
                    value = SettingValue::Strings(strings.clone());
                }
                _ => {}
            }
            Ok(())
        })?;
        Ok(BackupSetting { key, value })
    }

    pub(crate) fn encode(&self) -> Vec<u8> {
        let mut w = Writer::new();
        w.string(1, &self.key, true);
        match &self.value {
            SettingValue::Bool(flag) => w.bool(2, *flag, true),
            SettingValue::Int(number) => w.sint64(3, *number, true),
            SettingValue::Double(number) => w.double(4, *number, true),
            SettingValue::String(text) => w.string(5, text, true),
            SettingValue::Strings(texts) => {
                for text in texts {
                    w.string(6, text, true);
                }
            }
        }
        w.data
    }
}
