//! Yorin's trackers (plan §2.8) and discovery sources (§5), pure Rust over the [`http::Http`] trait.
//!
//! Every tracker module has the same surface, dispatched here by [`TrackerId`]:
//! `search`, `bind` (find or add the user's list entry), `pull` (the remote state of a bound entry, for the two-way
//! pull), `push` (send the local entry), `remove`, `list` (the user's whole list, for "Track your library" and the
//! dashboard) and `refresh_session`. Logins differ per tracker and are called on the module directly.
//!
//! Units are the stored ones (`manga_sync` / `media_track`): see [`model::TrackEntry`] and [`model::score_choices`].

pub mod anilist;
pub mod discover;
pub mod http;
pub mod import;
pub mod kitsu;
pub mod mal;
pub mod mangaupdates;
pub mod model;
pub mod oauth;
pub mod rules;
pub mod simkl;
pub mod titles;
pub mod trakt;

pub use model::{Kind, SearchHit, Session, TrackEntry, TrackError, TrackerId};

use http::Http;
use oauth::Clients;

pub type Result<T> = std::result::Result<T, TrackError>;

/// What every call needs: the network and the client ids.
pub struct Ctx<'a> {
    pub http: &'a dyn Http,
    pub clients: &'a Clients,
}

/// One entry of the user's list on a tracker, with the card to show for it.
#[derive(Debug, Clone, PartialEq, serde::Serialize, serde::Deserialize, specta::Type)]
#[serde(rename_all = "camelCase")]
pub struct ListItem {
    pub kind: Kind,
    pub entry: TrackEntry,
    pub media: SearchHit,
    /// Other names of the title (romaji, native, synonyms) where the list gives them, for "Import from trackers".
    #[serde(default)]
    pub alt_titles: Vec<String>,
}

pub async fn search(
    ctx: &Ctx<'_>,
    tracker: TrackerId,
    session: Option<&Session>,
    kind: Kind,
    query: &str,
) -> Result<Vec<SearchHit>> {
    match tracker {
        TrackerId::AniList => anilist::search(ctx, session, kind, query).await,
        TrackerId::MyAnimeList => mal::search(ctx, session, kind, query).await,
        TrackerId::Kitsu => kitsu::search(ctx, session, kind, query).await,
        TrackerId::MangaUpdates => mangaupdates::search(ctx, session, kind, query).await,
        TrackerId::Trakt => trakt::search(ctx, session, kind, query).await,
        TrackerId::Simkl => simkl::search(ctx, session, kind, query).await,
    }
}

pub async fn bind(
    ctx: &Ctx<'_>,
    tracker: TrackerId,
    session: &Session,
    kind: Kind,
    hit: &SearchHit,
) -> Result<TrackEntry> {
    match tracker {
        TrackerId::AniList => anilist::bind(ctx, session, kind, hit).await,
        TrackerId::MyAnimeList => mal::bind(ctx, session, kind, hit).await,
        TrackerId::Kitsu => kitsu::bind(ctx, session, kind, hit).await,
        TrackerId::MangaUpdates => mangaupdates::bind(ctx, session, kind, hit).await,
        TrackerId::Trakt => trakt::bind(ctx, session, kind, hit).await,
        TrackerId::Simkl => simkl::bind(ctx, session, kind, hit).await,
    }
}

pub async fn pull(
    ctx: &Ctx<'_>,
    tracker: TrackerId,
    session: &Session,
    kind: Kind,
    entry: &TrackEntry,
) -> Result<Option<TrackEntry>> {
    match tracker {
        TrackerId::AniList => anilist::pull(ctx, session, kind, entry).await,
        TrackerId::MyAnimeList => mal::pull(ctx, session, kind, entry).await,
        TrackerId::Kitsu => kitsu::pull(ctx, session, kind, entry).await,
        TrackerId::MangaUpdates => mangaupdates::pull(ctx, session, kind, entry).await,
        TrackerId::Trakt => trakt::pull(ctx, session, kind, entry).await,
        TrackerId::Simkl => simkl::pull(ctx, session, kind, entry).await,
    }
}

/// Sends `entry`. `previous` is what the tracker had before (Trakt/Simkl turn the difference into history adds or,
/// for an Undo, removals).
pub async fn push(
    ctx: &Ctx<'_>,
    tracker: TrackerId,
    session: &Session,
    kind: Kind,
    entry: &TrackEntry,
    previous: Option<&TrackEntry>,
) -> Result<TrackEntry> {
    match tracker {
        TrackerId::AniList => anilist::push(ctx, session, kind, entry, previous).await,
        TrackerId::MyAnimeList => mal::push(ctx, session, kind, entry, previous).await,
        TrackerId::Kitsu => kitsu::push(ctx, session, kind, entry, previous).await,
        TrackerId::MangaUpdates => mangaupdates::push(ctx, session, kind, entry, previous).await,
        TrackerId::Trakt => trakt::push(ctx, session, kind, entry, previous).await,
        TrackerId::Simkl => simkl::push(ctx, session, kind, entry, previous).await,
    }
}

pub async fn remove(
    ctx: &Ctx<'_>,
    tracker: TrackerId,
    session: &Session,
    kind: Kind,
    entry: &TrackEntry,
) -> Result<()> {
    match tracker {
        TrackerId::AniList => anilist::remove(ctx, session, kind, entry).await,
        TrackerId::MyAnimeList => mal::remove(ctx, session, kind, entry).await,
        TrackerId::Kitsu => kitsu::remove(ctx, session, kind, entry).await,
        TrackerId::MangaUpdates => mangaupdates::remove(ctx, session, kind, entry).await,
        TrackerId::Trakt => trakt::remove(ctx, session, kind, entry).await,
        TrackerId::Simkl => simkl::remove(ctx, session, kind, entry).await,
    }
}

pub async fn list(ctx: &Ctx<'_>, tracker: TrackerId, session: &Session, kind: Kind) -> Result<Vec<ListItem>> {
    match tracker {
        TrackerId::AniList => anilist::list(ctx, session, kind).await,
        TrackerId::MyAnimeList => mal::list(ctx, session, kind).await,
        TrackerId::Kitsu => kitsu::list(ctx, session, kind).await,
        TrackerId::MangaUpdates => mangaupdates::list(ctx, session, kind).await,
        TrackerId::Trakt => trakt::list(ctx, session, kind).await,
        TrackerId::Simkl => simkl::list(ctx, session, kind).await,
    }
}

/// A new session from the refresh token, or `LoginExpired` when the tracker has none (AniList, MangaUpdates).
pub async fn refresh_session(ctx: &Ctx<'_>, tracker: TrackerId, session: &Session) -> Result<Session> {
    match tracker {
        TrackerId::MyAnimeList => mal::refresh_session(ctx, session).await,
        TrackerId::Kitsu => kitsu::refresh_session(ctx, session).await,
        TrackerId::Trakt => trakt::refresh_session(ctx, session).await,
        TrackerId::Simkl => simkl::refresh_session(ctx, session).await,
        _ => Err(TrackError::LoginExpired(tracker.name().into())),
    }
}
