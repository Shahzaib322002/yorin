//! English titles (`docs/english-titles.md`): the `title_alias` cache, refreshed in the background while the
//! "English titles" setting is on. The webview starts a pass (on switching it on, at launch, and when the library or
//! its links change); a pass looks up only the series that are due, then emits [`EVENT_ALIASES`].

use std::{
    collections::HashMap,
    sync::{
        atomic::{AtomicBool, Ordering},
        Arc,
    },
    time::Duration,
};

use serde::{Deserialize, Serialize};
use specta::Type;
use tauri::{AppHandle, Emitter, Runtime, State};
use yorin_db::titles::{self as adb, AliasRow, Subject};
use yorin_track::{
    model::{now_ms, Kind, TrackError},
    titles::{self as rules, Cached, Wanted},
};

use super::TrackingState;
use crate::commands::AppError;

pub const EVENT_ALIASES: &str = "title-aliases-changed";

/// A cached English title, keyed by the normalised library title and kind.
#[derive(Debug, Clone, Serialize, Deserialize, Type)]
#[serde(rename_all = "camelCase")]
pub struct TitleAlias {
    pub title_key: String,
    /// "manga" | "anime"
    pub kind: String,
    pub english: String,
}

static RUNNING: AtomicBool = AtomicBool::new(false);
static AGAIN: AtomicBool = AtomicBool::new(false);

#[tauri::command]
#[specta::specta]
pub async fn title_aliases(state: State<'_, Arc<TrackingState>>) -> Result<Vec<TitleAlias>, AppError> {
    let rows = adb::with_english(&state.conn())?;
    Ok(rows
        .into_iter()
        .filter_map(|r| {
            Some(TitleAlias {
                title_key: r.title_key,
                kind: r.kind,
                english: r.english?,
            })
        })
        .collect())
}

/// Starts a refresh pass (or asks the running one to go again). Returns at once.
#[tauri::command]
#[specta::specta]
pub async fn title_aliases_refresh<R: Runtime>(
    app: AppHandle<R>,
    state: State<'_, Arc<TrackingState>>,
) -> Result<(), AppError> {
    if RUNNING.swap(true, Ordering::SeqCst) {
        AGAIN.store(true, Ordering::SeqCst);
        return Ok(());
    }
    let state = state.inner().clone();
    tauri::async_runtime::spawn(async move {
        loop {
            AGAIN.store(false, Ordering::SeqCst);
            if let Err(e) = pass(&app, &state).await {
                eprintln!("english titles: {e}");
            }
            if !AGAIN.load(Ordering::SeqCst) {
                break;
            }
        }
        RUNNING.store(false, Ordering::SeqCst);
    });
    Ok(())
}

/// The spec's `displayTitle` for the core: the English title when on, the kind has them ('manga' | 'anime'), and it
/// differs from the title.
pub fn pick(title: &str, kind: &str, english_on: bool, english: Option<&str>) -> String {
    let english = english.map(str::trim).filter(|e| !e.is_empty());
    match english {
        Some(en)
            if english_on
                && (kind == "manga" || kind == "anime")
                && rules::normalise(en) != rules::normalise(title) =>
        {
            en.to_string()
        }
        _ => title.to_string(),
    }
}

/// A library title as the user sees it, for text the core writes (notifications).
pub fn shown<R: Runtime>(app: &AppHandle<R>, conn: &yorin_db::rusqlite::Connection, title: &str, kind: &str) -> String {
    if !crate::commands::english_titles_on(app) {
        return title.to_string();
    }
    let english: Option<String> = conn
        .query_row(
            "SELECT english FROM title_alias WHERE title_key = ?1 AND kind = ?2",
            [rules::normalise(title).as_str(), kind],
            |r| r.get(0),
        )
        .ok()
        .flatten();
    pick(title, kind, true, english.as_deref())
}

fn kind_of(s: &str) -> Kind {
    if s == "manga" {
        Kind::Manga
    } else {
        Kind::Anime
    }
}

