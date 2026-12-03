//! The queue rules (iOS `MediaDownloadQueue`, Mihon's downloader): which waiting items start now.
//!
//! - Items run in queue order; at most `at_once` run in total and `per_source` from one source (the plan's default
//!   2 per source, the setting "Downloads at once" for the total).
//! - Pause all stops everything; resuming one item while all are paused resumes the queue (iOS).
//! - Automatic downloads can be held (on battery, a metered connection): a held item waits, takes no slot and is
//!   shown as waiting, not as downloading.
//! - A row stored as running without a live task (the app was killed, a task died) goes back to the queue
//!   ([`recover`]); a task's slot is released when its [`Slot`] is dropped, whatever ended it.

use std::{
    collections::HashMap,
    sync::{Arc, Mutex},
};

use serde::{Deserialize, Serialize};

use crate::Cancel;

#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize, Hash)]
#[serde(rename_all = "lowercase")]
pub enum Phase {
    Queued,
    Preparing,
    Downloading,
    Paused,
    Failed,
    Done,
}

impl Phase {
    pub fn as_str(self) -> &'static str {
        match self {
            Phase::Queued => "queued",
            Phase::Preparing => "preparing",
            Phase::Downloading => "downloading",
            Phase::Paused => "paused",
            Phase::Failed => "failed",
            Phase::Done => "done",
        }
    }

    pub fn parse(s: &str) -> Phase {
        match s {
            "preparing" => Phase::Preparing,
            "downloading" => Phase::Downloading,
            "paused" => Phase::Paused,
            "failed" => Phase::Failed,
            "done" => Phase::Done,
            _ => Phase::Queued,
        }
    }

    pub fn is_running(self) -> bool {
        matches!(self, Phase::Preparing | Phase::Downloading)
    }

    /// After a restart, items that were running continue (resume after the app was killed).
    pub fn after_restart(self) -> Phase {
        if self.is_running() {
            Phase::Queued
        } else {
            self
        }
    }
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct QueueItem {
    pub id: i64,
    pub phase: Phase,
    pub source: String,
    /// Queue position (smaller first).
    pub position: i64,
    /// Waits for a gate (automatic downloads on battery / metered): never started while held.
    pub held: bool,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct Limits {
    pub at_once: usize,
    pub per_source: usize,
    pub paused_all: bool,
}

impl Default for Limits {
    fn default() -> Self {
        Self {
            at_once: 2,
            per_source: 2,
            paused_all: false,
        }
    }
}

/// The queued items to start now, in order.
pub fn to_start(items: &[QueueItem], limits: Limits) -> Vec<i64> {
    if limits.paused_all {
        return vec![];
    }
    let mut running: Vec<&QueueItem> = items.iter().filter(|i| i.phase.is_running()).collect();
    let mut waiting: Vec<&QueueItem> = items.iter().filter(|i| i.phase == Phase::Queued && !i.held).collect();
    waiting.sort_by_key(|i| (i.position, i.id));
    let mut out = vec![];
    for item in waiting {
        if running.len() >= limits.at_once.max(1) {
            break;
        }
        if running.iter().filter(|r| r.source == item.source).count() >= limits.per_source.max(1) {
            continue;
        }
        running.push(item);
        out.push(item.id);
    }
    out
}

/// The phase a stored row really has: one stored as preparing/downloading without a live task (killed app, a task
/// that died) is back in the queue. `Some` when the stored state has to change.
pub fn recover(stored: Phase, has_task: bool) -> Option<Phase> {
    (!has_task && stored.is_running()).then_some(Phase::Queued)
}

/// The running items and their cancel flags. A task holds its [`Slot`] for as long as it runs; dropping the slot
/// (finished, failed, cancelled, or the task unwinding) releases it, so a slot can't leak. Cancelling only sets the
/// flag: the item keeps its slot until its task has really stopped, so a paused item and its replacement never run
/// side by side.
#[derive(Debug, Clone, Default)]
pub struct Slots(Arc<Mutex<HashMap<i64, Cancel>>>);

impl Slots {
    fn map(&self) -> std::sync::MutexGuard<'_, HashMap<i64, Cancel>> {
        self.0.lock().unwrap_or_else(|e| e.into_inner())
    }

    /// Takes the slot of an item, or `None` while a task still runs it.
    pub fn claim(&self, id: i64) -> Option<Slot> {
        let mut map = self.map();
        if map.contains_key(&id) {
            return None;
        }
        let cancel = Cancel::new();
        map.insert(id, cancel.clone());
        Some(Slot {
            id,
            cancel,
            slots: self.clone(),
        })
    }

    /// Asks a running item to stop. Returns whether one was running.
    pub fn cancel(&self, id: i64) -> bool {
        match self.map().get(&id) {
            Some(c) => {
                c.cancel();
                true
            }
            None => false,
        }
    }

    pub fn contains(&self, id: i64) -> bool {
        self.map().contains_key(&id)
    }

    pub fn len(&self) -> usize {
        self.map().len()
    }

    pub fn is_empty(&self) -> bool {
        self.len() == 0
    }
}

/// A running item's place in [`Slots`], released on drop.
#[derive(Debug)]
pub struct Slot {
    id: i64,
    cancel: Cancel,
    slots: Slots,
}

impl Slot {
    pub fn id(&self) -> i64 {
        self.id
    }
    pub fn cancel(&self) -> &Cancel {
        &self.cancel
    }
}

