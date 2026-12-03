//! The tracking rules, pure for tests: forward-only progress from the reader and player, status rules, TV season
//! codes, the two-way merge, "tracker is ahead", and the retry backoff. Ported from iOS `TrackingManager.progressed`,
//! `MediaTrackRules`, `TVTrackRules` and `MediaTrackRetryQueue`.

use crate::model::{manga_status, Kind, TrackEntry, TrackerId, WatchStatus};

// MARK: Manga

/// The entry after reading `chapter`, or None if nothing changes. Raises progress (never lowers it), marks Reading
/// from Planning/Paused, sets the start date, and Completed + finish date on the last chapter (J2K
/// `updateTrackChapterRead`).
pub fn manga_progressed(track: &TrackEntry, chapter: f64, now: i64) -> Option<TrackEntry> {
    let tracker = track.tracker()?;
    if chapter <= track.progress || chapter <= 0.0 {
        return None;
    }
    let mut t = track.clone();
    t.progress = chapter.floor();
    if t.progress <= track.progress {
        return None;
    }
    if t.status == manga_status::planning(tracker) || t.status == manga_status::paused(tracker) {
        t.status = manga_status::reading(tracker);
    }
    if t.start_date == 0 {
        t.start_date = now;
    }
    if t.total > 0 && t.progress as i64 >= t.total {
        t.status = manga_status::completed(tracker);
        if t.finish_date == 0 {
            t.finish_date = now;
        }
    }
    Some(t)
}

// MARK: Anime

/// The entry-relative number a tracker gets for a source episode, or None for a special (fractional, zero, or past
/// the entry's count).
pub fn tracker_episode(source_number: f64, entry_count: i64) -> Option<i64> {
    if source_number < 1.0 || source_number.fract() != 0.0 {
        return None;
    }
    let n = source_number as i64;
    if entry_count > 0 && n > entry_count {
        return None;
    }
    Some(n)
}

/// The entry after watching tracker episode `episode`, or None when nothing changes (iOS
/// `MediaTrackRules.afterWatching`). Only ever forward, except that a new run after Completed starts Rewatching.
pub fn anime_after_watching(track: &TrackEntry, episode: i64, airing: Option<bool>, now: i64) -> Option<TrackEntry> {
    if episode < 1 {
        return None;
    }
    let status = WatchStatus::from_stored(track.status);
    let total = track.total;
    let mut t = track.clone();
    if status == WatchStatus::Completed {
        if total != 0 && episode >= total {
            return None;
        }
        t.status = WatchStatus::Rewatching.stored();
        t.progress = episode as f64;
        return Some(t);
    }
    let revived = matches!(
        status,
        WatchStatus::PlanToWatch | WatchStatus::OnHold | WatchStatus::Dropped
    );
    if !(episode as f64 > track.progress || revived) {
        return None;
    }
    t.progress = track.progress.max(episode as f64);
    if status != WatchStatus::Rewatching {
        t.status = WatchStatus::Watching.stored();
        if t.start_date <= 0 {
            t.start_date = now;
        }
    }
    if total > 0 && t.progress as i64 >= total && airing != Some(true) {
        t.status = WatchStatus::Completed.stored();
        if t.finish_date <= 0 {
            t.finish_date = now;
        }
    }
    t.differs(track).then_some(t)
}

// MARK: TV and movies

/// TV progress as `season × 1000 + episode` ("S2E5" is 2005), shared with iOS and Android.
pub mod tv_code {
    pub const SEASON_FACTOR: i64 = 1000;

    pub fn encode(season: i64, episode: i64) -> i64 {
        season.max(1) * SEASON_FACTOR + episode
    }

    pub fn season(code: i64) -> i64 {
        code / SEASON_FACTOR
    }

    pub fn episode(code: i64) -> i64 {
        code % SEASON_FACTOR
    }

    /// "S1E5", None for nothing watched.
    pub fn label(code: i64) -> Option<String> {
        (code > 0).then(|| format!("S{}E{}", season(code), episode(code)))
    }

