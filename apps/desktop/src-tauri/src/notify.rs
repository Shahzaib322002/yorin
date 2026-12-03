//! Native notifications (plan §1.7) through `tauri-plugin-notification`: Notification Center, Action Center,
//! libnotify. Download results only when the window isn't in front; update checks and reminders always.
//!
//! **Clicks open the right place.** Each notification can carry a [`Route`] (Updates, a series, a show page,
//! Downloads). The plugin reports a click on desktop (`on_action`, action `tap`): macOS while the app runs, Windows
//! only while the toast is on screen (not from the Action Center), Linux through the server's `default` action. The
//! route is kept here by notification id, so a click opens it in the main window (`open-route` event).
//!
//! **Fallback.** Where a click activates the app without being reported (the Action Center, servers without
//! actions, dev runs), the main window gaining focus within two minutes of a notification shows an in-app toast
//! with an Open button instead (`notification-open` event).

use std::{
    collections::HashMap,
    sync::{
        atomic::{AtomicI32, Ordering},
        Mutex,
    },
    time::{Duration, Instant},
};

use serde::{Deserialize, Serialize};
use specta::Type;
use tauri::{AppHandle, Emitter, Manager, Runtime};
use tauri_plugin_notification::NotificationExt;

/// Where a notification leads: a path in the app, and the mode to switch to first (`anime`, `movies`, `manga`).
#[derive(Debug, Clone, PartialEq, Serialize, Deserialize, Type)]
#[serde(rename_all = "camelCase")]
pub struct Route {
    pub path: String,
    pub mode: Option<String>,
}

impl Route {
    pub fn to(path: impl Into<String>) -> Self {
        Self {
            path: path.into(),
            mode: None,
        }
    }

    pub fn in_mode(path: impl Into<String>, mode: &str) -> Self {
        Self {
            path: path.into(),
            mode: Some(mode.into()),
        }
    }
}

/// The in-app toast the fallback shows ("New episodes · Frieren: 1 new episode · Open").
#[derive(Debug, Clone, Serialize, Type)]
#[serde(rename_all = "camelCase")]
pub struct PendingNotice {
    pub title: String,
    pub body: String,
    pub route: Route,
}

struct Shown {
    route: Route,
    title: String,
    body: String,
    at: Instant,
}

/// Notifications with a route that were not clicked yet, by id (pruned after a day).
static SHOWN: Mutex<Option<HashMap<i32, Shown>>> = Mutex::new(None);
static NEXT_ID: AtomicI32 = AtomicI32::new(1);
/// How long after a notification a window focus counts as "the user came from it".
const FALLBACK_WINDOW: Duration = Duration::from_secs(120);

pub const EVENT_OPEN_ROUTE: &str = "open-route";
pub const EVENT_PENDING: &str = "notification-open";

fn shown() -> std::sync::MutexGuard<'static, Option<HashMap<i32, Shown>>> {
    SHOWN.lock().unwrap_or_else(|e| e.into_inner())
}

/// Registers the click handler (before the first notification, so every one reports) and the focus fallback.
pub fn init<R: Runtime>(app: &tauri::App<R>) {
    let handle = app.handle().clone();
    let _ = app.notification().on_action(move |performed| {
        let Some(id) = performed.notification().map(|n| n.id()) else {
            return;
        };
        let entry = shown().as_mut().and_then(|m| m.remove(&id));
        if let Some(s) = entry {
            open(&handle, &s.route);
        }
    });
    if let Some(window) = app.get_webview_window("main") {
        let handle = app.handle().clone();
        window.on_window_event(move |event| {
            if let tauri::WindowEvent::Focused(true) = event {
                let handle = handle.clone();
                tauri::async_runtime::spawn(async move {
                    // A reported click arrives with the focus; give it a moment to win.
                    tokio::time::sleep(Duration::from_millis(700)).await;
                    if let Some(notice) = take_recent() {
                        let _ = handle.emit_to("main", EVENT_PENDING, notice);
                    }
                });
            }
        });
    }
}

/// The newest notification with a route shown in the last two minutes that wasn't clicked, taken once.
fn take_recent() -> Option<PendingNotice> {
    let mut guard = shown();
    let map = guard.as_mut()?;
    let (&id, _) = map
        .iter()
        .filter(|(_, s)| s.at.elapsed() < FALLBACK_WINDOW)
        .max_by_key(|(_, s)| s.at)?;
    let s = map.remove(&id)?;
    Some(PendingNotice {
        title: s.title,
        body: s.body,
        route: s.route,
    })
}

/// Shows the main window and asks it to go to `route`.
pub fn open<R: Runtime>(app: &AppHandle<R>, route: &Route) {
    if let Some(w) = app.get_webview_window("main") {
        let _ = w.show();
        let _ = w.unminimize();
        let _ = w.set_focus();
    }
    let _ = app.emit_to("main", EVENT_OPEN_ROUTE, route.clone());
}

/// A notification that opens `route` when clicked.
pub fn show_to<R: Runtime>(app: &AppHandle<R>, title: &str, body: &str, route: Option<Route>) {
    let id = NEXT_ID.fetch_add(1, Ordering::Relaxed);
    if let Some(route) = route.clone() {
        let mut guard = shown();
        let map = guard.get_or_insert_with(HashMap::new);
        map.retain(|_, s| s.at.elapsed() < Duration::from_secs(24 * 3600));
        map.insert(
            id,
            Shown {
                route,
                title: title.to_string(),
                body: body.to_string(),
                at: Instant::now(),
            },
        );
    }
    let mut builder = app.notification().builder().id(id).title(title).body(body);
    if let Some(route) = route {
        builder = builder.extra("route", route);
    }
    let _ = builder.show();
}

/// Whether the main window is visible and focused.
pub fn in_front<R: Runtime>(app: &AppHandle<R>) -> bool {
    app.get_webview_window("main").is_some_and(|w| {
        w.is_visible().unwrap_or(false) && w.is_focused().unwrap_or(false) && !w.is_minimized().unwrap_or(false)
    })
}

/// A notification only while the app is in the background (download finished / failed).
pub fn background<R: Runtime>(app: &AppHandle<R>, title: &str, body: &str, route: Option<Route>) {
    if !in_front(app) {
        show_to(app, title, body, route);
    }
}

/// "3 new chapters in 2 series" (the grouped text of §1.7).
pub fn grouped(count: usize, titles: usize, noun: &str) -> String {
    let plural = |n: usize, word: &str| {
        if n == 1 {
            format!("{n} {word}")
        } else {
            format!("{n} {word}s")
        }
    };
    if titles <= 1 {
        plural(count, noun)
    } else {
        format!("{} in {titles} series", plural(count, noun))
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn grouped_text() {
        assert_eq!(grouped(3, 2, "new chapter"), "3 new chapters in 2 series");
        assert_eq!(grouped(1, 1, "new chapter"), "1 new chapter");
    }

    #[test]
    fn the_fallback_takes_the_newest_recent_notification_once() {
        {
            let mut guard = shown();
            let map = guard.get_or_insert_with(HashMap::new);
            map.clear();
            let old = Instant::now() - Duration::from_secs(600);
            for (id, path, at) in [(1, "/updates", old), (2, "/downloads", Instant::now())] {
                map.insert(
                    id,
                    Shown {
                        route: Route::to(path),
                        title: "t".into(),
                        body: "b".into(),
                        at,
                    },
                );
            }
        }
        assert_eq!(take_recent().map(|n| n.route.path), Some("/downloads".into()));
        // Taken once; the old one is past the window.
        assert!(take_recent().is_none());
    }
}
