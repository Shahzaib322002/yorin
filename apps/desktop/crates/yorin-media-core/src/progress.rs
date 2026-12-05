//! When to save playback progress, when an episode counts as watched, where to resume and what plays next
//! (iOS `WatchProgressPolicy.swift`, `NextEpisodeRule`, `ProgressWriteThrottle`).

pub const DEFAULT_WATCHED_THRESHOLD: f64 = 0.90;
/// An ending that starts at or after this fraction of the runtime marks the episode watched once reached.
pub const ENDING_COUNTS_FROM: f64 = 0.7;
/// Saved positions at or below this are not offered for resume.
pub const RESUME_FLOOR_MS: i64 = 30_000;

/// Jump guard: rejects a negative position, a position past the end (+5 s slack, when the duration is known), and a
/// forward jump larger than `elapsed × 4 + 10 s` that was not a user seek. Backward moves are always accepted.
pub fn should_persist(
    position_ms: i64,
    last_good_ms: i64,
    elapsed_ms: i64,
    duration_ms: i64,
    user_seeked: bool,
) -> bool {
    if position_ms < 0 {
        return false;
    }
    if duration_ms > 0 && position_ms > duration_ms + 5000 {
        return false;
    }
    if !user_seeked && position_ms - last_good_ms > elapsed_ms.max(0) * 4 + 10_000 {
        return false;
    }
    true
}

/// Watched at `threshold` of the runtime, or once the ending starts if that ending begins at ≥ 70 %.
pub fn is_watched(position_ms: i64, duration_ms: i64, ending_start_ms: Option<i64>, threshold: f64) -> bool {
    if duration_ms <= 0 {
        return false;
    }
    if let Some(ed) = ending_start_ms {
        if ed as f64 >= duration_ms as f64 * ENDING_COUNTS_FROM && position_ms >= ed {
            return true;
        }
    }
    position_ms as f64 >= duration_ms as f64 * threshold
}

/// The position to resume from: the saved one when it is past 30 s and the episode is not watched, else 0.
pub fn resume_position(saved_ms: i64, duration_ms: i64, ending_start_ms: Option<i64>, threshold: f64) -> i64 {
    if saved_ms <= RESUME_FLOOR_MS {
        return 0;
    }
    if is_watched(saved_ms, duration_ms, ending_start_ms, threshold) {
        0
    } else {
        saved_ms
    }
}

/// One progress write the player sent, as the store takes it.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct AcceptedProgress {
    pub position_ms: i64,
    /// 0 when the player didn't know the runtime (the stored one is kept).
    pub duration_ms: i64,
    pub seen: bool,
}

/// The store's side of a progress write (iOS `PlayerModel.persistProgress`): `None` drops it (a position that isn't
/// a number, or past the end of a known runtime). The episode becomes seen only when the player itself crossed the
/// watched line on a real engine position (`player_watched`, iOS `markSeen`) **and** the rule agrees with a known
/// runtime: a close, pause or hand-over write alone never makes an episode watched. A seen episode stays seen.
pub fn accept_progress(
    position_ms: f64,
    duration_ms: f64,
    ending_start_ms: Option<i64>,
    threshold: f64,
    already_seen: bool,
    player_watched: bool,
) -> Option<AcceptedProgress> {
    if !position_ms.is_finite() || position_ms < 0.0 {
        return None;
    }
    let position = position_ms.round() as i64;
    let duration = if duration_ms.is_finite() && duration_ms > 0.0 {
        duration_ms.round() as i64
    } else {
        0
    };
    if duration > 0 && position > duration + 5000 {
        return None;
    }
    let seen = already_seen || (player_watched && is_watched(position, duration, ending_start_ms, threshold));
    Some(AcceptedProgress {
        position_ms: position,
        duration_ms: duration,
        seen,
    })
}

/// An episode as far as "what plays next" is concerned.
#[derive(Debug, Clone, PartialEq)]
pub struct EpisodeCandidate {
    pub id: String,
    pub number: f64,
    pub playable: bool,
    pub filler: bool,
}

/// The next playable episode after `current_id` by number (ties keep list order). With `skip_filler`, filler is
/// passed over unless only filler remains, in which case the first playable one is returned.
pub fn next_episode<'a>(
    current_id: &str,
    episodes: &'a [EpisodeCandidate],
    skip_filler: bool,
) -> Option<&'a EpisodeCandidate> {
    let mut ordered: Vec<&EpisodeCandidate> = episodes.iter().collect();
    ordered.sort_by(|a, b| a.number.partial_cmp(&b.number).unwrap_or(std::cmp::Ordering::Equal));
    let index = ordered.iter().position(|e| e.id == current_id)?;
    let following: Vec<&EpisodeCandidate> = ordered[index + 1..].iter().copied().filter(|e| e.playable).collect();
    if skip_filler {
        if let Some(canon) = following.iter().find(|e| !e.filler) {
            return Some(canon);
        }
    }
    following.first().copied()
}

/// Why progress is written now (the player's write points).
#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash)]
pub enum WriteReason {
    /// The periodic tick (throttled to one write per interval).
    Tick,
    Pause,
    Seek,
    Close,
    /// The watched threshold was crossed.
    Threshold,
    EpisodeChange,
}