    /// The code of a stored episode: season 0 and half episodes are specials and never sent; an unknown season
    /// (`-1`) counts as season 1.
    pub fn of(number: f64, season: f64) -> Option<i64> {
        if number < 1.0 || number.fract() != 0.0 || season == 0.0 || season.fract() != 0.0 {
            return None;
        }
        let season = if season < 0.0 { 1 } else { season as i64 };
        Some(encode(season, number as i64))
    }
}

/// The entry after watching a TV episode with code `code`: forward only, Watching (+ start date), Completed once the
/// show ended and the final code is reached.
pub fn tv_after_watching(track: &TrackEntry, code: i64, now: i64) -> Option<TrackEntry> {
    let status = WatchStatus::from_stored(track.status);
    let mut t = track.clone();
    if status == WatchStatus::Completed {
        if track.total == 0 || code >= track.total {
            return None;
        }
        t.status = WatchStatus::Rewatching.stored();
        t.progress = code as f64;
        return Some(t);
    }
    let revived = matches!(
        status,
        WatchStatus::PlanToWatch | WatchStatus::OnHold | WatchStatus::Dropped
    );
    if !(code as f64 > track.progress || revived) {
        return None;
    }
    t.progress = track.progress.max(code as f64);
    if status != WatchStatus::Rewatching {
        t.status = WatchStatus::Watching.stored();
        if t.start_date <= 0 {
            t.start_date = now;
        }
    }
    if track.total > 0 && t.progress as i64 >= track.total {
        t.status = WatchStatus::Completed.stored();
        if t.finish_date <= 0 {
            t.finish_date = now;
        }
    }
    t.differs(track).then_some(t)
}

/// A watched movie that was already completed adds a play rather than changing the entry.
pub fn is_movie_rewatch(track: &TrackEntry) -> bool {
    WatchStatus::from_stored(track.status) == WatchStatus::Completed && track.progress >= 1.0
}

/// A movie's entry once watched: Completed, one of one, with the dates; None for a rewatch.
pub fn movie_watched(track: &TrackEntry, now: i64) -> Option<TrackEntry> {
    if is_movie_rewatch(track) {
        return None;
    }
    let mut t = track.clone();
    t.status = WatchStatus::Completed.stored();
    t.progress = 1.0;
    t.total = 1;
    if t.start_date <= 0 {
        t.start_date = now;
    }
    t.finish_date = now;
    Some(t)
}

/// The sheet's stepper for TV: one episode back or forward within the code's season (down to E1, or to nothing
/// watched in season 1).
pub fn tv_stepped(code: i64, delta: i64) -> i64 {
    let season = tv_code::season(code).max(1);
    let episode = (tv_code::episode(code) + delta).max(if season == 1 { 0 } else { 1 });
    if episode == 0 {
        0
    } else {
        tv_code::encode(season, episode)
    }
}

/// Episodes a history sync adds and removes when progress moves from `previous` to `target`. Forward adds every
/// aired, unwatched episode up to the target; backward (Undo) removes only those after the target up to `previous`.
pub fn history_diff(aired: &[i64], watched: &[i64], previous: Option<i64>, target: i64) -> (Vec<i64>, Vec<i64>) {
    let mut add: Vec<i64> = aired
        .iter()
        .copied()
        .filter(|c| *c <= target && !watched.contains(c))
        .collect();
    let mut remove = vec![];
    if let Some(prev) = previous.filter(|p| *p > target) {
        remove = aired
            .iter()
            .copied()
            .filter(|c| *c > target && *c <= prev && watched.contains(c))
            .collect();
    }
    add.sort_unstable();
    remove.sort_unstable();
    (add, remove)
}

/// Season codes grouped as season → episode numbers, the shape Trakt and Simkl take.
pub fn by_season(codes: &[i64]) -> Vec<(i64, Vec<i64>)> {
    let mut out: Vec<(i64, Vec<i64>)> = vec![];
    let mut sorted = codes.to_vec();
    sorted.sort_unstable();
    for c in sorted {
        let (s, e) = (tv_code::season(c), tv_code::episode(c));
        match out.last_mut() {
            Some((season, eps)) if *season == s => eps.push(e),
            _ => out.push((s, vec![e])),
        }
    }
    out
}

