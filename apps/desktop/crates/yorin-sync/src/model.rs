//! What one device tells the others in folder sync, field for field as iOS `SyncModels.swift` and
//! `SyncCoding.swift` define it: its library, categories and reading state, every field with the time it last
//! changed. Short keys; a field left at its default and never changed is omitted.

use serde::Serialize;
use serde_json::Value;

use crate::json::{self, as_arr, as_obj, boolean, double, int, opt, opt_int, opt_string, req, string, DResult, Obj, J};

/// Milliseconds since 1970, as iOS `Millis`.
pub type Millis = i64;

/// A value sync can merge (`SyncValue` in `SyncModels.swift`). On equal timestamps the value whose
/// `JSONEncoder` encoding (sorted keys, slashes escaped) of `[value]` is larger wins, so every device picks the
/// same one whatever order it reads the files in. For `Bool`, `true` wins.
pub trait SyncValue: Clone + PartialEq + std::fmt::Debug {
    #[doc(hidden)]
    fn to_j(&self) -> J;
    #[doc(hidden)]
    fn from_j(value: &Value) -> DResult<Self>;

    fn wins_tie(&self, other: &Self) -> bool {
        tie_key(self) > tie_key(other)
    }
}

/// What `winsTie` compares: `JSONEncoder().encode([value])` with `.sortedKeys` only.
fn tie_key<T: SyncValue>(value: &T) -> String {
    json::encode(&J::Arr(vec![value.to_j()]), true)
}

impl SyncValue for bool {
    fn to_j(&self) -> J {
        J::Bool(*self)
    }
    fn from_j(value: &Value) -> DResult<Self> {
        boolean(value, "bool")
    }
}

impl SyncValue for i64 {
    fn to_j(&self) -> J {
        J::Int(*self)
    }
    fn from_j(value: &Value) -> DResult<Self> {
        int(value, "int")
    }
}

impl SyncValue for f64 {
    fn to_j(&self) -> J {
        J::Double(*self)
    }
    fn from_j(value: &Value) -> DResult<Self> {
        double(value, "double")
    }
}

impl SyncValue for String {
    fn to_j(&self) -> J {
        J::Str(self.clone())
    }
    fn from_j(value: &Value) -> DResult<Self> {
        string(value, "string")
    }
}

impl<T: SyncValue> SyncValue for Vec<T> {
    fn to_j(&self) -> J {
        J::Arr(self.iter().map(SyncValue::to_j).collect())
    }
    fn from_j(value: &Value) -> DResult<Self> {
        as_arr(value, "array")?.iter().map(T::from_j).collect()
    }
}

impl<T: SyncValue> SyncValue for Option<T> {
    fn to_j(&self) -> J {
        self.as_ref().map_or(J::Null, SyncValue::to_j)
    }
    fn from_j(value: &Value) -> DResult<Self> {
        if value.is_null() {
            Ok(None)
        } else {
            T::from_j(value).map(Some)
        }
    }
}

/// A value and when it last changed, in milliseconds (`Stamped` in `SyncModels.swift`). 0 means "never changed on
/// any device since sync was set up" and loses to any real change. Encoded as `[value, time]`.
#[derive(Debug, Clone, PartialEq, Serialize)]
pub struct Stamped<T> {
    pub value: T,
    pub updated_at: Millis,
}

impl<T: SyncValue> Stamped<T> {
    pub fn new(value: T, updated_at: Millis) -> Self {
        Self { value, updated_at }
    }

    /// Never changed: time 0.
    pub fn unset(value: T) -> Self {
        Self::new(value, 0)
    }

    /// Last writer wins; a tie goes to `wins_tie`.
    pub fn merged(&self, other: &Self) -> Self {
        if self.updated_at != other.updated_at {
            return if self.updated_at > other.updated_at {
                self.clone()
            } else {
                other.clone()
            };
        }
        if self.value == other.value {
            return self.clone();
        }
        if self.value.wins_tie(&other.value) {
            self.clone()
        } else {
            other.clone()
        }
    }

    pub(crate) fn to_j(&self) -> J {
        J::Arr(vec![self.value.to_j(), J::Int(self.updated_at)])
    }

