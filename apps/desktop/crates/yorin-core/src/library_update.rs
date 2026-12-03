//! Which library titles an update checks, and when a title is next due: the Android app's rules, ported 1:1 so the
//! desktop and the phone agree.
//!
//! - [`skip_reason`]: `apps/android/app/src/main/java/mihon/feature/updatepreview/LibraryUpdateDecision.kt`
//!   (categories, "only fetch once", and the "Skip updating entries" restrictions with the phone's defaults,
//!   `LibraryPreferences.autoUpdateMangaRestrictions`).
//! - [`with_fetch_interval`], [`ReleaseSchedule`], [`ReleasePattern`] ("Smart update" / "Predict next release time"):
//!   `apps/android/domain/src/main/java/tachiyomi/domain/manga/interactor/FetchInterval.kt`, `ReleaseSchedule.kt`
//!   and `ReleasePattern.kt`. A title's fetch interval is estimated from its chapters' release days (or set by the user
//!   as a negative number of days); an update skips it until its next expected release.
//!
//! Dates are calendar days in the user's time zone ([`Zone`]); times are ms since the epoch.

use std::collections::{BTreeMap, BTreeSet};

use chrono::{Datelike, NaiveDate, TimeDelta, TimeZone, Weekday};

// ── the decision ────────────────────────────────────────────────────────────────────────────

/// The source's "completed" status (`SManga.COMPLETED`).
pub const STATUS_COMPLETED: i32 = 2;
/// `UpdateStrategy.ONLY_FETCH_ONCE`.
pub const ONLY_FETCH_ONCE: i32 = 1;
/// The longest a fetch interval gets, in days (`FetchInterval.MAX_INTERVAL`).
pub const MAX_INTERVAL: i32 = 28;

/// Why an update leaves a title out, in the order the checks run.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash)]
pub enum SkipReason {
    ExcludedCategory,
    NotIncludedCategory,
    OnlyFetchOnce,
    Completed,
    TrackerFinished,
    HasUnread,
    NotStarted,
    OutsideReleasePeriod,
}

impl SkipReason {
    /// The phone's wording (`skipped_reason_*`, `update_preview_reason_*`).
    pub fn label(self) -> &'static str {
        match self {
            SkipReason::ExcludedCategory => "In a category excluded from updates",
            SkipReason::NotIncludedCategory => "Not in a category picked for updates",
            SkipReason::OnlyFetchOnce => "Skipped because series does not require updates",
            SkipReason::Completed => "Skipped because series is complete",
            SkipReason::TrackerFinished => "Skipped because it is completed or dropped on a tracker",
            SkipReason::HasUnread => "Skipped because there are unread chapters",
            SkipReason::NotStarted => "Skipped because no chapters are read",
            SkipReason::OutsideReleasePeriod => "Skipped because no release was expected today",
        }
    }

    /// Left out by the category settings rather than skipped (the phone doesn't count these as skipped).
    pub fn by_category(self) -> bool {
        matches!(self, SkipReason::ExcludedCategory | SkipReason::NotIncludedCategory)
    }
}

/// "Skip updating entries" (`library_update_manga_restriction`).
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct Restrictions {
    /// "Skip entries with unread chapter(s)" (`manga_fully_read`).
    pub has_unread: bool,
    /// "Skip entries with "Completed" status" (`manga_ongoing`).
    pub completed: bool,
    /// "Skip unstarted entries" (`manga_started`).
    pub not_started: bool,
    /// "Predict next release time" (`manga_outside_release_period`): smart update.
    pub outside_release_period: bool,
    /// Completed or dropped on a tracker (`manga_tracker_finished`).
    pub tracker_finished: bool,
}

impl Default for Restrictions {
    /// The phone's defaults: everything but the tracker rule.
    fn default() -> Self {
        Self {
            has_unread: true,
            completed: true,
            not_started: true,
            outside_release_period: true,
            tracker_finished: false,
        }
    }
}

impl Restrictions {
    pub const NONE: Restrictions = Restrictions {
        has_unread: false,
        completed: false,
        not_started: false,
        outside_release_period: false,
        tracker_finished: false,
    };
}

/// What a full update applies; the categories are empty when one category is updated (`UpdateRules`).
#[derive(Debug, Clone, PartialEq)]
pub struct UpdateRules {
    pub included: BTreeSet<i64>,
    pub excluded: BTreeSet<i64>,
    pub restrictions: Restrictions,
    /// The end of the fetch window ([`window`]): a title expected later than this is skipped.
    pub window_end: i64,
}

impl UpdateRules {
    /// "Update everything": no category settings, no restrictions.
    pub fn everything() -> Self {
        Self {
            included: BTreeSet::new(),
            excluded: BTreeSet::new(),
            restrictions: Restrictions::NONE,
            window_end: i64::MAX,
        }
    }
}

/// One library title as the decision sees it (`LibraryManga`).
#[derive(Debug, Clone, Default, PartialEq)]
pub struct Candidate {
    /// Its categories; a title in none is in the default category `0`.
    pub categories: Vec<i64>,
    pub update_strategy: i32,
    pub status: i32,
    pub total_chapters: u32,
    pub unread: u32,
    pub read: u32,
    /// When the next release is expected (ms), once worked out.
    pub next_update: Option<i64>,
    /// Completed or dropped on one of its trackers.
    pub tracker_finished: bool,
}