impl WriteReason {
    pub fn parse(raw: &str) -> Option<Self> {
        Some(match raw {
            "tick" => Self::Tick,
            "pause" => Self::Pause,
            "seek" => Self::Seek,
            "close" => Self::Close,
            "threshold" => Self::Threshold,
            "episode" | "episodeChange" => Self::EpisodeChange,
            _ => return None,
        })
    }

    /// Every reason but the tick writes at once.
    pub fn forces(self) -> bool {
        self != Self::Tick
    }
}

/// At most one write per `interval_ms` for ticks; every other reason writes at once (iOS `ProgressWriteThrottle`,
/// interval 10 s in the player).
#[derive(Debug, Clone)]
pub struct ProgressWriteThrottle {
    pub interval_ms: i64,
    last_write_ms: Option<i64>,
}

impl Default for ProgressWriteThrottle {
    fn default() -> Self {
        Self::new(10_000)
    }
}

impl ProgressWriteThrottle {
    pub fn new(interval_ms: i64) -> Self {
        Self {
            interval_ms,
            last_write_ms: None,
        }
    }

    /// Whether a report at `now_ms` for `reason` is written now. Records the write when it is.
    pub fn should_write(&mut self, now_ms: i64, reason: WriteReason) -> bool {
        let due = match self.last_write_ms {
            _ if reason.forces() => true,
            None => true,
            Some(last) => {
                let elapsed = now_ms - last;
                elapsed >= self.interval_ms || elapsed < 0
            }
        };
        if due {
            self.last_write_ms = Some(now_ms);
        }
        due
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    const MOVIE_MS: f64 = 2.0 * 3600.0 * 1000.0;
    const T: f64 = DEFAULT_WATCHED_THRESHOLD;

    /// Up next across seasons, with the key `media_play` builds (`max(season, 0) × 10 000 + number`): a Lost-like
    /// show (S1 24 episodes, S2 3, specials) never jumps from S1·E1 to S2·E1, and never offers a special after a
    /// regular episode.
    #[test]
    fn next_episode_stays_in_the_season() {
        let mut list = Vec::new();
        for (season, count) in [(2.0, 3), (0.0, 2), (1.0, 24)] {
            for n in 1..=count {
                list.push(EpisodeCandidate {
                    id: format!("S{season}E{n}"),
                    number: f64::max(season, 0.0) * 10_000.0 + n as f64,
                    playable: true,
                    filler: false,
                });
            }
        }
        let next = |id: &str| next_episode(id, &list, false).map(|e| e.id.clone());
        assert_eq!(next("S1E1").as_deref(), Some("S1E2"));
        assert_eq!(next("S2E1").as_deref(), Some("S2E2"));
        assert_eq!(next("S1E24").as_deref(), Some("S2E1"));
        assert_eq!(next("S2E3"), None);
        assert_eq!(next("S0E1").as_deref(), Some("S0E2"));
        assert_eq!(next("S0E2").as_deref(), Some("S1E1"));
    }

    /// The desktop bug: five minutes into a movie, the close write claimed the end (the player extrapolated its
    /// position from a stale tick and clamped it to the runtime) and the store marked the movie watched.
    #[test]
    fn a_close_write_at_the_end_does_not_mark_watched_unless_the_player_saw_it() {
        let w = accept_progress(MOVIE_MS, MOVIE_MS, None, T, false, false).unwrap();
        assert!(!w.seen);
        let w = accept_progress(300_000.0, MOVIE_MS, None, T, false, false).unwrap();
        assert_eq!((w.position_ms, w.seen), (300_000, false));
    }

    #[test]
    fn the_player_flag_needs_a_known_runtime_and_the_rule() {
        // Unknown runtime (0, NaN, infinite: a live HLS window, mpv before metadata): never watched, runtime kept.
        for d in [0.0, f64::NAN, f64::INFINITY, -1.0] {
            let w = accept_progress(300_000.0, d, None, T, false, true).unwrap();
            assert_eq!((w.duration_ms, w.seen), (0, false), "{d}");
        }
        // The flag alone isn't enough: 5 min of 2 h.
        assert!(!accept_progress(300_000.0, MOVIE_MS, None, T, false, true).unwrap().seen);
        // Both: watched.
        assert!(
            accept_progress(MOVIE_MS * 0.95, MOVIE_MS, None, T, false, true)
                .unwrap()
                .seen
        );
        // Seen stays seen.
        assert!(accept_progress(10_000.0, MOVIE_MS, None, T, true, false).unwrap().seen);
    }

    #[test]
    fn garbage_positions_are_dropped() {
        assert!(accept_progress(f64::NAN, MOVIE_MS, None, T, false, false).is_none());
        assert!(accept_progress(-5.0, MOVIE_MS, None, T, false, false).is_none());
        assert!(accept_progress(MOVIE_MS + 6000.0, MOVIE_MS, None, T, false, true).is_none());
        // Seconds sent where milliseconds belong read as 300 ms: never watched.
        assert!(!accept_progress(300.0, MOVIE_MS, None, T, false, true).unwrap().seen);
    }
}