    pub(crate) fn from_j(value: &Value) -> DResult<Self> {
        let items = as_arr(value, "stamped value")?;
        if items.len() < 2 {
            return Err("stamped value: expected [value, time]".into());
        }
        Ok(Self::new(T::from_j(&items[0])?, int(&items[1], "stamp time")?))
    }

    /// `KeyedEncodingContainer.encode(_:forKey:unless:)`: left out when at its default and never changed.
    pub(crate) fn encode_unless(&self, obj: &mut Obj, key: &str, default: &T) {
        if self.updated_at != 0 || self.value != *default {
            obj.put(key, self.to_j());
        }
    }

    /// `KeyedDecodingContainer.decode(_:default:)`: an absent key is the default, never changed.
    pub(crate) fn decode_or(obj: &serde_json::Map<String, Value>, key: &str, default: T) -> DResult<Self> {
        match opt(obj, key) {
            Some(value) => Self::from_j(value).map_err(|e| format!("{key}: {e}")),
            None => Ok(Self::unset(default)),
        }
    }
}

pub(crate) fn decode_stamped<T: SyncValue>(obj: &serde_json::Map<String, Value>, key: &str) -> DResult<Stamped<T>> {
    Stamped::from_j(req(obj, key)?).map_err(|e| format!("{key}: {e}"))
}

/// Library membership (`SyncLibraryState`). A removal is `favorite == false` with a newer time: the tombstone.
#[derive(Debug, Clone, PartialEq, Serialize)]
pub struct SyncLibraryState {
    pub favorite: bool,
    pub date_added: Millis,
}

impl SyncValue for SyncLibraryState {
    fn to_j(&self) -> J {
        let mut o = Obj::new();
        o.put("f", J::Bool(self.favorite));
        o.put("a", J::Int(self.date_added));
        o.done()
    }
    fn from_j(value: &Value) -> DResult<Self> {
        let o = as_obj(value, "library")?;
        Ok(Self {
            favorite: boolean(req(o, "f")?, "f")?,
            date_added: int(req(o, "a")?, "a")?,
        })
    }
    /// In the library beats not in it, then the later date.
    fn wins_tie(&self, other: &Self) -> bool {
        if self.favorite != other.favorite {
            self.favorite
        } else {
            self.date_added > other.date_added
        }
    }
}

impl SyncLibraryState {
    pub(crate) fn none() -> Stamped<Self> {
        Stamped::unset(Self {
            favorite: false,
            date_added: 0,
        })
    }
}

/// The user's edits to a manga's details (`manga_custom_info`), without the source's values (`SyncCustomInfo`).
#[derive(Debug, Clone, PartialEq, Default, Serialize)]
pub struct SyncCustomInfo {
    pub title: Option<String>,
    pub author: Option<String>,
    pub artist: Option<String>,
    pub description: Option<String>,
    pub genre: Option<String>,
    pub status: Option<i64>,
}

impl SyncValue for SyncCustomInfo {
    fn to_j(&self) -> J {
        let mut o = Obj::new();
        o.put_opt("t", self.title.as_deref().map(J::str));
        o.put_opt("au", self.author.as_deref().map(J::str));
        o.put_opt("ar", self.artist.as_deref().map(J::str));
        o.put_opt("d", self.description.as_deref().map(J::str));
        o.put_opt("g", self.genre.as_deref().map(J::str));
        o.put_opt("s", self.status.map(J::Int));
        o.done()
    }
    fn from_j(value: &Value) -> DResult<Self> {
        let o = as_obj(value, "custom info")?;
        Ok(Self {
            title: opt_string(o, "t")?,
            author: opt_string(o, "au")?,
            artist: opt_string(o, "ar")?,
            description: opt_string(o, "d")?,
            genre: opt_string(o, "g")?,
            status: opt_int(o, "s")?,
        })
    }
}

/// A category (`SyncCategory`); media categories use the same shape with `sort` always "".
#[derive(Debug, Clone, PartialEq, Serialize)]
pub struct SyncCategory {
    pub id: String,
    pub name: Stamped<String>,
    pub order: Stamped<i64>,
    pub flags: Stamped<i64>,
    /// The category's own manga sort: J2K's one-letter code in `manga_order`, or "" for the library sort.
    pub sort: Stamped<String>,
    pub deleted: Stamped<bool>,
}