/// Trakt keeps no list status: worked out from history, the watchlist and whether the show ended.
pub fn trakt_status(
    kind: Kind,
    watched_count: i64,
    aired_count: i64,
    ended: bool,
    on_watchlist: bool,
) -> Option<WatchStatus> {
    if kind == Kind::Movie && watched_count > 0 {
        return Some(WatchStatus::Completed);
    }
    if watched_count > 0 && ended && watched_count >= aired_count {
        return Some(WatchStatus::Completed);
    }
    if watched_count > 0 {
        return Some(WatchStatus::Watching);
    }
    on_watchlist.then_some(WatchStatus::PlanToWatch)
}

/// A derived status (Trakt) never overrides a local On hold, Dropped or Rewatching.
pub fn keeps_local_status(local: WatchStatus) -> bool {
    matches!(
        local,
        WatchStatus::OnHold | WatchStatus::Dropped | WatchStatus::Rewatching
    )
}

// MARK: Two-way pull

#[derive(Debug, Clone, PartialEq)]
pub enum Merge {
    /// Both sides agree.
    Same,
    /// The tracker changed later (or nothing changed here since the last sync): take its copy.
    TakeRemote(TrackEntry),
    /// The local copy changed later: send it.
    PushLocal,
}

/// The newer side wins. A tracker that gives no time counts as newer only when nothing changed here since the last
/// sync (iOS `MediaTrackRules.merge`).
pub fn merge(local: &TrackEntry, local_updated_at: i64, last_synced_at: i64, remote: &TrackEntry) -> Merge {
    let mut taken = local.clone();
    taken.progress = remote.progress;
    taken.status = remote.status;
    taken.score = remote.score;
    taken.start_date = remote.start_date;
    taken.finish_date = remote.finish_date;
    taken.private = remote.private;
    if remote.total > 0 {
        taken.total = remote.total;
    }
    if !remote.title.is_empty() {
        taken.title = remote.title.clone();
    }
    if remote.library_id.is_some() {
        taken.library_id = remote.library_id;
    }
    if !remote.remote_url.is_empty() {
        taken.remote_url = remote.remote_url.clone();
    }
    if !taken.differs(local) {
        return if taken.total != local.total || taken.title != local.title {
            Merge::TakeRemote(taken)
        } else {
            Merge::Same
        };
    }
    let remote_time = if remote.remote_updated_at > 0 {
        remote.remote_updated_at
    } else {
        last_synced_at + 1
    };
    let local_changed = local_updated_at > last_synced_at;
    if !local_changed || remote_time >= local_updated_at {
        Merge::TakeRemote(taken)
    } else {
        Merge::PushLocal
    }
}

/// "Tracker is ahead": the furthest tracker progress when it is past what the app has as read/watched, so the UI can
/// offer "AniList says you're at E7. Mark 1–7 watched?". `local` is the furthest local progress in tracker units.
pub fn ahead(tracks: &[TrackEntry], local: f64) -> Option<(i64, f64)> {
    tracks
        .iter()
        .filter(|t| t.progress > local && t.progress > 0.0)
        .max_by(|a, b| a.progress.total_cmp(&b.progress))
        .map(|t| (t.tracker_id, t.progress))
}

/// "AniList says you're at E7. Mark 1–7 watched?" / "… ch 12. Mark 1–12 read?" / "Trakt is at S2E3".
pub fn ahead_message(tracker: TrackerId, kind: Kind, progress: f64) -> String {
    let p = progress as i64;
    let range = if p == 1 { "1".to_string() } else { format!("1–{p}") };
    match kind {
        Kind::Manga => format!("{} says you're at ch {p}. Mark {range} read?", tracker.name()),
        Kind::Anime => format!("{} says you're at E{p}. Mark {range} watched?", tracker.name()),
        Kind::Tv => format!(
            "{} is at {}. Mark everything up to it watched?",
            tracker.name(),
            tv_code::label(p).unwrap_or_else(|| "S1E1".into())
        ),
        Kind::Movie => format!("{} has it as watched. Mark it watched?", tracker.name()),
    }
}

