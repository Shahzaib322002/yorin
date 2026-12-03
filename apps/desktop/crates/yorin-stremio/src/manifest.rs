//! `manifest.json` (iOS `StremioManifest.swift`): resources as strings or objects that narrow types and id prefixes,
//! catalogs with extras (the legacy `extraSupported` / `extraRequired` / `genres` folded in), behaviour hints.

use std::collections::HashSet;

use serde::Serialize;
use serde_json::Value;

use crate::json::{self, Obj};

/// A resource an add-on serves. `types` / `id_prefixes` narrow the manifest's for this resource; `None` = the
/// manifest's.
#[derive(Debug, Clone, PartialEq, Eq, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct Resource {
    pub name: String,
    pub types: Option<Vec<String>>,
    pub id_prefixes: Option<Vec<String>>,
}

/// One `extra` a catalog takes: `search`, `genre`, `skip`…
#[derive(Debug, Clone, PartialEq, Eq, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct Extra {
    pub name: String,
    pub is_required: bool,
    pub options: Vec<String>,
}

#[derive(Debug, Clone, PartialEq, Eq, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct Catalog {
    #[serde(rename = "type")]
    pub kind: String,
    pub id: String,
    pub name: String,
    pub extra: Vec<Extra>,
}

impl Catalog {
    /// `type/id`: the Discover row key and the "Show on Discover" key.
    pub fn key(&self) -> String {
        format!("{}/{}", self.kind, self.id)
    }

    pub fn supports(&self, extra: &str) -> bool {
        self.extra.iter().any(|e| e.name == extra)
    }

    /// Extras that must be given, other than those named in `except`.
    pub fn required(&self, except: &[&str]) -> Vec<&Extra> {
        self.extra
            .iter()
            .filter(|e| e.is_required && !except.contains(&e.name.as_str()))
            .collect()
    }

    /// No required extra: can be a plain Discover row.
    pub fn is_discoverable(&self) -> bool {
        self.required(&[]).is_empty()
    }

    /// Has a `search` extra and nothing else required.
    pub fn supports_search(&self) -> bool {
        self.supports("search") && self.required(&["search"]).is_empty()
    }

    pub fn genre_options(&self) -> Vec<String> {
        self.extra
            .iter()
            .find(|e| e.name == "genre")
            .map(|e| e.options.clone())
            .unwrap_or_default()
    }

    pub fn genre_required(&self) -> bool {
        self.extra
            .iter()
            .find(|e| e.name == "genre")
            .is_some_and(|e| e.is_required)
    }

    /// Pages with `skip=<count so far>`.
    pub fn pages_with_skip(&self) -> bool {
        self.supports("skip")
    }
}

/// The parts of a manifest the app uses; `raw` keeps the original JSON for storage and backups.
#[derive(Debug, Clone, PartialEq, Eq, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct Manifest {
    pub id: String,
    pub name: String,
    pub version: String,
    pub description: Option<String>,
    pub logo: Option<String>,
    pub background: Option<String>,
    pub types: Vec<String>,
    /// `None` when the manifest gives none (any id).
    pub id_prefixes: Option<Vec<String>>,
    pub resources: Vec<Resource>,
    pub catalogs: Vec<Catalog>,
    pub configurable: bool,
    pub configuration_required: bool,
    #[serde(skip)]
    pub raw: String,
}

impl Manifest {
    pub fn resource_names(&self) -> Vec<String> {
        self.resources.iter().map(|r| r.name.clone()).collect()
    }

    pub fn serves(&self, resource: &str) -> bool {
        self.resources.iter().any(|r| r.name == resource)
    }

    /// The types a resource covers: its own list, else the manifest's (empty = any); `None` when not served.
    pub fn types_for(&self, resource: &str) -> Option<&[String]> {
        let r = self.resources.iter().find(|r| r.name == resource)?;
        Some(r.types.as_deref().unwrap_or(&self.types))
    }

    /// The id prefixes a resource covers: its own list, else the manifest's. `None` = any id.
    pub fn id_prefixes_for(&self, resource: &str) -> Option<&[String]> {
        let r = self.resources.iter().find(|r| r.name == resource)?;
        r.id_prefixes.as_deref().or(self.id_prefixes.as_deref())
    }