impl SyncCategory {
    pub fn new(id: &str, name: Stamped<String>) -> Self {
        Self {
            id: id.to_owned(),
            name,
            order: Stamped::unset(0),
            flags: Stamped::unset(0),
            sort: Stamped::unset(String::new()),
            deleted: Stamped::unset(false),
        }
    }

    /// What a category's `manga_order` syncs as: a sort code, or "" for anything else (a manual order).
    pub fn synced_sort(manga_order: &str) -> String {
        if manga_order.chars().count() == 1 {
            manga_order.to_owned()
        } else {
            String::new()
        }
    }

    pub(crate) fn to_j(&self) -> J {
        let mut o = Obj::new();
        o.put("id", J::str(&self.id));
        o.put("n", self.name.to_j());
        o.put("o", self.order.to_j());
        o.put("f", self.flags.to_j());
        self.sort.encode_unless(&mut o, "so", &String::new());
        o.put("x", self.deleted.to_j());
        o.done()
    }

    pub(crate) fn from_j(value: &Value) -> DResult<Self> {
        let o = as_obj(value, "category")?;
        Ok(Self {
            id: string(req(o, "id")?, "id")?,
            name: decode_stamped(o, "n")?,
            order: decode_stamped(o, "o")?,
            flags: decode_stamped(o, "f")?,
            sort: Stamped::decode_or(o, "so", String::new())?,
            deleted: decode_stamped(o, "x")?,
        })
    }
}

/// Which entry on a tracker; tokens never leave the device (`SyncTrackLink`).
#[derive(Debug, Clone, PartialEq, Serialize)]
pub struct SyncTrackLink {
    pub media_id: i64,
    pub library_id: Option<i64>,
    pub title: String,
    pub url: String,
    pub total_chapters: i64,
    pub is_private: bool,
}

impl SyncTrackLink {
    pub(crate) fn empty() -> Self {
        Self {
            media_id: 0,
            library_id: None,
            title: String::new(),
            url: String::new(),
            total_chapters: 0,
            is_private: false,
        }
    }
}

impl SyncValue for SyncTrackLink {
    fn to_j(&self) -> J {
        let mut o = Obj::new();
        o.put("m", J::Int(self.media_id));
        o.put_opt("l", self.library_id.map(J::Int));
        o.put("t", J::str(&self.title));
        o.put("u", J::str(&self.url));
        o.put("n", J::Int(self.total_chapters));
        o.put("p", J::Bool(self.is_private));
        o.done()
    }
    fn from_j(value: &Value) -> DResult<Self> {
        let o = as_obj(value, "track link")?;
        Ok(Self {
            media_id: int(req(o, "m")?, "m")?,
            library_id: opt_int(o, "l")?,
            title: string(req(o, "t")?, "t")?,
            url: string(req(o, "u")?, "u")?,
            total_chapters: int(req(o, "n")?, "n")?,
            is_private: boolean(req(o, "p")?, "p")?,
        })
    }
}

/// A manga tracker entry (`SyncTrack`, synthesized `Codable`: every key written and required).
#[derive(Debug, Clone, PartialEq, Serialize)]
pub struct SyncTrack {
    pub sync_id: i64,
    pub link: Stamped<SyncTrackLink>,
    pub status: Stamped<i64>,
    pub score: Stamped<f64>,
    pub progress: Stamped<f64>,
    pub deleted: Stamped<bool>,
}

impl SyncTrack {
    pub(crate) fn to_j(&self) -> J {
        let mut o = Obj::new();
        o.put("id", J::Int(self.sync_id));
        o.put("l", self.link.to_j());
        o.put("s", self.status.to_j());
        o.put("sc", self.score.to_j());
        o.put("p", self.progress.to_j());
        o.put("x", self.deleted.to_j());
        o.done()
    }