/// Why `c` is skipped, or `None` when it is checked (`LibraryUpdateDecision.skipReason`).
pub fn skip_reason(c: &Candidate, rules: &UpdateRules) -> Option<SkipReason> {
    let r = &rules.restrictions;
    let default = [0i64];
    let cats: &[i64] = if c.categories.is_empty() {
        &default
    } else {
        &c.categories
    };
    if cats.iter().any(|id| rules.excluded.contains(id)) {
        Some(SkipReason::ExcludedCategory)
    } else if !rules.included.is_empty() && !cats.iter().any(|id| rules.included.contains(id)) {
        Some(SkipReason::NotIncludedCategory)
    } else if c.update_strategy == ONLY_FETCH_ONCE && c.total_chapters > 0 {
        Some(SkipReason::OnlyFetchOnce)
    } else if r.completed && c.status == STATUS_COMPLETED {
        Some(SkipReason::Completed)
    } else if r.tracker_finished && c.tracker_finished {
        Some(SkipReason::TrackerFinished)
    } else if r.has_unread && c.unread != 0 {
        Some(SkipReason::HasUnread)
    } else if r.not_started && c.total_chapters > 0 && c.read == 0 {
        Some(SkipReason::NotStarted)
    } else if r.outside_release_period && c.next_update.is_some_and(|n| n > rules.window_end) {
        Some(SkipReason::OutsideReleasePeriod)
    } else {
        None
    }
}

// ── time zone ───────────────────────────────────────────────────────────────────────────────

/// Calendar days in the user's time zone. Any `chrono::TimeZone` is one (`Local` in the app, `Utc` in tests).
pub trait Zone {
    fn date_of(&self, ms: i64) -> NaiveDate;
    /// The first moment of `day` (ms).
    fn start_of(&self, day: NaiveDate) -> i64;
}

impl<T: TimeZone> Zone for T {
    fn date_of(&self, ms: i64) -> NaiveDate {
        self.timestamp_millis_opt(ms)
            .earliest()
            .map(|t| t.date_naive())
            .unwrap_or_default()
    }

    fn start_of(&self, day: NaiveDate) -> i64 {
        // Midnight can fall in a DST gap: the first hour that exists.
        (0..4)
            .filter_map(|h| day.and_hms_opt(h, 0, 0))
            .find_map(|t| self.from_local_datetime(&t).earliest())
            .map(|t| t.timestamp_millis())
            .unwrap_or_else(|| {
                day.and_hms_opt(0, 0, 0)
                    .unwrap_or_default()
                    .and_utc()
                    .timestamp_millis()
            })
    }
}

/// The days around `today` an expected release still counts as due (`FetchInterval.getWindow`): from the start of
/// yesterday to the start of tomorrow.
pub fn window(today: NaiveDate, zone: &impl Zone) -> (i64, i64) {
    (zone.start_of(add(today, -1)), zone.start_of(add(today, 1)))
}

// ── fetch interval ──────────────────────────────────────────────────────────────────────────

/// A title's schedule as stored: `fetch_interval` 0 = not worked out yet, > 0 = estimated days, < 0 = set by the user.
#[derive(Debug, Clone, Copy, Default, PartialEq, Eq)]
pub struct Schedule {
    pub fetch_interval: i32,
    pub next_update: Option<i64>,
}

/// The fetch interval and the next time to check a title (`FetchInterval.withFetchInterval`). `chapters` are its
/// chapters' (upload, fetch) times, `last_changed` when its chapter list last changed, `found_release` whether the
/// check that led here found new chapters.
pub fn with_fetch_interval(
    current: Schedule,
    chapters: &[(i64, i64)],
    last_changed: Option<i64>,
    now: i64,
    zone: &impl Zone,
    found_release: bool,
) -> Schedule {
    let today = zone.date_of(now);
    let (start, end) = window(today, zone);
    let schedule = if current.fetch_interval < 0 {
        // The check that found a release is the entry's last update.
        let last = if found_release {
            Some(today)
        } else {
            last_changed.map(|t| zone.date_of(t))
        };
        ReleaseSchedule::fixed(-current.fetch_interval, last.unwrap_or(today))
    } else {
        let days: Vec<(Option<NaiveDate>, NaiveDate)> = chapters
            .iter()
            .map(|&(upload, fetch)| ((upload > 0).then(|| zone.date_of(upload)), zone.date_of(fetch)))
            .collect();
        ReleaseSchedule::estimate(&days, today)
    };
    let expected = current.next_update;
    // A release on or after the expected day means the next one is counted from it instead.
    let awaiting = expected
        .is_some_and(|e| (start..=end + 1).contains(&e) && schedule.last_release.is_none_or(|r| r < zone.date_of(e)));
    let next = if found_release {
        zone.start_of(schedule.next_check_after_release(today))
    } else if awaiting {
        expected.unwrap_or_default()
    } else {
        zone.start_of(schedule.next_check(today))
    };
    Schedule {
        fetch_interval: if current.fetch_interval < 0 {
            current.fetch_interval
        } else {
            schedule.interval
        },
        next_update: Some(next),
    }
}

// ── release schedule ────────────────────────────────────────────────────────────────────────

