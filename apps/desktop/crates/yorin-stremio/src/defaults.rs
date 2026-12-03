//! Cinemeta and OpenSubtitles v3, seeded once from bundled manifest snapshots (the shared fixtures in
//! `contracts/fixtures/stremio`) so they work offline at first launch. Removing them is allowed and sticks; the app
//! records that it seeded them.

use crate::{addons::AddonRef, manifest::Manifest};

pub const CINEMETA_URL: &str = "https://v3-cinemeta.strem.io/manifest.json";
pub const OPENSUBTITLES_URL: &str = "https://opensubtitles-v3.strem.io/manifest.json";

pub const CINEMETA_MANIFEST_JSON: &str =
    include_str!("../../../../../contracts/fixtures/stremio/cinemeta_manifest.json");
pub const OPENSUBTITLES_MANIFEST_JSON: &str =
    include_str!("../../../../../contracts/fixtures/stremio/opensubtitles_manifest.json");

/// One bundled default: its manifest URL, snapshot JSON and seed position.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct Snapshot {
    pub manifest_url: &'static str,
    pub manifest_json: &'static str,
    pub position: i64,
}

impl Snapshot {
    pub fn manifest(&self) -> Option<Manifest> {
        Manifest::parse_str(self.manifest_json)
    }
}

pub const SNAPSHOTS: [Snapshot; 2] = [
    Snapshot {
        manifest_url: CINEMETA_URL,
        manifest_json: CINEMETA_MANIFEST_JSON,
        position: 0,
    },
    Snapshot {
        manifest_url: OPENSUBTITLES_URL,
        manifest_json: OPENSUBTITLES_MANIFEST_JSON,
        position: 1,
    },
];

pub fn is_default(manifest_url: &str) -> bool {
    SNAPSHOTS.iter().any(|s| s.manifest_url == manifest_url)
}

/// The defaults as add-on refs (enabled, in seed order).
pub fn addons() -> Vec<AddonRef> {
    SNAPSHOTS
        .iter()
        .filter_map(|s| s.manifest().map(|m| AddonRef::new(s.manifest_url, m, true, s.position)))
        .collect()
}