    pub(crate) fn from_j(value: &Value) -> DResult<Self> {
        let o = as_obj(value, "track")?;
        Ok(Self {
            sync_id: int(req(o, "id")?, "id")?,
            link: decode_stamped(o, "l")?,
            status: decode_stamped(o, "s")?,
            score: decode_stamped(o, "sc")?,
            progress: decode_stamped(o, "p")?,
            deleted: decode_stamped(o, "x")?,
        })
    }
}

/// The device a position was last set on (`SyncPositionDevice` in `SyncPosition.swift`).
#[derive(Debug, Clone, PartialEq, Eq, Serialize)]
pub struct SyncPositionDevice {
    /// The device's install id.
    pub id: String,
    pub name: String,
}

impl SyncPositionDevice {
    pub(crate) fn to_j(&self) -> J {
        let mut o = Obj::new();
        o.put("i", J::str(&self.id));
        o.put("n", J::str(&self.name));
        o.done()
    }

    /// A malformed device never costs the chapter: it only labels the position (`try?` in iOS).
    pub(crate) fn lenient(value: Option<&Value>) -> Option<Self> {
        let o = value?.as_object()?;
        Some(Self {
            id: o.get("i")?.as_str()?.to_owned(),
            name: o.get("n")?.as_str()?.to_owned(),
        })
    }
}

/// What a device needs to create a chapter it doesn't have yet (`SyncChapterInfo`).
#[derive(Debug, Clone, PartialEq, Serialize)]
pub struct SyncChapterInfo {
    pub name: String,
    pub number: f64,
    pub scanlator: Option<String>,
    pub date_upload: Millis,
    pub source_order: i64,
    /// When the chapter arrived as an update (after the manga was added); absent when it came with the manga.
    pub date_fetch: Option<Millis>,
}

impl SyncChapterInfo {
    fn to_j(&self) -> J {
        let mut o = Obj::new();
        o.put("n", J::str(&self.name));
        o.put("c", J::Double(self.number));
        o.put_opt("s", self.scanlator.as_deref().map(J::str));
        o.put("d", J::Int(self.date_upload));
        o.put("o", J::Int(self.source_order));
        o.put_opt("f", self.date_fetch.map(J::Int));
        o.done()
    }

    fn from_j(value: &Value) -> DResult<Self> {
        let o = as_obj(value, "chapter info")?;
        Ok(Self {
            name: string(req(o, "n")?, "n")?,
            number: double(req(o, "c")?, "c")?,
            scanlator: opt_string(o, "s")?,
            date_upload: int(req(o, "d")?, "d")?,
            source_order: int(req(o, "o")?, "o")?,
            date_fetch: opt_int(o, "f")?,
        })
    }
}

/// A chapter's read state and history (`SyncChapter`).
#[derive(Debug, Clone, PartialEq, Serialize)]
pub struct SyncChapter {
    pub url: String,
    pub info: Option<SyncChapterInfo>,
    pub read: Stamped<bool>,
    pub bookmark: Stamped<bool>,
    pub last_page_read: Stamped<i64>,
    /// Where `last_page_read` was set; it travels with it (format 3).
    pub last_page_device: Option<SyncPositionDevice>,
    pub last_read: Millis,
    pub time_read: Millis,
    pub history_cleared: Millis,
}

impl SyncChapter {
    pub fn new(url: &str) -> Self {
        Self {
            url: url.to_owned(),
            info: None,
            read: Stamped::unset(false),
            bookmark: Stamped::unset(false),
            last_page_read: Stamped::unset(0),
            last_page_device: None,
            last_read: 0,
            time_read: 0,
            history_cleared: 0,
        }
    }

    /// The history the merged values leave: none if it was cleared after the last read.
    pub fn has_history(&self) -> bool {
        self.last_read > 0 && self.last_read > self.history_cleared
    }

    pub(crate) fn to_j(&self) -> J {
        let mut o = Obj::new();
        o.put("u", J::str(&self.url));
        o.put_opt("i", self.info.as_ref().map(SyncChapterInfo::to_j));
        self.read.encode_unless(&mut o, "r", &false);
        self.bookmark.encode_unless(&mut o, "b", &false);
        self.last_page_read.encode_unless(&mut o, "p", &0);
        o.put_opt("pd", self.last_page_device.as_ref().map(SyncPositionDevice::to_j));
        put_unless_zero(&mut o, "h", self.last_read);
        put_unless_zero(&mut o, "ht", self.time_read);
        put_unless_zero(&mut o, "hc", self.history_cleared);
        o.done()
    }