const DEFAULT_INTERVAL: i32 = 7;
const HIATUS_CYCLES: i32 = 4;
const MIN_RELEASES: usize = 3;
const FEW_CHAPTERS: usize = 8;
const FEW_CHAPTERS_RELEASES: usize = 3;
const RECENT_RELEASES: usize = 10;
const PHASE_RELEASES: usize = 5;

fn add(d: NaiveDate, days: i32) -> NaiveDate {
    d.checked_add_signed(TimeDelta::days(days as i64)).unwrap_or(d)
}

fn days_until(from: NaiveDate, to: NaiveDate) -> i32 {
    (to - from).num_days() as i32
}

fn median(list: &[i32]) -> i32 {
    let mut v = list.to_vec();
    v.sort_unstable();
    v[(v.len() - 1) / 2]
}

/// How often a title releases, and so when to check it for the next release.
#[derive(Debug, Clone, PartialEq)]
pub struct ReleaseSchedule {
    /// Days between releases, which is what the fetch interval shows.
    pub interval: i32,
    /// The most recent release day, which the next ones are counted from.
    pub last_release: Option<NaiveDate>,
    pub pattern: ReleasePattern,
    /// Days past the expected day a release can still come, from how late recent ones were.
    pub lateness: i32,
    /// Whether checks spread out once releases stop coming, which a schedule set by the user doesn't.
    pub backs_off: bool,
    /// Lengths in days of earlier breaks in releases, which a break like a season's end is expected to last again.
    pub past_breaks: Vec<i32>,
}

impl ReleaseSchedule {
    /// The next day to check for a release, as of `today`. Today counts, so a due release keeps being checked for.
    pub fn next_check(&self, today: NaiveDate) -> NaiveDate {
        let anchor = self.last_release.unwrap_or(today);
        let since = days_until(anchor, today);
        let on_break = self.backs_off && since > self.interval * HIATUS_CYCLES;
        // Around when earlier breaks ended, this one likely ends too, so the schedule is followed again.
        if on_break
            && !self
                .past_breaks
                .iter()
                .any(|b| (b - self.interval..=b + self.interval).contains(&since))
        {
            // Past a few missed releases the schedule no longer holds, so checks spread out until it resumes.
            let backed_off = self.back_off(since);
            let next = add(anchor, ceil_div(since, backed_off) * backed_off);
            let break_end = self
                .past_breaks
                .iter()
                .map(|b| add(anchor, b - self.interval))
                .filter(|d| *d > today)
                .min();
            return next.min(break_end.unwrap_or(next));
        }
        let due = self.pattern.next_after(self.pattern.nearest(anchor));
        if today >= due && today <= add(due, self.lateness) {
            return today;
        }
        self.first_from(due, |d| d >= today).min(add(today, MAX_INTERVAL))
    }

    /// The next day to check after a check `today` found a release. The release is dated by its newest chapter,
    /// since a check can turn up one that came out on an earlier day; it stands in for the expected day nearest to
    /// it, so an early, late or extra release leaves the schedule in place.
    pub fn next_check_after_release(&self, today: NaiveDate) -> NaiveDate {
        let release = self.last_release.map_or(today, |r| r.min(today));
        // What was found is out already, so checking again today would only find it again.
        let next = self.pattern.next_after(self.pattern.nearest(release));
        self.first_from(next, |d| d > today).min(add(today, MAX_INTERVAL))
    }

    /// The first expected day from `start` (on) that passes `ok`.
    fn first_from(&self, start: NaiveDate, ok: impl Fn(NaiveDate) -> bool) -> NaiveDate {
        let mut d = start;
        // Every pattern moves forward each step; the bound only guards against a broken one.
        for _ in 0..100_000 {
            if ok(d) {
                return d;
            }
            d = self.pattern.next_after(d);
        }
        d
    }

    fn back_off(&self, since: i32) -> i32 {
        let mut b = self.interval;
        while b < MAX_INTERVAL && since > b * HIATUS_CYCLES {
            b *= 2;
        }
        b.min(MAX_INTERVAL)
    }

    /// A schedule the user set to every `interval` days, counted from `last_release`.
    pub fn fixed(interval: i32, last_release: NaiveDate) -> Self {
        Self {
            interval,
            last_release: Some(last_release),
            pattern: ReleasePattern::EveryDays {
                days: interval,
                on_schedule: last_release,
            },
            lateness: 0,
            backs_off: false,
            past_breaks: vec![],
        }
    }

