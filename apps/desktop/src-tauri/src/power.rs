//! What the OS says about power and the network, for automatic downloads (they wait on battery or a metered
//! connection). Each check answers `None` when this OS can't tell, and then nothing waits.
//!
//! - **On battery:** macOS `pmset -g ps`, Windows `GetSystemPowerStatus`, Linux `/sys/class/power_supply`.
//! - **Metered:** Linux NetworkManager's `Metered` property (through `busctl`, when present). macOS has no public
//!   API short of `NWPathMonitor` (Swift/blocks) and Windows needs WinRT's connection cost: not checked there.

use std::sync::Mutex;
use std::time::{Duration, Instant};

/// Why automatic downloads wait right now, if they do. Cached for a minute (the checks may start a process).
pub fn hold_reason(pause_on_battery: bool, pause_on_metered: bool) -> Option<&'static str> {
    /// When it was checked, on battery, metered.
    type Checked = (Instant, Option<bool>, Option<bool>);
    static CACHE: Mutex<Option<Checked>> = Mutex::new(None);
    let (battery, metered) = {
        let mut slot = CACHE.lock().unwrap_or_else(|e| e.into_inner());
        match *slot {
            Some((at, b, m)) if at.elapsed() < Duration::from_secs(60) => (b, m),
            _ => {
                let fresh = (on_battery(), metered());
                *slot = Some((Instant::now(), fresh.0, fresh.1));
                fresh
            }
        }
    };
    if pause_on_battery && battery == Some(true) {
        Some("on battery")
    } else if pause_on_metered && metered == Some(true) {
        Some("on a metered connection")
    } else {
        None
    }
}

#[cfg(target_os = "macos")]
pub fn on_battery() -> Option<bool> {
    let out = std::process::Command::new("/usr/bin/pmset")
        .args(["-g", "ps"])
        .output()
        .ok()?;
    let text = String::from_utf8_lossy(&out.stdout);
    let first = text.lines().next()?;
    if first.contains("'Battery Power'") {
        Some(true)
    } else if first.contains("'AC Power'") {
        Some(false)
    } else {
        None
    }
}

#[cfg(windows)]
pub fn on_battery() -> Option<bool> {
    #[repr(C)]
    #[derive(Default)]
    struct SystemPowerStatus {
        ac_line_status: u8,
        battery_flag: u8,
        battery_life_percent: u8,
        system_status_flag: u8,
        battery_life_time: u32,
        battery_full_life_time: u32,
    }
    #[link(name = "kernel32")]
    extern "system" {
        fn GetSystemPowerStatus(status: *mut SystemPowerStatus) -> i32;
    }
    let mut status = SystemPowerStatus::default();
    // SAFETY: a correctly laid out SYSTEM_POWER_STATUS out-struct.
    if unsafe { GetSystemPowerStatus(&mut status) } == 0 {
        return None;
    }
    match status.ac_line_status {
        0 => Some(true),
        1 => Some(false),
        _ => None,
    }
}

#[cfg(all(unix, not(target_os = "macos")))]
pub fn on_battery() -> Option<bool> {
    let dir = std::fs::read_dir("/sys/class/power_supply").ok()?;
    let mut mains_seen = false;
    for entry in dir.flatten() {
        let path = entry.path();
        let kind = std::fs::read_to_string(path.join("type")).unwrap_or_default();
        if kind.trim() == "Mains" {
            mains_seen = true;
            if std::fs::read_to_string(path.join("online")).is_ok_and(|s| s.trim() == "1") {
                return Some(false);
            }
        }
    }
    mains_seen.then_some(true)
}

#[cfg(not(any(unix, windows)))]
pub fn on_battery() -> Option<bool> {
    None
}

/// NetworkManager's global `Metered` (NMMetered: 1 yes, 3 guess-yes, 2 no, 4 guess-no, 0 unknown).
#[cfg(all(unix, not(target_os = "macos")))]
pub fn metered() -> Option<bool> {
    let out = std::process::Command::new("busctl")
        .args([
            "get-property",
            "org.freedesktop.NetworkManager",
            "/org/freedesktop/NetworkManager",
            "org.freedesktop.NetworkManager",
            "Metered",
        ])
        .output()
        .ok()?;
    let text = String::from_utf8_lossy(&out.stdout);
    match text.split_whitespace().nth(1)? {
        "1" | "3" => Some(true),
        "2" | "4" => Some(false),
        _ => None,
    }
}

#[cfg(not(all(unix, not(target_os = "macos"))))]
pub fn metered() -> Option<bool> {
    None
}