    pub(crate) fn from_j(value: &Value) -> DResult<Self> {
        let o = as_obj(value, "chapter")?;
        Ok(Self {
            url: string(req(o, "u")?, "u")?,
            info: opt(o, "i").map(SyncChapterInfo::from_j).transpose()?,
            read: Stamped::decode_or(o, "r", false)?,
            bookmark: Stamped::decode_or(o, "b", false)?,
            last_page_read: Stamped::decode_or(o, "p", 0)?,
            last_page_device: SyncPositionDevice::lenient(o.get("pd")),
            last_read: opt_int(o, "h")?.unwrap_or(0),
            time_read: opt_int(o, "ht")?.unwrap_or(0),
            history_cleared: opt_int(o, "hc")?.unwrap_or(0),
        })
    }
}

pub(crate) fn put_unless_zero(o: &mut Obj, key: &str, value: i64) {
    if value != 0 {
        o.put(key, J::Int(value));
    }
}

/// Cross-device identity of a manga: its source and URL (`SyncMangaKey`). Ordered as `(source, url)`.
#[derive(Debug, Clone, PartialEq, Eq, Hash, PartialOrd, Ord, Serialize)]
pub struct SyncMangaKey {
    pub source: i64,
    pub url: String,
}

impl SyncMangaKey {
    /// As `sync_changes.key` stores it: `source \n url`.
    pub fn stored(&self) -> String {
        format!("{}\n{}", self.source, self.url)
    }
}

/// One manga (`SyncManga`).
#[derive(Debug, Clone, PartialEq, Serialize)]
pub struct SyncManga {
    pub key: SyncMangaKey,
    pub title: String,
    pub author: Option<String>,
    pub artist: Option<String>,
    pub genre: Option<String>,
    pub status: i64,
    pub thumbnail_url: Option<String>,
    pub source_name: Option<String>,
    pub library: Stamped<SyncLibraryState>,
    /// Per-series reader settings (`mangas.viewer`).
    pub viewer_flags: Stamped<i64>,
    /// Chapter sort, filter and display (`mangas.chapter_flags`).
    pub chapter_flags: Stamped<i64>,
    /// Scanlators hidden from the chapters (`mangas.filtered_scanlators`), sorted.
    pub excluded_scanlators: Stamped<Vec<String>>,
    /// Category ids (`SyncCategory.id`), sorted.
    pub categories: Stamped<Vec<String>>,
    pub custom_info: Stamped<Option<SyncCustomInfo>>,
    pub tracks: Vec<SyncTrack>,
    pub chapters: Vec<SyncChapter>,
}

impl SyncManga {
    pub fn new(key: SyncMangaKey) -> Self {
        Self {
            key,
            title: String::new(),
            author: None,
            artist: None,
            genre: None,
            status: 0,
            thumbnail_url: None,
            source_name: None,
            library: SyncLibraryState::none(),
            viewer_flags: Stamped::unset(0),
            chapter_flags: Stamped::unset(0),
            excluded_scanlators: Stamped::unset(Vec::new()),
            categories: Stamped::unset(Vec::new()),
            custom_info: Stamped::unset(None),
            tracks: Vec::new(),
            chapters: Vec::new(),
        }
    }