    /// Estimates the schedule from the recent release days of `chapters` (upload day if known, fetch day), by upload
    /// date or else fetch date.
    pub fn estimate(chapters: &[(Option<NaiveDate>, NaiveDate)], today: NaiveDate) -> Self {
        let recent = if chapters.len() <= FEW_CHAPTERS {
            FEW_CHAPTERS_RELEASES
        } else {
            RECENT_RELEASES
        };
        // Sources that date chapters ahead of their release would otherwise pull the schedule into the future.
        let latest = add(today, 1);
        let release_days = |dates: &mut dyn Iterator<Item = NaiveDate>| -> Vec<NaiveDate> {
            let set: BTreeSet<NaiveDate> = dates.filter(|d| *d <= latest).collect();
            set.into_iter().rev().collect()
        };
        let uploads = release_days(&mut chapters.iter().filter_map(|c| c.0));
        let fetches = release_days(&mut chapters.iter().map(|c| c.1));
        let history = if uploads.len() >= MIN_RELEASES {
            uploads
        } else if fetches.len() >= MIN_RELEASES {
            fetches
        } else {
            let last = uploads.first().or(fetches.first()).copied();
            return Self {
                interval: DEFAULT_INTERVAL,
                last_release: last,
                pattern: ReleasePattern::EveryDays {
                    days: DEFAULT_INTERVAL,
                    on_schedule: last.unwrap_or(today),
                },
                lateness: 0,
                backs_off: true,
                past_breaks: vec![],
            };
        };
        let days: Vec<NaiveDate> = history.iter().take(recent).copied().collect();
        let mut gaps: Vec<i32> = days.windows(2).map(|w| days_until(w[1], w[0])).collect();
        gaps.sort_unstable();
        let median_gap = gaps[(gaps.len() - 1) / 2];
        let detected = ReleasePattern::detect(&days, &history, median_gap);
        // Within a batch releases are a day apart, but it's the batches that come every so often.
        let interval = match &detected {
            Some(ReleasePattern::Batches { every, .. }) => *every,
            _ => median_gap,
        }
        .clamp(1, MAX_INTERVAL);
        let phase_days: Vec<NaiveDate> = days.iter().take(PHASE_RELEASES).copied().collect();
        Self {
            interval,
            last_release: days.first().copied(),
            pattern: detected.unwrap_or(ReleasePattern::EveryDays {
                days: interval,
                on_schedule: median_phase(&phase_days, interval),
            }),
            lateness: (gaps[gaps.len() - 1] - interval).clamp(0, interval / 2),
            backs_off: true,
            past_breaks: history
                .windows(2)
                .map(|w| days_until(w[1], w[0]))
                .filter(|g| *g > interval * HIATUS_CYCLES)
                .collect(),
        }
    }
}

fn ceil_div(a: i32, b: i32) -> i32 {
    -((-a).div_euclid(b))
}

/// The release in `days`, newest first, that the others land closest to in step with `interval`, so one early or
/// late release doesn't shift the schedule. Ties go to the newest, which follows a schedule that moved.
fn median_phase(days: &[NaiveDate], interval: i32) -> NaiveDate {
    let offset = |from: NaiveDate, to: NaiveDate| {
        let m = days_until(from, to).rem_euclid(interval);
        m.min(interval - m)
    };
    let mut phase = days[0];
    let mut best = i32::MAX;
    for &candidate in days {
        let total: i32 = days.iter().map(|d| offset(candidate, *d)).sum();
        if total < best {
            best = total;
            phase = candidate;
        }
    }
    let on_phase = days.iter().filter(|d| offset(phase, **d) == 0).count();
    if on_phase * 5 >= days.len() * 3 {
        phase
    } else {
        days[0]
    }
}

// ── release pattern ─────────────────────────────────────────────────────────────────────────

/// `WeekdayOfMonth::week` for the last week of the month.
pub const LAST_WEEK: i32 = -1;

const PATTERN_MIN_RELEASES: usize = 4;
const MAX_WEEKDAYS: usize = 3;
const COVERAGE: f64 = 0.8;
const DAY_OF_MONTH_TOLERANCE: u32 = 3;
const BATCH_HISTORY: usize = 40;
const BATCH_GAP: i32 = 2;
const BATCHES: usize = 6;
const MIN_BATCHES: usize = 3;

/// The days a title is expected to release on.
#[derive(Debug, Clone, PartialEq)]
pub enum ReleasePattern {
    /// Every `days` days, in step with `on_schedule`.
    EveryDays { days: i32, on_schedule: NaiveDate },
    /// A few fixed weekdays.
    Weekdays(BTreeSet<u32>),
    /// `length` days in a row, every `every` days in step with `on_schedule`.
    Batches {
        every: i32,
        on_schedule: NaiveDate,
        length: i32,
    },
    /// These days of every month, or a month's last day for those past it.
    DaysOfMonth(BTreeSet<u32>),
    /// This weekday of the `week`th week of every month, or its last week for [`LAST_WEEK`].
    WeekdayOfMonth { week: i32, weekday: Weekday },
}

fn first_of_month(d: NaiveDate) -> NaiveDate {
    d.with_day(1).unwrap_or(d)
}

fn next_month(first: NaiveDate) -> NaiveDate {
    first.checked_add_months(chrono::Months::new(1)).unwrap_or(first)
}

fn previous_month(first: NaiveDate) -> NaiveDate {
    first.checked_sub_months(chrono::Months::new(1)).unwrap_or(first)
}

fn last_of_month(d: NaiveDate) -> NaiveDate {
    add(next_month(first_of_month(d)), -1)
}

fn weekday_no(d: NaiveDate) -> u32 {
    d.weekday().number_from_monday()
}

impl ReleasePattern {
    /// The first expected release day after `date`.
    pub fn next_after(&self, date: NaiveDate) -> NaiveDate {
        match self {
            ReleasePattern::EveryDays { days, on_schedule } => {
                add(date, days - days_until(*on_schedule, date).rem_euclid(*days))
            }
            ReleasePattern::Weekdays(set) => {
                let mut d = add(date, 1);
                while !set.contains(&weekday_no(d)) {
                    d = add(d, 1);
                }
                d
            }
            ReleasePattern::Batches {
                every,
                on_schedule,
                length,
            } => {
                let offset = days_until(*on_schedule, date).rem_euclid(*every);
                add(date, if offset + 1 < *length { 1 } else { every - offset })
            }
            _ => {
                let mut month = first_of_month(date);
                loop {
                    let mut days = self.days_in(month);
                    days.sort();
                    if let Some(d) = days.into_iter().find(|d| *d > date) {
                        return d;
                    }
                    month = next_month(month);
                }
            }
        }
    }