// MARK: Messages

pub fn names(trackers: &[TrackerId]) -> String {
    let names: Vec<&str> = trackers.iter().map(|t| t.name()).collect();
    if names.len() <= 2 {
        names.join(" & ")
    } else {
        format!("{} trackers", names.len())
    }
}

/// "AniList updated · Episode 5", "Trakt & Simkl updated · S1E5", "MyAnimeList updated · Chapter 12 · Completed".
pub fn updated_message(trackers: &[TrackerId], kind: Kind, progress: f64, completed: bool) -> String {
    let p = progress as i64;
    let what = match kind {
        Kind::Manga => format!("Chapter {}", format_number(progress)),
        Kind::Anime => format!("Episode {p}"),
        Kind::Tv => tv_code::label(p).unwrap_or_else(|| "Not started".into()),
        Kind::Movie => "Watched".into(),
    };
    let done = if completed && kind != Kind::Movie {
        " · Completed"
    } else {
        ""
    };
    format!("{} updated · {what}{done}", names(trackers))
}

/// "S1E5" / "Ep 5" / "Ch 12" / "Watched", for chips.
pub fn progress_label(kind: Kind, progress: f64, total: i64) -> String {
    let p = progress as i64;
    match kind {
        Kind::Tv => tv_code::label(p).unwrap_or_else(|| "Not started".into()),
        Kind::Movie => {
            if p >= 1 {
                "Watched".into()
            } else {
                "Not watched".into()
            }
        }
        _ if total > 0 => format!("{}/{total}", format_number(progress)),
        _ => format_number(progress),
    }
}

fn format_number(n: f64) -> String {
    if n.fract() == 0.0 {
        format!("{}", n as i64)
    } else {
        format!("{n}")
    }
}

// MARK: Retry queue

pub const RETRY_BASE_MS: i64 = 30_000;
pub const RETRY_MAX_MS: i64 = 6 * 3_600_000;

/// 30 s, doubling per attempt, at most 6 hours.
pub fn retry_delay(attempts: i64) -> i64 {
    let exponent = (attempts - 1).clamp(0, 20) as u32;
    (RETRY_BASE_MS << exponent).min(RETRY_MAX_MS)
}

#[cfg(test)]
mod tests {
    use super::*;

    fn entry(tracker: TrackerId, progress: f64, total: i64, status: i64) -> TrackEntry {
        TrackEntry {
            tracker_id: tracker.id(),
            progress,
            total,
            status,
            ..Default::default()
        }
    }

    #[test]
    fn manga_forward_only_and_completion() {
        let t = entry(TrackerId::AniList, 5.0, 10, 5);
        assert_eq!(manga_progressed(&t, 4.0, 1), None);
        assert_eq!(manga_progressed(&t, 5.5, 1), None, "5.5 floors to 5: nothing new");
        let r = manga_progressed(&t, 6.0, 7).unwrap();
        assert_eq!((r.progress, r.status, r.start_date), (6.0, 1, 7));
        let done = manga_progressed(&t, 10.0, 9).unwrap();
        assert_eq!((done.status, done.finish_date), (2, 9));
        // MangaUpdates: wish list (1) → reading list (0).
        let mu = manga_progressed(&entry(TrackerId::MangaUpdates, 0.0, 0, 1), 1.0, 1).unwrap();
        assert_eq!(mu.status, 0);
    }

    #[test]
    fn anime_rules() {
        let planning = entry(TrackerId::AniList, 0.0, 12, 5);
        let r = anime_after_watching(&planning, 1, Some(false), 3).unwrap();
        assert_eq!((r.progress, r.status, r.start_date), (1.0, 1, 3));
        let at5 = entry(TrackerId::AniList, 5.0, 12, 1);
        assert_eq!(anime_after_watching(&at5, 4, None, 3), None, "never backwards");
        let last = anime_after_watching(&at5, 12, Some(false), 4).unwrap();
        assert_eq!((last.status, last.finish_date), (2, 4));
        let airing = anime_after_watching(&at5, 12, Some(true), 4).unwrap();
        assert_eq!(airing.status, 1, "an airing show isn't completed");
        let done = entry(TrackerId::AniList, 12.0, 12, 2);
        assert_eq!(anime_after_watching(&done, 12, None, 1), None);
        assert_eq!(anime_after_watching(&done, 1, None, 1).unwrap().status, 6);
        assert_eq!(tracker_episode(12.5, 0), None);
        assert_eq!(tracker_episode(13.0, 12), None);
        assert_eq!(tracker_episode(3.0, 12), Some(3));
    }