/// One due series.
struct Due {
    key: String,
    kind: String,
    title: String,
    wanted: Wanted,
    mal: Option<i64>,
}

/// The series to look up now: one per title and kind (a linked one preferred), due by the refresh policy, at most
/// [`rules::PASS_LIMIT`].
fn due(subjects: Vec<Subject>, cached: &[AliasRow], now: i64) -> Vec<Due> {
    let cache: HashMap<(&str, &str), &AliasRow> = cached
        .iter()
        .map(|r| ((r.kind.as_str(), r.title_key.as_str()), r))
        .collect();
    let mut by_key: HashMap<(String, String), Due> = HashMap::new();
    for s in subjects {
        let key = rules::normalise(&s.title);
        if key.is_empty() {
            continue;
        }
        let wanted = Wanted::of(s.anilist, s.mal);
        let id = (s.kind.clone(), key.clone());
        if by_key.get(&id).is_some_and(|d| d.wanted != Wanted::Search) {
            continue;
        }
        by_key.insert(
            id,
            Due {
                key,
                kind: s.kind,
                title: s.title,
                wanted,
                mal: s.mal.filter(|m| *m > 0),
            },
        );
    }
    let mut out: Vec<Due> = by_key
        .into_values()
        .filter(|d| {
            let row = cache.get(&(d.kind.as_str(), d.key.as_str())).map(|r| Cached {
                source: r.source.as_str(),
                remote_id: r.remote_id,
                fetched_at: r.fetched_at,
            });
            rules::is_due(row.as_ref(), d.wanted, now)
        })
        .collect();
    out.sort_by(|a, b| (&a.kind, &a.key).cmp(&(&b.kind, &b.key)));
    out.truncate(rules::PASS_LIMIT);
    out
}

fn row(d: &Due, english: Option<String>, source: &str, remote_id: Option<i64>) -> AliasRow {
    AliasRow {
        title_key: d.key.clone(),
        kind: d.kind.clone(),
        english,
        source: source.into(),
        remote_id,
        fetched_at: now_ms(),
    }
}

/// Paces requests to one service.
struct Pace {
    gap: Duration,
    last: Option<std::time::Instant>,
}

impl Pace {
    fn new(ms: u64) -> Self {
        Self {
            gap: Duration::from_millis(ms),
            last: None,
        }
    }

    async fn wait(&mut self) {
        if let Some(last) = self.last {
            let since = last.elapsed();
            if since < self.gap {
                tokio::time::sleep(self.gap - since).await;
            }
        }
        self.last = Some(std::time::Instant::now());
    }
}