    /// The last expected release day before `date`.
    pub fn previous_before(&self, date: NaiveDate) -> NaiveDate {
        match self {
            ReleasePattern::EveryDays { days, on_schedule } => {
                add(date, -((days_until(*on_schedule, date) - 1).rem_euclid(*days) + 1))
            }
            ReleasePattern::Weekdays(set) => {
                let mut d = add(date, -1);
                while !set.contains(&weekday_no(d)) {
                    d = add(d, -1);
                }
                d
            }
            ReleasePattern::Batches {
                every,
                on_schedule,
                length,
            } => {
                let before = add(date, -1);
                let offset = days_until(*on_schedule, before).rem_euclid(*every);
                add(before, -(offset - length + 1).max(0))
            }
            _ => {
                let mut month = first_of_month(date);
                loop {
                    let mut days = self.days_in(month);
                    days.sort();
                    if let Some(d) = days.into_iter().rev().find(|d| *d < date) {
                        return d;
                    }
                    month = previous_month(month);
                }
            }
        }
    }

    /// The expected release day closest to `date`, which a release on `date` stands in for.
    pub fn nearest(&self, date: NaiveDate) -> NaiveDate {
        // Release days are a day or two apart, so a release between them is more likely an extra than an early one.
        if matches!(self, ReleasePattern::Weekdays(_)) {
            return date;
        }
        let before = self.previous_before(add(date, 1));
        let after = self.next_after(add(date, -1));
        // A release halfway between is taken as late, so the next check comes sooner.
        if days_until(before, date) <= days_until(date, after) {
            before
        } else {
            after
        }
    }

    /// The release days of a monthly pattern in the month starting on `first`.
    fn days_in(&self, first: NaiveDate) -> Vec<NaiveDate> {
        match self {
            ReleasePattern::DaysOfMonth(days) => {
                let last = last_of_month(first).day();
                let set: BTreeSet<NaiveDate> = days.iter().map(|d| add(first, (*d).min(last) as i32 - 1)).collect();
                set.into_iter().collect()
            }
            ReleasePattern::WeekdayOfMonth { week, weekday } => {
                let want = weekday.number_from_monday() as i32;
                if *week == LAST_WEEK {
                    let last = last_of_month(first);
                    let back = (weekday_no(last) as i32 - want).rem_euclid(7);
                    vec![add(last, -back)]
                } else {
                    let ahead = (want - weekday_no(first) as i32).rem_euclid(7);
                    vec![add(first, ahead + (week - 1) * 7)]
                }
            }
            _ => vec![],
        }
    }

    /// A calendar pattern a plain day interval can't follow in `days` (newest first): a few fixed weekdays, days or
    /// a weekday of the month, or releases in batches, which can take longer than `days` to show up in `history`.
    /// They all need a few releases to be told apart from chance.
    pub fn detect(days: &[NaiveDate], history: &[NaiveDate], median_gap: i32) -> Option<Self> {
        if days.len() < PATTERN_MIN_RELEASES {
            return None;
        }
        // Batches come first, since their days can look like a few weekdays or a monthly schedule.
        batches(history).or_else(|| match median_gap {
            26..=35 => monthly(days),
            12..=18 => twice_monthly(days),
            _ => weekdays(days, median_gap),
        })
    }
}

/// The most common key, if at least [`COVERAGE`] of the days share it (the first one seen wins a tie).
fn most_common<K: Ord + Copy>(days: &[NaiveDate], key: impl Fn(NaiveDate) -> K) -> Option<K> {
    let mut order: Vec<K> = vec![];
    let mut counts: BTreeMap<K, usize> = BTreeMap::new();
    for d in days {
        let k = key(*d);
        let c = counts.entry(k).or_insert(0);
        if *c == 0 {
            order.push(k);
        }
        *c += 1;
    }
    let mut best: Option<(K, usize)> = None;
    for k in order {
        let c = counts[&k];
        if best.is_none_or(|(_, b)| c > b) {
            best = Some((k, c));
        }
    }
    best.filter(|(_, c)| *c as f64 >= days.len() as f64 * COVERAGE)
        .map(|(k, _)| k)
}

fn monthly(days: &[NaiveDate]) -> Option<ReleasePattern> {
    let dom: Vec<u32> = days.iter().map(|d| d.day()).collect();
    let (min, max) = (*dom.iter().min()?, *dom.iter().max()?);
    if max - min <= DAY_OF_MONTH_TOLERANCE {
        let m = median(&dom.iter().map(|d| *d as i32).collect::<Vec<_>>()) as u32;
        Some(ReleasePattern::DaysOfMonth(BTreeSet::from([m])))
    } else if dom.iter().all(|d| *d >= 28) {
        // The last day of the month moves between the 28th and the 31st.
        Some(ReleasePattern::DaysOfMonth(BTreeSet::from([31])))
    } else {
        weekday_of_month(days)
    }
}