    pub(crate) fn to_j(&self) -> J {
        let mut o = Obj::new();
        o.put("s", J::Int(self.key.source));
        o.put("u", J::str(&self.key.url));
        o.put("t", J::str(&self.title));
        o.put_opt("au", self.author.as_deref().map(J::str));
        o.put_opt("ar", self.artist.as_deref().map(J::str));
        o.put_opt("g", self.genre.as_deref().map(J::str));
        if self.status != 0 {
            o.put("st", J::Int(self.status));
        }
        o.put_opt("th", self.thumbnail_url.as_deref().map(J::str));
        o.put_opt("sn", self.source_name.as_deref().map(J::str));
        o.put("l", self.library.to_j());
        self.viewer_flags.encode_unless(&mut o, "v", &0);
        self.chapter_flags.encode_unless(&mut o, "cf", &0);
        self.excluded_scanlators.encode_unless(&mut o, "xs", &Vec::new());
        self.categories.encode_unless(&mut o, "c", &Vec::new());
        self.custom_info.encode_unless(&mut o, "e", &None);
        if !self.tracks.is_empty() {
            o.put("tr", J::Arr(self.tracks.iter().map(SyncTrack::to_j).collect()));
        }
        if !self.chapters.is_empty() {
            o.put("ch", J::Arr(self.chapters.iter().map(SyncChapter::to_j).collect()));
        }
        o.done()
    }

    pub(crate) fn from_j(value: &Value) -> DResult<Self> {
        let o = as_obj(value, "manga")?;
        Ok(Self {
            key: SyncMangaKey {
                source: int(req(o, "s")?, "s")?,
                url: string(req(o, "u")?, "u")?,
            },
            title: opt_string(o, "t")?.unwrap_or_default(),
            author: opt_string(o, "au")?,
            artist: opt_string(o, "ar")?,
            genre: opt_string(o, "g")?,
            status: opt_int(o, "st")?.unwrap_or(0),
            thumbnail_url: opt_string(o, "th")?,
            source_name: opt_string(o, "sn")?,
            library: Stamped::decode_or(o, "l", SyncLibraryState::none().value)?,
            viewer_flags: Stamped::decode_or(o, "v", 0)?,
            chapter_flags: Stamped::decode_or(o, "cf", 0)?,
            excluded_scanlators: Stamped::decode_or(o, "xs", Vec::new())?,
            categories: Stamped::decode_or(o, "c", Vec::new())?,
            custom_info: Stamped::decode_or(o, "e", None)?,
            tracks: decode_list(o, "tr", SyncTrack::from_j)?,
            chapters: decode_list(o, "ch", SyncChapter::from_j)?,
        })
    }
}

pub(crate) fn decode_list<T>(
    o: &serde_json::Map<String, Value>,
    key: &str,
    item: impl Fn(&Value) -> DResult<T>,
) -> DResult<Vec<T>> {
    match opt(o, key) {
        Some(value) => as_arr(value, key)?.iter().map(item).collect(),
        None => Ok(Vec::new()),
    }
}

/// One device's categories and manga (`SyncSnapshot`; both keys required, as the synthesized decoder does).
#[derive(Debug, Clone, PartialEq, Default, Serialize)]
pub struct SyncSnapshot {
    pub categories: Vec<SyncCategory>,
    pub manga: Vec<SyncManga>,
}

impl SyncSnapshot {
    pub(crate) fn to_j(&self) -> J {
        let mut o = Obj::new();
        o.put("c", J::Arr(self.categories.iter().map(SyncCategory::to_j).collect()));
        o.put("m", J::Arr(self.manga.iter().map(SyncManga::to_j).collect()));
        o.done()
    }

    pub(crate) fn from_j(value: &Value) -> DResult<Self> {
        let o = as_obj(value, "snapshot")?;
        Ok(Self {
            categories: as_arr(req(o, "c")?, "c")?
                .iter()
                .map(SyncCategory::from_j)
                .collect::<DResult<_>>()?,
            manga: as_arr(req(o, "m")?, "m")?
                .iter()
                .map(SyncManga::from_j)
                .collect::<DResult<_>>()?,
        })
    }
}

// MARK: Extras

/// A setting's value (`SyncSettingValue` in `SyncExtras.swift`), tagged in JSON (`{"i": 2}`).
#[derive(Debug, Clone, PartialEq, Serialize)]
pub enum SyncSettingValue {
    Bool(bool),
    Int(i64),
    Double(f64),
    String(String),
    Strings(Vec<String>),
}

impl SyncValue for SyncSettingValue {
    fn to_j(&self) -> J {
        let mut o = Obj::new();
        match self {
            Self::Bool(v) => o.put("b", J::Bool(*v)),
            Self::Int(v) => o.put("i", J::Int(*v)),
            Self::Double(v) => o.put("d", J::Double(*v)),
            Self::String(v) => o.put("s", J::str(v)),
            Self::Strings(v) => o.put("a", v.to_j()),
        }
        o.done()
    }