impl Drop for Slot {
    fn drop(&mut self) {
        self.slots.map().remove(&self.id);
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn item(id: i64, phase: Phase, source: &str) -> QueueItem {
        QueueItem {
            id,
            phase,
            source: source.into(),
            position: id,
            held: false,
        }
    }

    #[test]
    fn interrupted_rows_go_back_to_the_queue_and_start() {
        // Stored as running (the app was killed), no task: recovered to queued, then started within the limits.
        assert_eq!(recover(Phase::Downloading, false), Some(Phase::Queued));
        assert_eq!(recover(Phase::Preparing, false), Some(Phase::Queued));
        assert_eq!(recover(Phase::Downloading, true), None);
        for stays in [Phase::Queued, Phase::Paused, Phase::Failed, Phase::Done] {
            assert_eq!(recover(stays, false), None);
        }
        let stored = [
            item(1, Phase::Downloading, "a"),
            item(2, Phase::Preparing, "b"),
            item(3, Phase::Queued, "a"),
        ];
        let items: Vec<QueueItem> = stored
            .iter()
            .map(|i| QueueItem {
                phase: recover(i.phase, false).unwrap_or(i.phase),
                ..i.clone()
            })
            .collect();
        assert_eq!(to_start(&items, Limits::default()), [1, 2]);
    }

    #[test]
    fn held_items_wait_without_taking_a_slot() {
        let mut items = vec![
            QueueItem {
                held: true,
                ..item(1, Phase::Queued, "a")
            },
            QueueItem {
                held: true,
                ..item(2, Phase::Queued, "a")
            },
            item(3, Phase::Queued, "a"),
        ];
        let limits = Limits {
            at_once: 1,
            ..Limits::default()
        };
        assert_eq!(to_start(&items, limits), [3]);
        // Once the gate opens they start in order.
        for i in &mut items {
            i.held = false;
        }
        assert_eq!(to_start(&items, limits), [1]);
    }

    #[test]
    fn a_slot_is_released_however_its_task_ends() {
        let slots = Slots::default();
        // Finished or failed: the task drops its slot.
        let slot = slots.claim(1).expect("free");
        assert!(slots.contains(1) && slots.claim(1).is_none());
        drop(slot);
        assert!(slots.is_empty());

        // Cancelled: the flag is set at once, the slot stays until the task has stopped.
        let slot = slots.claim(2).expect("free");
        assert!(slots.cancel(2));
        assert!(slot.cancel().is_cancelled());
        assert!(slots.contains(2), "a cancelled item keeps its slot until its task ends");
        drop(slot);
        assert!(!slots.contains(2) && !slots.cancel(2));

        // A task that panics still releases it (dropped while unwinding).
        let s = slots.clone();
        let r = std::thread::spawn(move || {
            let _slot = s.claim(3).expect("free");
            panic!("task died");
        })
        .join();
        assert!(r.is_err());
        assert!(slots.is_empty());

        // The queue sees freed slots: with one at once, the next item starts only after the first is gone.
        let limits = Limits {
            at_once: 1,
            ..Limits::default()
        };
        let running = slots.claim(4).expect("free");
        let phase = |id: i64| {
            if slots.contains(id) {
                Phase::Downloading
            } else {
                Phase::Queued
            }
        };
        let view = |ids: &[i64]| ids.iter().map(|&id| item(id, phase(id), "a")).collect::<Vec<_>>();
        assert!(to_start(&view(&[4, 5]), limits).is_empty());
        drop(running);
        assert_eq!(to_start(&view(&[4, 5]), limits), [4]);
    }

    #[tokio::test]
    async fn cancelled_resolves_when_the_flag_is_set() {
        let slots = Slots::default();
        let slot = slots.claim(1).expect("free");
        let cancel = slot.cancel().clone();
        let task = tokio::spawn(async move {
            let _slot = slot;
            tokio::select! {
                _ = std::future::pending::<()>() => unreachable!(),
                _ = cancel.cancelled() => {}
            }
        });
        slots.cancel(1);
        tokio::time::timeout(std::time::Duration::from_secs(2), task)
            .await
            .expect("stops")
            .expect("no panic");
        assert!(slots.is_empty());
    }

    #[test]
    fn respects_total_and_per_source_limits() {
        let items = vec![
            item(1, Phase::Downloading, "a"),
            item(2, Phase::Queued, "a"),
            item(3, Phase::Queued, "a"),
            item(4, Phase::Queued, "b"),
            item(5, Phase::Paused, "c"),
        ];
        let limits = Limits {
            at_once: 3,
            per_source: 2,
            paused_all: false,
        };
        assert_eq!(to_start(&items, limits), [2, 4]);
        let one = Limits {
            per_source: 1,
            ..limits
        };
        assert_eq!(to_start(&items, one), [4]);
        assert!(to_start(
            &items,
            Limits {
                paused_all: true,
                ..limits
            }
        )
        .is_empty());
    }

    #[test]
    fn running_items_resume_after_a_restart() {
        assert_eq!(Phase::Downloading.after_restart(), Phase::Queued);
        assert_eq!(Phase::Preparing.after_restart(), Phase::Queued);
        assert_eq!(Phase::Paused.after_restart(), Phase::Paused);
        assert_eq!(Phase::parse(Phase::Failed.as_str()), Phase::Failed);
    }
}