fn weekday_of_month(days: &[NaiveDate]) -> Option<ReleasePattern> {
    let weekday = most_common(days, |d| weekday_no(d))?;
    let weekday = Weekday::try_from((weekday - 1) as u8).ok()?;
    // A fifth week isn't in every month, so those days only count as the last week.
    if let Some(week) = most_common(days, |d| ((d.day() - 1) / 7 + 1) as i32).filter(|w| *w < 5) {
        return Some(ReleasePattern::WeekdayOfMonth { week, weekday });
    }
    let last_week = days.iter().filter(|d| d.day() + 7 > last_of_month(**d).day()).count();
    (last_week as f64 >= days.len() as f64 * COVERAGE).then_some(ReleasePattern::WeekdayOfMonth {
        week: LAST_WEEK,
        weekday,
    })
}

fn twice_monthly(days: &[NaiveDate]) -> Option<ReleasePattern> {
    let mut dom: Vec<i32> = days.iter().map(|d| d.day() as i32).collect();
    dom.sort_unstable();
    let mut split = 1;
    for i in 1..dom.len() {
        if dom[i] - dom[i - 1] > dom[split] - dom[split - 1] {
            split = i;
        }
    }
    let halves = [&dom[..split], &dom[split..]];
    if halves
        .iter()
        .any(|h| h.len() < 2 || (h[h.len() - 1] - h[0]) as u32 > DAY_OF_MONTH_TOLERANCE)
    {
        return None;
    }
    Some(ReleasePattern::DaysOfMonth(
        halves.iter().map(|h| median(h) as u32).collect(),
    ))
}

fn weekdays(days: &[NaiveDate], median_gap: i32) -> Option<ReleasePattern> {
    let mut order: Vec<u32> = vec![];
    let mut counts: BTreeMap<u32, usize> = BTreeMap::new();
    for d in days {
        let c = counts.entry(weekday_no(*d)).or_insert(0);
        if *c == 0 {
            order.push(weekday_no(*d));
        }
        *c += 1;
    }
    // Most frequent first; a stable sort keeps the first seen first among equals.
    order.sort_by(|a, b| counts[b].cmp(&counts[a]));
    let need = days.len() as f64 * COVERAGE;
    let mut chosen = BTreeSet::new();
    let mut covered = 0usize;
    for wd in order {
        if covered as f64 >= need {
            break;
        }
        chosen.insert(wd);
        covered += counts[&wd];
    }
    // One weekday is a weekly interval, and an irregular schedule spreads over most of the week.
    if !(2..=MAX_WEEKDAYS).contains(&chosen.len()) || (covered as f64) < need {
        return None;
    }
    // Releasing on several weekdays means more than one release a week.
    if median_gap > 7 / chosen.len() as i32 + 1 {
        return None;
    }
    Some(ReleasePattern::Weekdays(chosen))
}

/// Runs of releases a day or two apart, starting at a steady interval and mostly longer than a day.
fn batches(history: &[NaiveDate]) -> Option<ReleasePattern> {
    let mut runs: Vec<Vec<NaiveDate>> = vec![];
    for day in history.iter().take(BATCH_HISTORY).rev() {
        match runs.last_mut() {
            Some(run) if days_until(*run.last()?, *day) <= BATCH_GAP => run.push(*day),
            _ => runs.push(vec![*day]),
        }
    }
    let recent = &runs[runs.len().saturating_sub(BATCHES)..];
    if recent.len() < MIN_BATCHES || recent.iter().filter(|r| r.len() > 1).count() * 2 < recent.len() {
        return None;
    }
    let gaps: Vec<i32> = recent.windows(2).map(|w| days_until(w[0][0], w[1][0])).collect();
    let every = median(&gaps);
    let lengths: Vec<i32> = recent.iter().map(|r| days_until(r[0], r[r.len() - 1]) + 1).collect();
    let length = median(&lengths);
    if every < length * 2 || gaps.iter().any(|g| (g - every).abs() > every / 4) {
        return None;
    }
    Some(ReleasePattern::Batches {
        every,
        on_schedule: recent[recent.len() - 1][0],
        length,
    })
}

#[cfg(test)]
mod tests {
    use super::*;
    use chrono::Utc;

    fn d(s: &str) -> NaiveDate {
        NaiveDate::parse_from_str(s, "%Y-%m-%d").unwrap()
    }

    fn ms(s: &str) -> i64 {
        Utc.start_of(d(s))
    }

    fn rules() -> UpdateRules {
        UpdateRules {
            included: BTreeSet::new(),
            excluded: BTreeSet::new(),
            restrictions: Restrictions::default(),
            window_end: ms("2026-12-04"),
        }
    }

    fn caught_up() -> Candidate {
        Candidate {
            categories: vec![],
            update_strategy: 0,
            status: 1,
            total_chapters: 10,
            unread: 0,
            read: 10,
            next_update: None,
            tracker_finished: false,
        }
    }

    #[test]
    fn the_phone_defaults() {
        let r = Restrictions::default();
        assert!(r.has_unread && r.completed && r.not_started && r.outside_release_period && !r.tracker_finished);
    }