    #[test]
    fn tv_codes_and_rules() {
        assert_eq!(tv_code::encode(2, 5), 2005);
        assert_eq!(tv_code::label(2005).as_deref(), Some("S2E5"));
        assert_eq!(tv_code::of(5.0, -1.0), Some(1005));
        assert_eq!(tv_code::of(5.0, 0.0), None);
        assert_eq!(tv_stepped(1001, -1), 0);
        assert_eq!(tv_stepped(2001, -1), 2001);
        let t = entry(TrackerId::Trakt, 1003.0, 0, 1);
        assert_eq!(tv_after_watching(&t, 1002, 1), None);
        assert_eq!(tv_after_watching(&t, 2001, 1).unwrap().progress, 2001.0);
        let ended = entry(TrackerId::Trakt, 1009.0, 1010, 1);
        assert_eq!(tv_after_watching(&ended, 1010, 2).unwrap().status, 2);
        let m = movie_watched(&entry(TrackerId::Simkl, 0.0, 0, 5), 5).unwrap();
        assert_eq!((m.status, m.progress, m.total), (2, 1.0, 1));
        assert!(movie_watched(&m, 6).is_none());
        let (add, remove) = history_diff(&[1001, 1002, 1003], &[1001, 1003], Some(1003), 1002);
        assert_eq!((add, remove), (vec![1002], vec![1003]));
        assert_eq!(by_season(&[2001, 1002, 1001]), vec![(1, vec![1, 2]), (2, vec![1])]);
        assert_eq!(trakt_status(Kind::Tv, 3, 3, true, false), Some(WatchStatus::Completed));
        assert_eq!(trakt_status(Kind::Tv, 0, 3, true, true), Some(WatchStatus::PlanToWatch));
    }

    #[test]
    fn merge_rules() {
        let local = entry(TrackerId::AniList, 3.0, 12, 1);
        let mut remote = local.clone();
        assert_eq!(merge(&local, 10, 10, &remote), Merge::Same);
        remote.progress = 7.0;
        // Nothing changed here since the last sync: the tracker wins even without a time.
        assert!(matches!(merge(&local, 10, 10, &remote), Merge::TakeRemote(t) if t.progress == 7.0));
        // Changed here after the sync and the tracker is older: push.
        remote.remote_updated_at = 15;
        assert_eq!(merge(&local, 20, 10, &remote), Merge::PushLocal);
        remote.remote_updated_at = 25;
        assert!(matches!(merge(&local, 20, 10, &remote), Merge::TakeRemote(_)));
    }

    #[test]
    fn ahead_and_messages() {
        let tracks = [
            entry(TrackerId::AniList, 7.0, 12, 1),
            entry(TrackerId::Kitsu, 5.0, 12, 1),
        ];
        assert_eq!(ahead(&tracks, 4.0), Some((2, 7.0)));
        assert_eq!(ahead(&tracks, 7.0), None);
        assert_eq!(
            ahead_message(TrackerId::AniList, Kind::Anime, 7.0),
            "AniList says you're at E7. Mark 1–7 watched?"
        );
        assert_eq!(
            updated_message(&[TrackerId::Trakt, TrackerId::Simkl], Kind::Tv, 1005.0, false),
            "Trakt & Simkl updated · S1E5"
        );
        assert_eq!(progress_label(Kind::Anime, 5.0, 28), "5/28");
        assert_eq!(retry_delay(1), 30_000);
        assert_eq!(retry_delay(3), 120_000);
        assert_eq!(retry_delay(40), RETRY_MAX_MS);
    }
}
