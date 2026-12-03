//! Installed add-ons, which ones answer a request, and configured-URL secrets (iOS `StremioAddons.swift`).

use sha2::{Digest, Sha256};

use crate::{defaults, manifest::Catalog, manifest::Manifest};

/// An installed add-on as the rules see it. `manifest_url` is the real URL (a `stremio-secret://` placeholder when the
/// secret is missing; `needs_setup` then). Lower `position` = asked first.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct AddonRef {
    pub manifest_url: String,
    pub manifest: Manifest,
    pub enabled: bool,
    pub needs_setup: bool,
    pub position: i64,
}

impl AddonRef {
    /// `needs_setup` follows whether `manifest_url` is a secret placeholder.
    pub fn new(manifest_url: impl Into<String>, manifest: Manifest, enabled: bool, position: i64) -> Self {
        let manifest_url = manifest_url.into();
        Self {
            needs_setup: is_placeholder(&manifest_url),
            manifest_url,
            manifest,
            enabled,
            position,
        }
    }

    pub fn name(&self) -> &str {
        &self.manifest.name
    }

    /// Enabled and not waiting to be set up again.
    pub fn is_usable(&self) -> bool {
        self.enabled && !self.needs_setup
    }

    /// One of the bundled defaults (Cinemeta, OpenSubtitles v3).
    pub fn is_built_in(&self) -> bool {
        defaults::is_default(&self.manifest_url)
    }
}

/// Stable sort by position.
pub fn ordered<'a>(addons: impl IntoIterator<Item = &'a AddonRef>) -> Vec<&'a AddonRef> {
    let mut v: Vec<&AddonRef> = addons.into_iter().collect();
    v.sort_by_key(|a| a.position);
    v
}

/// Usable add-ons that list `resource`, cover `kind` and (when id prefixes are given) an id starting with one, in
/// position order.
pub fn answering<'a>(addons: &'a [AddonRef], resource: &str, kind: &str, id: Option<&str>) -> Vec<&'a AddonRef> {
    ordered(
        addons
            .iter()
            .filter(|a| a.is_usable() && a.manifest.answers(resource, kind, id)),
    )
}

/// The add-on whose meta the show page uses first; callers fall back to the next of `answering` on failure.
pub fn meta_addon<'a>(addons: &'a [AddonRef], kind: &str, id: &str) -> Option<&'a AddonRef> {
    answering(addons, "meta", kind, Some(id)).into_iter().next()
}

/// Catalogs that can be Discover rows: no required extra.
pub fn discover_catalogs(addon: &AddonRef) -> Vec<&Catalog> {
    addon.manifest.catalogs.iter().filter(|c| c.is_discoverable()).collect()
}

/// Every usable add-on's catalogs that take a search query, in position order.
pub fn search_catalogs(addons: &[AddonRef]) -> Vec<(&AddonRef, &Catalog)> {
    ordered(addons.iter().filter(|a| a.is_usable() && a.manifest.serves("catalog")))
        .into_iter()
        .flat_map(|a| {
            a.manifest
                .catalogs
                .iter()
                .filter(|c| c.supports_search())
                .map(move |c| (a, c))
        })
        .collect()
}

pub const SECRET_SCHEME: &str = "stremio-secret://";

/// Whether `manifest_url` carries configuration: a query string, a path segment that looks like a token (24+
/// URL-safe characters), or any path at all on an add-on that declares itself configurable.
pub fn is_secret(manifest_url: &str, configurable: bool) -> bool {
    let without_scheme = manifest_url
        .find("://")
        .map(|i| &manifest_url[i + 3..])
        .unwrap_or(manifest_url);
    if without_scheme.contains('?') {
        return true;
    }
    let mut path = without_scheme.find('/').map(|i| &without_scheme[i + 1..]).unwrap_or("");
    if let Some(p) = path.strip_suffix("manifest.json") {
        path = p;
    }
    let segments: Vec<&str> = path.split('/').filter(|s| !s.is_empty()).collect();
    if segments.iter().any(|s| looks_like_token(s)) {
        return true;
    }
    !segments.is_empty() && configurable
}

fn looks_like_token(segment: &str) -> bool {
    segment.chars().count() >= 24
        && segment
            .chars()
            .all(|c| c.is_ascii_alphanumeric() || "_-%=.".contains(c))
}

/// `stremio-secret://<host>/<first 8 bytes of sha256(url) as hex>`, stored in place of the URL.
pub fn placeholder_key(manifest_url: &str) -> String {
    let digest = Sha256::digest(manifest_url.as_bytes());
    let hex: String = digest[..8].iter().map(|b| format!("{b:02x}")).collect();
    format!("{SECRET_SCHEME}{}/{hex}", host(manifest_url))
}

pub fn is_placeholder(url: &str) -> bool {
    url.starts_with(SECRET_SCHEME)
}

/// The host a placeholder or URL points at, for display.
pub fn host(url: &str) -> String {
    let rest = url.find("://").map(|i| &url[i + 3..]).unwrap_or(url);
    let end = rest.find(['/', '?']).unwrap_or(rest.len());
    rest[..end].to_string()
}
