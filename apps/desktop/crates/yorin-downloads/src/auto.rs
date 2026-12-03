//! Automatic downloads: which new chapters download by themselves (J2K's `shouldDownloadNewChapters`, iOS
//! `AutoDownloadNew`) and which episodes the rolling window keeps downloaded ("keep the next N unwatched episodes").

use std::collections::BTreeSet;

/// The default category's id, as J2K and iOS store it.
pub const DEFAULT_CATEGORY: u32 = 0;

/// Whether a library manga in `categories` (none = the default category) gets its new chapters downloaded.
/// `included` empty means every category; `excluded` wins over `included`. Ids are J2K's strings.
pub fn should_download_new(
    favorite: bool,
    categories: &[u32],
    included: &BTreeSet<String>,
    excluded: &BTreeSet<String>,
) -> bool {
    if !favorite {
        return false;
    }
    let ids: Vec<String> = if categories.is_empty() {
        vec![DEFAULT_CATEGORY.to_string()]
    } else {
        categories.iter().map(u32::to_string).collect()
    };
    if ids.iter().any(|id| excluded.contains(id)) {
        return false;
    }
    included.is_empty() || ids.iter().any(|id| included.contains(id))
}

/// An episode as the rolling window sees it.
#[derive(Debug, Clone, Copy, PartialEq)]
pub struct EpisodeSlot {
    pub id: i64,
    pub season: f64,
    pub number: f64,
    pub seen: bool,
}

/// The next `count` unwatched episodes after the last watched one (from the start when none was watched), in
/// season and episode order. Specials (season 0) only count when the show has nothing else.
pub fn rolling_selection(episodes: &[EpisodeSlot], count: usize) -> Vec<i64> {
    if count == 0 {
        return vec![];
    }
    let has_regular = episodes.iter().any(|e| e.season != 0.0);
    let mut list: Vec<&EpisodeSlot> = episodes.iter().filter(|e| !has_regular || e.season != 0.0).collect();
    list.sort_by(|a, b| a.season.total_cmp(&b.season).then(a.number.total_cmp(&b.number)));
    let start = list.iter().rposition(|e| e.seen).map(|i| i + 1).unwrap_or(0);
    list[start..]
        .iter()
        .filter(|e| !e.seen)
        .take(count)
        .map(|e| e.id)
        .collect()
}

/// The window for one title: its own setting (`Some(0)` is off for this title), else the global default when
/// rolling downloads are on.
pub fn rolling_count(per_title: Option<u32>, enabled: bool, default_count: u32) -> u32 {
    match per_title {
        Some(n) => n,
        None if enabled => default_count,
        None => 0,
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn set(ids: &[&str]) -> BTreeSet<String> {
        ids.iter().map(|s| s.to_string()).collect()
    }

    #[test]
    fn new_chapters_follow_the_categories() {
        // `AutoDownloadTests` on iOS: not in the library → never; no categories = default (0).
        assert!(!should_download_new(false, &[], &set(&[]), &set(&[])));
        assert!(should_download_new(true, &[], &set(&[]), &set(&[])));
        assert!(should_download_new(true, &[], &set(&["0"]), &set(&[])));
        assert!(!should_download_new(true, &[], &set(&["3"]), &set(&[])));
        assert!(should_download_new(true, &[3, 4], &set(&["4"]), &set(&[])));
        // Excluded wins.
        assert!(!should_download_new(true, &[3, 4], &set(&["4"]), &set(&["3"])));
        assert!(!should_download_new(true, &[], &set(&[]), &set(&["0"])));
    }

    fn ep(id: i64, season: f64, number: f64, seen: bool) -> EpisodeSlot {
        EpisodeSlot {
            id,
            season,
            number,
            seen,
        }
    }

    #[test]
    fn rolling_window_follows_the_last_watched_episode() {
        let eps = [
            ep(3, 1.0, 3.0, false),
            ep(1, 1.0, 1.0, false),
            ep(2, 1.0, 2.0, true),
            ep(4, 1.0, 4.0, false),
            ep(5, 2.0, 1.0, false),
            ep(9, 0.0, 1.0, false),
        ];
        assert_eq!(rolling_selection(&eps, 2), vec![3, 4]);
        assert_eq!(rolling_selection(&eps, 5), vec![3, 4, 5]);
        assert_eq!(rolling_selection(&eps, 0), Vec::<i64>::new());
        // Nothing watched: from the start. Everything watched: nothing.
        let fresh = [ep(1, 1.0, 1.0, false), ep(2, 1.0, 2.0, false)];
        assert_eq!(rolling_selection(&fresh, 1), vec![1]);
        let done = [ep(1, 1.0, 1.0, true), ep(2, 1.0, 2.0, true)];
        assert!(rolling_selection(&done, 2).is_empty());
        // Only specials: they count.
        let specials = [ep(7, 0.0, 1.0, false), ep(8, 0.0, 2.0, false)];
        assert_eq!(rolling_selection(&specials, 1), vec![7]);
    }

    #[test]
    fn per_title_setting_wins() {
        assert_eq!(rolling_count(None, false, 2), 0);
        assert_eq!(rolling_count(None, true, 2), 2);
        assert_eq!(rolling_count(Some(0), true, 2), 0);
        assert_eq!(rolling_count(Some(4), false, 2), 4);
    }
}