    /// Tags are tried in iOS's order (b, i, d, s, a); a tag this build doesn't know makes the entry unreadable.
    fn from_j(value: &Value) -> DResult<Self> {
        let o = as_obj(value, "setting")?;
        if let Some(v) = opt(o, "b") {
            return boolean(v, "b").map(Self::Bool);
        }
        if let Some(v) = opt(o, "i") {
            return int(v, "i").map(Self::Int);
        }
        if let Some(v) = opt(o, "d") {
            return double(v, "d").map(Self::Double);
        }
        if let Some(v) = opt(o, "s") {
            return string(v, "s").map(Self::String);
        }
        if let Some(v) = opt(o, "a") {
            return Vec::<String>::from_j(v).map(Self::Strings);
        }
        Err("unknown setting value".into())
    }
}

/// Settings by key, and custom covers by manga key (`source \n url`): a cover is the name of a small JPEG in
/// `covers/<name>.jpg` (named by the first 16 bytes of its SHA-256, hex), nil once it was reset (`SyncExtras`).
#[derive(Debug, Clone, PartialEq, Default, Serialize)]
pub struct SyncExtras {
    pub settings: std::collections::BTreeMap<String, Stamped<SyncSettingValue>>,
    pub covers: std::collections::BTreeMap<String, Stamped<Option<String>>>,
}

impl SyncExtras {
    pub fn is_empty(&self) -> bool {
        self.settings.is_empty() && self.covers.is_empty()
    }

