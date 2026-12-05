//! A source's stored settings as the `defaults` imports see them (iOS `AixDefaults`). Values are JSON in the app's
//! per-source preference store, so the settings screen and the source read and write the same values. Each read is
//! converted to the type the source declared for that key.

use std::{collections::HashMap, sync::Arc};

use base64::Engine as _;
use serde_json::{json, Value as Json};

use crate::postcard::{Reader, Writer};

/// Raw values of the `kind` argument of `defaults.set`.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Kind {
    Data,
    Bool,
    Int,
    Float,
    String,
    StringArray,
    Null,
}

impl Kind {
    pub fn from_raw(raw: u8) -> Option<Self> {
        Some(match raw {
            0 => Kind::Data,
            1 => Kind::Bool,
            2 => Kind::Int,
            3 => Kind::Float,
            4 => Kind::String,
            5 => Kind::StringArray,
            6 => Kind::Null,
            _ => return None,
        })
    }
}

#[derive(Debug, Clone, PartialEq)]
pub enum Value {
    /// Already postcard-encoded by the source (`defaults_set_data`).
    Data(Vec<u8>),
    Bool(bool),
    Int(i32),
    Float(f32),
    String(String),
    StringArray(Vec<String>),
}

impl Value {
    /// The postcard encoding `defaults.get` hands to the source.
    pub fn encoded(&self) -> Vec<u8> {
        Writer::encode(|w| match self {
            Value::Data(b) => w.raw(b),
            Value::Bool(v) => w.bool(*v),
            Value::Int(v) => w.int(*v as i64),
            Value::Float(v) => w.f32(*v),
            Value::String(v) => w.string(v),
            Value::StringArray(v) => w.strings(v),
        })
    }

    /// Decodes what `defaults.set` received.
    pub fn decode(kind: Kind, bytes: &[u8]) -> Option<Self> {
        let mut r = Reader::new(bytes);
        Some(match kind {
            Kind::Data => Value::Data(bytes.to_vec()),
            Kind::Bool => Value::Bool(r.bool().ok()?),
            Kind::Int => Value::Int(r.i32().ok()?),
            Kind::Float => Value::Float(r.f32().ok()?),
            Kind::String => Value::String(r.string().ok()?),
            Kind::StringArray => Value::StringArray(r.strings().ok()?),
            Kind::Null => return None,
        })
    }

    pub fn to_json(&self) -> Json {
        match self {
            Value::Data(b) => json!({ "data": base64::engine::general_purpose::STANDARD.encode(b) }),
            Value::Bool(v) => json!(v),
            Value::Int(v) => json!(v),
            Value::Float(v) => json!(v),
            Value::String(v) => json!(v),
            Value::StringArray(v) => json!(v),
        }
    }

    /// A stored JSON value as `kind` (numbers from text, a single string as a list…), or inferred without one.
    pub fn from_json(json: &Json, kind: Option<Kind>) -> Option<Self> {
        let Some(kind) = kind else { return Self::infer(json) };
        Some(match kind {
            Kind::Data => Value::Data(
                base64::engine::general_purpose::STANDARD
                    .decode(json.get("data")?.as_str()?)
                    .ok()?,
            ),
            Kind::Bool => Value::Bool(match json {
                Json::Bool(b) => *b,
                Json::Number(n) => n.as_f64()? != 0.0,
                Json::String(s) => matches!(s.to_lowercase().as_str(), "true" | "1" | "yes"),
                _ => return None,
            }),
            Kind::Int => Value::Int(number(json)? as i32),
            Kind::Float => Value::Float(number(json)? as f32),
            Kind::String => Value::String(match json {
                Json::String(s) => s.clone(),
                Json::Number(n) => n.to_string(),
                Json::Bool(b) => b.to_string(),
                _ => return None,
            }),
            Kind::StringArray => Value::StringArray(match json {
                Json::Array(items) => items.iter().filter_map(|v| v.as_str().map(String::from)).collect(),
                Json::String(s) => vec![s.clone()],
                _ => return None,
            }),
            Kind::Null => return None,
        })
    }