/// One pass: AniList links in batches of 25, MAL links one by one, then strict AniList searches in batches of 10.
/// Rows are saved after each request; a network error or 429 ends the pass (what's left stays due).
async fn pass<R: Runtime>(app: &AppHandle<R>, state: &TrackingState) -> Result<(), TrackError> {
    let todo = {
        let conn = state.conn();
        let subjects = adb::subjects(&conn).unwrap_or_default();
        let cached = adb::all(&conn).unwrap_or_default();
        due(subjects, &cached, now_ms())
    };
    if todo.is_empty() {
        return Ok(());
    }
    let ctx = state.ctx();
    let mut anilist_pace = Pace::new(rules::ANILIST_GAP_MS);
    let mut mal_pace = Pace::new(rules::MAL_GAP_MS);
    let save = |rows: Vec<AliasRow>| {
        if !rows.is_empty() {
            let _ = adb::save(&state.conn(), &rows);
            let _ = app.emit(EVENT_ALIASES, ());
        }
    };

    let mut mal: Vec<&Due> = vec![];
    let mut search: Vec<&Due> = vec![];
    for kind in ["manga", "anime"] {
        let linked: Vec<&Due> = todo
            .iter()
            .filter(|d| d.kind == kind && matches!(d.wanted, Wanted::AniList(_)))
            .collect();
        for chunk in linked.chunks(rules::IDS_PER_REQUEST) {
            let ids: Vec<i64> = chunk
                .iter()
                .filter_map(|d| match d.wanted {
                    Wanted::AniList(id) => Some(id),
                    _ => None,
                })
                .collect();
            anilist_pace.wait().await;
            let found = rules::anilist_by_ids(&ctx, kind_of(kind), &ids).await?;
            let mut rows = vec![];
            for d in chunk {
                let Wanted::AniList(id) = d.wanted else { continue };
                match found.get(&id) {
                    Some(c) => rows.push(row(d, c.english.clone(), "anilist", Some(id))),
                    // A deleted entry falls through to MAL, then the search.
                    None if d.mal.is_some() => mal.push(*d),
                    None => search.push(*d),
                }
            }
            save(rows);
        }
    }
    mal.extend(todo.iter().filter(|d| matches!(d.wanted, Wanted::Mal(_))));
    for d in mal {
        let Some(id) = d.mal else { continue };
        mal_pace.wait().await;
        match rules::mal_english(&ctx, kind_of(&d.kind), id).await {
            Ok(Some(english)) => save(vec![row(d, english, "mal", Some(id))]),
            Ok(None) | Err(TrackError::NotConfigured(_)) => search.push(d),
            Err(e) => return Err(e),
        }
    }
    search.extend(todo.iter().filter(|d| d.wanted == Wanted::Search));
    for kind in ["manga", "anime"] {
        let of_kind: Vec<&Due> = search.iter().copied().filter(|d| d.kind == kind).collect();
        for chunk in of_kind.chunks(rules::SEARCHES_PER_REQUEST) {
            let titles: Vec<String> = chunk.iter().map(|d| d.title.clone()).collect();
            anilist_pace.wait().await;
            let results = rules::anilist_search(&ctx, kind_of(kind), &titles).await?;
            let rows = chunk
                .iter()
                .zip(results)
                .map(
                    |(d, candidates)| match rules::match_english(&d.title, kind_of(kind), &candidates) {
                        Some((id, english)) => row(d, english, "search", Some(id)),
                        None => row(d, None, "none", None),
                    },
                )
                .collect();
            save(rows);
        }
    }
    Ok(())
}

#[cfg(test)]
mod tests {
    use super::*;

    fn subject(title: &str, kind: &str, anilist: Option<i64>, mal: Option<i64>) -> Subject {
        Subject {
            title: title.into(),
            kind: kind.into(),
            anilist,
            mal,
        }
    }

    #[test]
    fn picks_the_shown_title() {
        let kaguya = "Kaguya-sama wa Kokurasetai";
        let en = Some("Kaguya-sama: Love Is War");
        assert_eq!(pick(kaguya, "manga", true, en), "Kaguya-sama: Love Is War");
        assert_eq!(pick(kaguya, "manga", false, en), kaguya);
        assert_eq!(pick("One Piece", "anime", true, Some("ONE PIECE")), "One Piece");
        assert_eq!(pick("Frieren", "anime", true, None), "Frieren");
        assert_eq!(pick("Dune", "movie", true, Some("Dune: Part One")), "Dune");
    }

    #[test]
    fn picks_due_series_once_per_title() {
        let now = 100 * 24 * 3600 * 1000;
        let cached = vec![AliasRow {
            title_key: "berserk".into(),
            kind: "manga".into(),
            english: Some("Berserk".into()),
            source: "anilist".into(),
            remote_id: Some(30002),
            fetched_at: now - 1000,
        }];
        let todo = due(
            vec![
                subject("Berserk", "manga", Some(30002), None),
                subject("Frieren", "anime", None, None),
                subject("frieren", "anime", Some(154587), None),
                subject("Frieren", "manga", None, Some(126287)),
                subject("  ", "manga", None, None),
            ],
            &cached,
            now,
        );
        let got: Vec<(&str, &str, Wanted)> = todo
            .iter()
            .map(|d| (d.kind.as_str(), d.key.as_str(), d.wanted))
            .collect();
        assert_eq!(
            got,
            vec![
                ("anime", "frieren", Wanted::AniList(154587)),
                ("manga", "frieren", Wanted::Mal(126287)),
            ]
        );
    }
}