    /// Whether this add-on answers `resource` for an item of `kind` with `id` (a `None` id, as for catalogs, isn't
    /// matched by prefix).
    pub fn answers(&self, resource: &str, kind: &str, id: Option<&str>) -> bool {
        let Some(types) = self.types_for(resource) else {
            return false;
        };
        if !types.is_empty() && !types.iter().any(|t| t == kind) {
            return false;
        }
        match (id, self.id_prefixes_for(resource)) {
            (Some(id), Some(prefixes)) if !prefixes.is_empty() => prefixes.iter().any(|p| id.starts_with(p.as_str())),
            _ => true,
        }
    }

    /// The manifest in `data`, or `None` when it isn't one (not JSON, or without `id`, `name` or any resource).
    pub fn parse(data: &[u8]) -> Option<Manifest> {
        let root = json::object(data)?;
        let id = json::text(&root, "id")?;
        let name = json::text(&root, "name")?;
        let resources: Vec<Resource> = root
            .get("resources")
            .and_then(Value::as_array)
            .map(|a| a.iter().filter_map(resource).collect())
            .unwrap_or_default();
        if resources.is_empty() {
            return None;
        }
        let hints = json::child(&root, "behaviorHints");
        let hint = |k: &str| hints.and_then(|h| json::boolean(h, k)).unwrap_or(false);
        Some(Manifest {
            id,
            name,
            version: json::text(&root, "version").unwrap_or_else(|| "0.0.0".into()),
            description: json::text(&root, "description"),
            logo: json::text(&root, "logo"),
            background: json::text(&root, "background"),
            types: json::strings(&root, "types").unwrap_or_default(),
            id_prefixes: json::strings(&root, "idPrefixes"),
            resources,
            catalogs: json::objects(Some(&root), "catalogs")
                .into_iter()
                .filter_map(catalog)
                .collect(),
            configurable: hint("configurable"),
            configuration_required: hint("configurationRequired"),
            raw: String::from_utf8_lossy(data).into_owned(),
        })
    }

    pub fn parse_str(text: &str) -> Option<Manifest> {
        Self::parse(text.as_bytes())
    }
}

fn resource(v: &Value) -> Option<Resource> {
    match v {
        Value::String(s) if !s.trim().is_empty() => Some(Resource {
            name: s.clone(),
            types: None,
            id_prefixes: None,
        }),
        Value::Object(o) => json::text(o, "name").map(|name| Resource {
            name,
            types: json::strings(o, "types"),
            id_prefixes: json::strings(o, "idPrefixes"),
        }),
        _ => None,
    }
}

fn catalog(obj: &Obj) -> Option<Catalog> {
    let kind = json::text(obj, "type")?;
    let id = json::text(obj, "id")?;
    let declared: Vec<Extra> = json::objects(Some(obj), "extra")
        .into_iter()
        .filter_map(|e| {
            Some(Extra {
                name: json::text(e, "name")?,
                is_required: json::boolean(e, "isRequired").unwrap_or(false),
                options: json::strings(e, "options").unwrap_or_default(),
            })
        })
        .collect();
    let required: HashSet<String> = json::strings(obj, "extraRequired")
        .unwrap_or_default()
        .into_iter()
        .collect();
    let legacy: Vec<Extra> = json::strings(obj, "extraSupported")
        .unwrap_or_default()
        .into_iter()
        .filter(|n| !declared.iter().any(|d| &d.name == n))
        .map(|n| Extra {
            is_required: required.contains(&n),
            name: n,
            options: vec![],
        })
        .collect();
    let genres = json::strings(obj, "genres").unwrap_or_default();
    let extra = declared
        .into_iter()
        .chain(legacy)
        .map(|mut e| {
            if required.contains(&e.name) {
                e.is_required = true;
            }
            if e.name == "genre" && e.options.is_empty() && !genres.is_empty() {
                e.options = genres.clone();
            }
            e
        })
        .collect();
    Some(Catalog {
        name: json::text(obj, "name").unwrap_or_else(|| id.clone()),
        kind,
        id,
        extra,
    })
}
