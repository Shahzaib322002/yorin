//! Tracker client ids for browser logins come from env vars (`YORIN_ANILIST_CLIENT_ID`, `YORIN_MAL_CLIENT_ID`,
//! `YORIN_TRAKT_CLIENT_ID`, `YORIN_SIMKL_CLIENT_ID`) or the gitignored `apps/desktop/trackers.local.json`
//! (`{"anilist": "123", "mal": "abc", …}`), see the README. Nothing secret is committed.
//!
//! The Yorin account backend works the same way: `YORIN_ACCOUNT_URL` / `YORIN_ACCOUNT_KEY`, or the gitignored
//! `apps/desktop/account.local.json` (`{"url": "https://….supabase.co", "key": "sb_publishable_…"}`, see
//! `account.local.example.json`). Without either the account feature is off.

use std::path::Path;

/// Each `"name": "value"` of the JSON object at `path` becomes `rustc-env` `env(name)`, unless that env var is set.
fn local_json(path: &Path, env: impl Fn(&str) -> String) {
    println!("cargo:rerun-if-changed={}", path.display());
    let Ok(text) = std::fs::read_to_string(path) else {
        return;
    };
    let Ok(serde_json::Value::Object(map)) = serde_json::from_str::<serde_json::Value>(&text) else {
        return;
    };
    for (k, v) in map {
        let name = env(&k);
        if std::env::var(&name).is_err() {
            if let Some(value) = v.as_str().filter(|s| !s.is_empty()) {
                println!("cargo:rustc-env={name}={value}");
            }
        }
    }
}

fn main() {
    let dir = Path::new(env!("CARGO_MANIFEST_DIR")).join("..");
    for key in ["ANILIST", "MAL", "TRAKT", "SIMKL"] {
        println!("cargo:rerun-if-env-changed=YORIN_{key}_CLIENT_ID");
    }
    local_json(&dir.join("trackers.local.json"), |k| {
        format!("YORIN_{}_CLIENT_ID", k.to_uppercase())
    });
    println!("cargo:rerun-if-env-changed=YORIN_ACCOUNT_URL");
    println!("cargo:rerun-if-env-changed=YORIN_ACCOUNT_KEY");
    local_json(&dir.join("account.local.json"), |k| {
        format!("YORIN_ACCOUNT_{}", k.to_uppercase())
    });
    tauri_build::build()
}