    /// Per key, the latest change wins; the same result in any order.
    pub fn merge<'a>(all: impl IntoIterator<Item = &'a SyncExtras>) -> SyncExtras {
        let mut result = SyncExtras::default();
        for extras in all {
            for (key, value) in &extras.settings {
                let merged = result
                    .settings
                    .get(key)
                    .map_or_else(|| value.clone(), |r| r.merged(value));
                result.settings.insert(key.clone(), merged);
            }
            for (key, value) in &extras.covers {
                let merged = result
                    .covers
                    .get(key)
                    .map_or_else(|| value.clone(), |r| r.merged(value));
                result.covers.insert(key.clone(), merged);
            }
        }
        result
    }

    /// A manga key (`source \n url`) back as source and URL.
    pub fn manga_key(key: &str) -> Option<SyncMangaKey> {
        let (source, url) = key.split_once('\n')?;
        Some(SyncMangaKey {
            source: source.parse().ok()?,
            url: url.to_owned(),
        })
    }

    pub(crate) fn to_j(&self) -> J {
        let mut o = Obj::new();
        if !self.settings.is_empty() {
            o.put(
                "st",
                J::Obj(self.settings.iter().map(|(k, v)| (k.clone(), v.to_j())).collect()),
            );
        }
        if !self.covers.is_empty() {
            o.put(
                "cv",
                J::Obj(self.covers.iter().map(|(k, v)| (k.clone(), v.to_j())).collect()),
            );
        }
        o.done()
    }

    /// Entries this build cannot read (a value type added later) are skipped, not fatal.
    pub(crate) fn from_j(value: &Value) -> DResult<Self> {
        let o = as_obj(value, "extras")?;
        let mut extras = SyncExtras::default();
        if let Some(settings) = opt(o, "st") {
            for (key, value) in as_obj(settings, "st")? {
                if let Ok(stamped) = Stamped::from_j(value) {
                    extras.settings.insert(key.clone(), stamped);
                }
            }
        }
        if let Some(covers) = opt(o, "cv") {
            for (key, value) in as_obj(covers, "cv")? {
                if let Ok(stamped) = Stamped::from_j(value) {
                    extras.covers.insert(key.clone(), stamped);
                }
            }
        }
        Ok(extras)
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn ties_compare_foundation_encodings() {
        // Strings compare as their JSON: "[9]" beats "[10]", true beats false.
        assert!(Stamped::new(9i64, 5).merged(&Stamped::new(10, 5)).value == 9);
        assert!(Stamped::new(false, 5).merged(&Stamped::new(true, 5)).value);
        // Slashes are escaped in the comparison: "\/" (0x5C) sorts after "0".
        assert_eq!(
            Stamped::new("a0".to_owned(), 1)
                .merged(&Stamped::new("a/".to_owned(), 1))
                .value,
            "a/"
        );
        // A later change always wins.
        assert_eq!(Stamped::new(1i64, 6).merged(&Stamped::new(9, 5)).value, 1);
    }

    #[test]
    fn extras_skip_what_they_cannot_read() {
        // `SyncCompatibilityTests.extrasRoundTripAndSkipWhatTheyCannotRead`.
        let future = r#"{"st": {"k": [{"z": 1}, 9], "ok": [{"i": 1}, 2]}, "cv": {"1\n/a": [7, 1]}, "new": 1}"#;
        let decoded = SyncExtras::from_j(&serde_json::from_str(future).unwrap()).unwrap();
        assert_eq!(decoded.settings.len(), 1);
        assert_eq!(decoded.settings["ok"], Stamped::new(SyncSettingValue::Int(1), 2));
        assert!(decoded.covers.is_empty());

        let mut extras = SyncExtras::default();
        for (k, v, t) in [
            ("b", SyncSettingValue::Bool(true), 1),
            ("i", SyncSettingValue::Int(2), 2),
            ("d", SyncSettingValue::Double(2.0), 3),
            ("s", SyncSettingValue::String("x".into()), 4),
            ("a", SyncSettingValue::Strings(vec!["y".into()]), 5),
        ] {
            extras.settings.insert(k.into(), Stamped::new(v, t));
        }
        extras
            .covers
            .insert("1\n/a".into(), Stamped::new(Some("abc".into()), 4));
        extras.covers.insert("1\n/b".into(), Stamped::new(None, 6));
        let text = json::encode(&extras.to_j(), false);
        assert!(text.contains(r#""d":[{"d":2},3]"#), "{text}");
        let back = SyncExtras::from_j(&serde_json::from_str(&text).unwrap()).unwrap();
        assert_eq!(back, extras);
    }

    #[test]
    fn malformed_position_device_costs_nothing() {
        // `SyncPositionTests.filesWithoutTheKeyOrWithAMalformedOneDecode`.
        let plain = SyncChapter::from_j(&serde_json::from_str(r#"{"u": "/c/1", "p": [3, 5]}"#).unwrap()).unwrap();
        assert_eq!(plain.last_page_device, None);
        assert_eq!(plain.last_page_read, Stamped::new(3, 5));
        let odd =
            SyncChapter::from_j(&serde_json::from_str(r#"{"u": "/c/1", "p": [3, 5], "pd": 7}"#).unwrap()).unwrap();
        assert_eq!(odd.last_page_device, None);
        assert_eq!(odd.last_page_read.value, 3);
    }

    #[test]
    fn defaults_are_left_out() {
        // `SyncMergeTests.compactEncodingRoundTrips`.
        let mut entry = SyncManga::new(SyncMangaKey {
            source: 7,
            url: "/m/1".into(),
        });
        entry.title = "Title".into();
        entry.library = Stamped::new(
            SyncLibraryState {
                favorite: true,
                date_added: 100,
            },
            1,
        );
        let mut read = SyncChapter::new("/c/1");
        read.read = Stamped::new(true, 9);
        entry.chapters = vec![SyncChapter::new("/c/untouched"), read];
        entry.custom_info = Stamped::new(
            Some(SyncCustomInfo {
                title: Some("Edited".into()),
                status: Some(2),
                ..Default::default()
            }),
            3,
        );
        let snapshot = SyncSnapshot {
            categories: vec![SyncCategory::new("x", Stamped::new("A".into(), 1))],
            manga: vec![entry],
        };
        let text = json::encode(&snapshot.to_j(), false);
        assert!(!text.contains("\"b\""), "{text}");
        assert_eq!(
            SyncSnapshot::from_j(&serde_json::from_str(&text).unwrap()).unwrap(),
            snapshot
        );
    }
}