    #[test]
    fn skip_reasons_in_the_phones_order() {
        let r = rules();
        assert_eq!(skip_reason(&caught_up(), &r), None);
        let with = |f: fn(&mut Candidate)| {
            let mut c = caught_up();
            f(&mut c);
            skip_reason(&c, &r)
        };
        assert_eq!(with(|c| c.status = STATUS_COMPLETED), Some(SkipReason::Completed));
        assert_eq!(with(|c| c.unread = 2), Some(SkipReason::HasUnread));
        assert_eq!(
            with(|c| {
                c.read = 0;
                c.unread = 0
            }),
            Some(SkipReason::NotStarted)
        );
        // A title without chapters yet is always checked.
        assert_eq!(
            with(|c| {
                c.total_chapters = 0;
                c.read = 0
            }),
            None
        );
        assert_eq!(
            with(|c| c.update_strategy = ONLY_FETCH_ONCE),
            Some(SkipReason::OnlyFetchOnce)
        );
        assert_eq!(
            with(|c| c.next_update = Some(ms("2026-12-10"))),
            Some(SkipReason::OutsideReleasePeriod)
        );
        // Due today, or never worked out: checked.
        assert_eq!(with(|c| c.next_update = Some(ms("2026-12-03"))), None);
        assert_eq!(with(|c| c.next_update = Some(ms("2026-12-04"))), None);
        // The tracker rule is off by default.
        assert_eq!(with(|c| c.tracker_finished = true), None);
        // Completed wins over unread (checked first).
        assert_eq!(
            with(|c| {
                c.status = STATUS_COMPLETED;
                c.unread = 3
            }),
            Some(SkipReason::Completed)
        );
    }

    #[test]
    fn categories_and_update_everything() {
        let mut r = rules();
        r.included = BTreeSet::from([4]);
        r.excluded = BTreeSet::from([5]);
        let mut c = caught_up();
        assert_eq!(skip_reason(&c, &r), Some(SkipReason::NotIncludedCategory));
        c.categories = vec![4];
        assert_eq!(skip_reason(&c, &r), None);
        // Excluded wins even when also included.
        c.categories = vec![4, 5];
        assert_eq!(skip_reason(&c, &r), Some(SkipReason::ExcludedCategory));
        // The default category is 0.
        r.included = BTreeSet::from([0]);
        assert_eq!(skip_reason(&caught_up(), &r), None);
        r.excluded = BTreeSet::from([0]);
        assert_eq!(skip_reason(&caught_up(), &r), Some(SkipReason::ExcludedCategory));
        assert!(SkipReason::ExcludedCategory.by_category() && !SkipReason::HasUnread.by_category());

        let mut all = caught_up();
        all.status = STATUS_COMPLETED;
        all.unread = 4;
        all.next_update = Some(ms("2027-01-01"));
        all.categories = vec![5];
        assert_eq!(skip_reason(&all, &UpdateRules::everything()), None);
    }

    #[test]
    fn the_window_is_yesterday_to_tomorrow() {
        assert_eq!(window(d("2026-12-03"), &Utc), (ms("2026-12-02"), ms("2026-12-04")));
    }

    #[test]
    fn patterns_step_like_the_phone() {
        let every = ReleasePattern::EveryDays {
            days: 7,
            on_schedule: d("2026-11-02"),
        };
        assert_eq!(every.next_after(d("2026-11-02")), d("2026-11-09"));
        assert_eq!(every.next_after(d("2026-11-05")), d("2026-11-09"));
        assert_eq!(every.previous_before(d("2026-11-09")), d("2026-11-02"));
        assert_eq!(every.nearest(d("2026-11-05")), d("2026-11-02"));
        // Halfway-ish (4 days late of 7) counts toward the next.
        assert_eq!(every.nearest(d("2026-11-06")), d("2026-11-09"));

        // Mondays and Thursdays.
        let wd = ReleasePattern::Weekdays(BTreeSet::from([1, 4]));
        assert_eq!(wd.next_after(d("2026-12-01")), d("2026-12-03"));
        assert_eq!(wd.previous_before(d("2026-12-03")), d("2026-11-30"));

        // Three days in a row every 14 days from Nov 1.
        let b = ReleasePattern::Batches {
            every: 14,
            on_schedule: d("2026-11-01"),
            length: 3,
        };
        assert_eq!(b.next_after(d("2026-11-01")), d("2026-11-02"));
        assert_eq!(b.next_after(d("2026-11-03")), d("2026-11-15"));
        assert_eq!(b.previous_before(d("2026-11-10")), d("2026-11-03"));

        let dom = ReleasePattern::DaysOfMonth(BTreeSet::from([31]));
        assert_eq!(dom.next_after(d("2027-01-31")), d("2027-02-28"));
        let last_fri = ReleasePattern::WeekdayOfMonth {
            week: LAST_WEEK,
            weekday: Weekday::Fri,
        };
        assert_eq!(last_fri.next_after(d("2026-12-01")), d("2026-12-25"));
        let second_tue = ReleasePattern::WeekdayOfMonth {
            week: 2,
            weekday: Weekday::Tue,
        };
        assert_eq!(second_tue.next_after(d("2026-12-01")), d("2026-12-08"));
        assert_eq!(second_tue.previous_before(d("2026-12-08")), d("2026-11-10"));
    }

    fn weekly(from: &str, n: i32, step: i32) -> Vec<(Option<NaiveDate>, NaiveDate)> {
        (0..n)
            .map(|i| {
                let day = add(d(from), -i * step);
                (Some(day), day)
            })
            .collect()
    }