    fn infer(json: &Json) -> Option<Self> {
        match json {
            Json::Bool(b) => Some(Value::Bool(*b)),
            Json::Number(n) if n.is_i64() => Some(Value::Int(n.as_i64()? as i32)),
            Json::Number(n) => Some(Value::Float(n.as_f64()? as f32)),
            Json::String(s) => Some(Value::String(s.clone())),
            Json::Array(_) => Self::from_json(json, Some(Kind::StringArray)),
            Json::Object(_) => Self::from_json(json, Some(Kind::Data)),
            Json::Null => None,
        }
    }
}

fn number(json: &Json) -> Option<f64> {
    match json {
        Json::Number(n) => n.as_f64(),
        Json::String(s) => s.trim().parse().ok(),
        Json::Bool(b) => Some(*b as i32 as f64),
        _ => None,
    }
}

/// Where a source's settings are kept: JSON text per key (`None` removes the key).
pub trait SettingsStore: Send + Sync + 'static {
    fn get(&self, key: &str) -> Option<String>;
    fn set(&self, key: &str, json: Option<&str>);
}

/// In-memory settings (tests).
#[derive(Default)]
pub struct MemoryStore(pub std::sync::Mutex<HashMap<String, String>>);

impl SettingsStore for MemoryStore {
    fn get(&self, key: &str) -> Option<String> {
        self.0.lock().ok()?.get(key).cloned()
    }

    fn set(&self, key: &str, json: Option<&str>) {
        if let Ok(mut map) = self.0.lock() {
            match json {
                Some(v) => map.insert(key.into(), v.into()),
                None => map.remove(key),
            };
        }
    }
}

pub struct Defaults {
    store: Arc<dyn SettingsStore>,
    kinds: HashMap<String, Kind>,
    fallbacks: HashMap<String, Value>,
}

impl Defaults {
    /// `kinds`: the type of each declared setting; `fallbacks`: what a setting reads as before anything is stored.
    pub fn new(store: Arc<dyn SettingsStore>, kinds: HashMap<String, Kind>, fallbacks: HashMap<String, Value>) -> Self {
        Self {
            store,
            kinds,
            fallbacks,
        }
    }

    pub fn get(&self, key: &str) -> Option<Value> {
        let stored = self
            .store
            .get(key)
            .and_then(|text| serde_json::from_str::<Json>(&text).ok())
            .and_then(|json| Value::from_json(&json, self.kinds.get(key).copied()));
        stored.or_else(|| self.fallbacks.get(key).cloned())
    }

    pub fn set(&self, key: &str, value: Option<&Value>) {
        let json = value.map(|v| v.to_json().to_string());
        self.store.set(key, json.as_deref());
    }

    /// The raw stored JSON, for the settings screen.
    pub fn stored_json(&self, key: &str) -> Option<Json> {
        self.get(key).map(|v| v.to_json())
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn reads_back_as_the_declared_kind() {
        let store = Arc::new(MemoryStore::default());
        let kinds = HashMap::from([("n".to_string(), Kind::Int), ("langs".to_string(), Kind::StringArray)]);
        let fallbacks = HashMap::from([("langs".to_string(), Value::StringArray(vec!["en".into()]))]);
        let d = Defaults::new(store.clone(), kinds, fallbacks);
        assert_eq!(d.get("langs"), Some(Value::StringArray(vec!["en".into()])));
        store.set("n", Some("\"12\""));
        assert_eq!(d.get("n"), Some(Value::Int(12)));
        store.set("langs", Some("\"fr\""));
        assert_eq!(d.get("langs"), Some(Value::StringArray(vec!["fr".into()])));
        d.set("blob", Some(&Value::Data(vec![1, 2, 3])));
        assert_eq!(d.get("blob"), Some(Value::Data(vec![1, 2, 3])));
        assert_eq!(Value::Int(-1).encoded(), vec![1]);
    }
}