    #[test]
    fn a_weekly_series_is_checked_on_its_day() {
        // Released every Monday, last on Nov 30.
        let s = ReleaseSchedule::estimate(&weekly("2026-11-30", 12, 7), d("2026-12-03"));
        assert_eq!(s.interval, 7);
        assert_eq!(s.last_release, Some(d("2026-11-30")));
        assert_eq!(s.next_check(d("2026-12-03")), d("2026-12-07"));
        assert_eq!(
            s.next_check(d("2026-12-07")),
            d("2026-12-07"),
            "due today keeps being checked"
        );
        assert_eq!(s.next_check_after_release(d("2026-12-07")), d("2026-12-14"));
    }

    #[test]
    fn a_series_on_break_is_checked_less_often() {
        // Weekly until Aug 3, then nothing for four months.
        let s = ReleaseSchedule::estimate(&weekly("2026-08-03", 12, 7), d("2026-12-03"));
        let next = s.next_check(d("2026-12-03"));
        assert!(
            next > d("2026-12-10") && next <= add(d("2026-12-03"), MAX_INTERVAL),
            "{next}"
        );
    }

    #[test]
    fn few_chapters_fall_back_to_a_week() {
        let s = ReleaseSchedule::estimate(&[(None, d("2026-12-01"))], d("2026-12-03"));
        assert_eq!((s.interval, s.next_check(d("2026-12-03"))), (7, d("2026-12-08")));
        let none = ReleaseSchedule::estimate(&[], d("2026-12-03"));
        assert_eq!(none.next_check(d("2026-12-03")), d("2026-12-10"));
    }

    #[test]
    fn patterns_are_detected() {
        // Mondays and Thursdays for eight weeks.
        let mut days: Vec<NaiveDate> = vec![];
        let mut day = d("2026-11-30");
        while days.len() < 16 {
            if matches!(day.weekday(), Weekday::Mon | Weekday::Thu) {
                days.push(day);
            }
            day = add(day, -1);
        }
        let chapters: Vec<_> = days.iter().map(|x| (Some(*x), *x)).collect();
        let s = ReleaseSchedule::estimate(&chapters, d("2026-12-01"));
        assert_eq!(s.pattern, ReleasePattern::Weekdays(BTreeSet::from([1, 4])));
        assert_eq!(s.next_check(d("2026-12-01")), d("2026-12-03"));

        // The 15th of every month (more than 8 chapters, so the last 10 releases count rather than 3).
        let monthly: Vec<_> = (0..9)
            .map(|i| {
                let x = d("2026-11-15").checked_sub_months(chrono::Months::new(i)).unwrap();
                (Some(x), x)
            })
            .collect();
        let s = ReleaseSchedule::estimate(&monthly, d("2026-12-01"));
        assert_eq!(s.pattern, ReleasePattern::DaysOfMonth(BTreeSet::from([15])));
        assert_eq!(s.next_check(d("2026-12-01")), d("2026-12-15"));

        // Three days in a row every 4 weeks.
        let mut batch: Vec<NaiveDate> = vec![];
        for b in 0..6 {
            let start = add(d("2026-11-02"), -28 * b);
            for i in (0..3).rev() {
                batch.push(add(start, i));
            }
        }
        let chapters: Vec<_> = batch.iter().map(|x| (Some(*x), *x)).collect();
        let s = ReleaseSchedule::estimate(&chapters, d("2026-11-10"));
        assert_eq!(
            s.pattern,
            ReleasePattern::Batches {
                every: 28,
                on_schedule: d("2026-11-02"),
                length: 3
            }
        );
        assert_eq!(s.interval, 28);
        assert_eq!(s.next_check(d("2026-11-10")), d("2026-11-30"));
    }

    #[test]
    fn fetch_interval_is_worked_out_and_kept() {
        let chapters: Vec<(i64, i64)> = (0..12)
            .map(|i| {
                let t = ms("2026-11-30") - i * 7 * 86_400_000;
                (t, t)
            })
            .collect();
        let now = ms("2026-12-03") + 3_600_000;
        let s = with_fetch_interval(Schedule::default(), &chapters, None, now, &Utc, false);
        assert_eq!(
            s,
            Schedule {
                fetch_interval: 7,
                next_update: Some(ms("2026-12-07"))
            }
        );

        // A release found today: the next one a week after the expected day it stands in for.
        let found = with_fetch_interval(s, &chapters, None, ms("2026-12-07") + 1, &Utc, true);
        assert_eq!(found.next_update, Some(ms("2026-12-14")));

        // Still awaiting the expected release (in the window, nothing newer yet): kept.
        let waiting = with_fetch_interval(
            Schedule {
                fetch_interval: 7,
                next_update: Some(ms("2026-12-02")),
            },
            &chapters,
            None,
            now,
            &Utc,
            false,
        );
        assert_eq!(waiting.next_update, Some(ms("2026-12-02")));

        // Set by the user to every 3 days: counted from the last change, never estimated.
        let custom = with_fetch_interval(
            Schedule {
                fetch_interval: -3,
                next_update: None,
            },
            &chapters,
            Some(ms("2026-12-01")),
            now,
            &Utc,
            false,
        );
        assert_eq!(
            custom,
            Schedule {
                fetch_interval: -3,
                next_update: Some(ms("2026-12-04"))
            }
        );
    }
}
