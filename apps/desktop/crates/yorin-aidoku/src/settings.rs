//! Settings a source declares in `settings.json` or from `get_settings` (iOS `AixSettings` and
//! `AixSettings+Postcard`). Groups and pages are flattened: the app shows one form per source.

use serde::{Deserialize, Serialize};
use serde_json::{json, Value as Json};

use crate::{
    defaults::{Kind, Value},
    postcard::{Failure, Reader},
};

#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
#[serde(tag = "type", rename_all = "kebab-case")]
pub enum SettingKind {
    Select {
        values: Vec<String>,
        titles: Option<Vec<String>>,
        default: Option<String>,
    },
    MultiSelect {
        values: Vec<String>,
        titles: Option<Vec<String>>,
        default: Option<Vec<String>>,
    },
    Toggle {
        subtitle: Option<String>,
        default: bool,
    },
    Stepper {
        minimum: f64,
        maximum: f64,
        step: Option<f64>,
        default: Option<f64>,
    },
    Segment {
        options: Vec<String>,
        default: Option<i32>,
    },
    Text {
        placeholder: Option<String>,
        secure: bool,
        default: Option<String>,
    },
    EditableList {
        default: Option<Vec<String>>,
    },
    /// Buttons, links and logins: shown as unsupported, never stored.
    Unsupported {
        kind: String,
    },
}

#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
pub struct Setting {
    pub key: String,
    pub title: String,
    pub kind: SettingKind,
}

impl Setting {
    /// The type of value the source reads back with `defaults.get`.
    pub fn value_kind(&self) -> Option<Kind> {
        Some(match self.kind {
            SettingKind::Select { .. } | SettingKind::Text { .. } => Kind::String,
            SettingKind::MultiSelect { .. } | SettingKind::EditableList { .. } => Kind::StringArray,
            SettingKind::Toggle { .. } => Kind::Bool,
            SettingKind::Stepper { .. } => Kind::Float,
            SettingKind::Segment { .. } => Kind::Int,
            SettingKind::Unsupported { .. } => return None,
        })
    }

    /// The default as `defaults.get` returns it before the user changes anything.
    pub fn default_value(&self) -> Option<Value> {
        match &self.kind {
            SettingKind::Select { default, .. } => default.clone().map(Value::String),
            SettingKind::MultiSelect { default, .. } => default.clone().map(Value::StringArray),
            SettingKind::Toggle { default, .. } => Some(Value::Bool(*default)),
            SettingKind::Stepper { default, .. } => default.map(|d| Value::Float(d as f32)),
            SettingKind::Segment { default, .. } => default.map(Value::Int),
            SettingKind::Text { default, .. } => default.clone().map(Value::String),
            SettingKind::EditableList { default } => default.clone().map(Value::StringArray),
            SettingKind::Unsupported { .. } => None,
        }
    }

    /// The settings in a `settings.json`, flattened.
    pub fn parse_json(data: &[u8]) -> Result<Vec<Setting>, String> {
        let nodes: Vec<Node> = serde_json::from_slice(data).map_err(|e| e.to_string())?;
        Ok(nodes.into_iter().flat_map(Node::settings).collect())
    }

    /// One setting from `get_settings`, or a group's or page's settings flattened.
    pub fn decode(r: &mut Reader) -> Result<Vec<Setting>, Failure> {
        let type_name = r.string()?;
        let key = r.string()?;
        let title = r.string()?;
        r.opt_string()?; // notification
        r.opt_string()?; // requires
        r.opt_string()?; // requires_false
        r.opt_strings()?; // refreshes
        let variant = r.varint()?;
        let kind = match variant {
            0 => {
                // Group { footer, items }
                r.opt_string()?;
                return Ok(r.array(Setting::decode)?.into_iter().flatten().collect());
            }
            10 => {
                // Page { items, inline_title, auth_to_open, icon, info }
                let items: Vec<Setting> = r.array(Setting::decode)?.into_iter().flatten().collect();
                r.opt_bool()?;
                r.opt_bool()?;
                r.optional(skip_page_icon)?;
                r.opt_string()?;
                return Ok(items);
            }
            1 | 2 | 12 => {
                let values = r.strings()?;
                let titles = r.opt_strings()?;
                if variant == 12 {
                    SettingKind::Select {
                        values,
                        titles,
                        default: r.opt_string()?,
                    }
                } else {
                    r.opt_bool()?; // auth_to_open
                    if variant == 1 {
                        SettingKind::Select {
                            values,
                            titles,
                            default: r.opt_string()?,
                        }
                    } else {
                        SettingKind::MultiSelect {
                            values,
                            titles,
                            default: r.opt_strings()?,
                        }
                    }
                }
            }
            3 => {
                let subtitle = r.opt_string()?;
                r.opt_bool()?;
                SettingKind::Toggle {
                    subtitle,
                    default: r.bool()?,
                }
            }
            4 => SettingKind::Stepper {
                minimum: r.f64()?,
                maximum: r.f64()?,
                step: r.optional(|r| r.f64())?,
                default: r.optional(|r| r.f64())?,
            },
            5 => SettingKind::Segment {
                options: r.strings()?,
                default: r.optional(|r| r.i32())?,
            },
            6 => {
                let placeholder = r.opt_string()?;
                r.optional(|r| r.i32())?;
                r.opt_bool()?;
                r.optional(|r| r.i32())?;
                r.optional(|r| r.i32())?;
                let secure = r.opt_bool()?.unwrap_or(false);
                SettingKind::Text {
                    placeholder,
                    secure,
                    default: r.opt_string()?,
                }
            }
            7 => SettingKind::Unsupported { kind: type_name },
            8 => {
                r.string()?;
                r.opt_bool()?;
                SettingKind::Unsupported { kind: type_name }
            }
            9 => {
                // Login { method, url, url_key, logout_title, pkce, token_url, callback_scheme, use_email,
                // local_storage_keys, clear_cookies_on_log_out }
                r.string()?;
                r.opt_string()?;
                r.opt_string()?;
                r.opt_string()?;
                r.bool()?;
                r.opt_string()?;
                r.opt_string()?;
                r.bool()?;
                r.opt_strings()?;
                r.bool()?;
                SettingKind::Unsupported { kind: type_name }
            }
            11 => {
                r.optional(|r| r.i32())?;
                r.bool()?;
                r.opt_string()?;
                SettingKind::EditableList {
                    default: r.opt_strings()?,
                }
            }
            other => return Err(Failure(format!("Unknown setting variant {other}"))),
        };
        Ok(vec![Setting { key, title, kind }])
    }

    /// The setting for the settings screen, with its current value.
    pub fn to_view(&self, current: Option<Value>) -> Json {
        let value = current
            .or_else(|| self.default_value())
            .map(|v| v.to_json())
            .unwrap_or(Json::Null);
        let options = |values: &[String], titles: &Option<Vec<String>>| -> Vec<Json> {
            values
                .iter()
                .enumerate()
                .map(|(i, v)| {
                    let title = titles.as_ref().and_then(|t| t.get(i)).unwrap_or(v);
                    json!({ "value": v, "title": title })
                })
                .collect()
        };
        let mut view = json!({ "key": self.key, "title": self.title, "value": value });
        let extra = match &self.kind {
            SettingKind::Select { values, titles, .. } => {
                json!({ "kind": "select", "options": options(values, titles) })
            }
            SettingKind::MultiSelect { values, titles, .. } => {
                json!({ "kind": "multi-select", "options": options(values, titles) })
            }
            SettingKind::Toggle { subtitle, .. } => json!({ "kind": "toggle", "subtitle": subtitle }),
            SettingKind::Stepper {
                minimum, maximum, step, ..
            } => {
                json!({ "kind": "stepper", "min": minimum, "max": maximum, "step": step.unwrap_or(1.0) })
            }
            SettingKind::Segment { options: o, .. } => {
                let opts: Vec<Json> = o
                    .iter()
                    .enumerate()
                    .map(|(i, t)| json!({ "value": i, "title": t }))
                    .collect();
                json!({ "kind": "segment", "options": opts })
            }
            SettingKind::Text {
                placeholder, secure, ..
            } => {
                json!({ "kind": "text", "placeholder": placeholder, "secure": secure })
            }
            SettingKind::EditableList { .. } => json!({ "kind": "list" }),
            SettingKind::Unsupported { kind } => json!({ "kind": "unsupported", "type": kind }),
        };
        if let (Some(v), Some(e)) = (view.as_object_mut(), extra.as_object()) {
            v.extend(e.clone());
        }
        view
    }
}

fn skip_page_icon(r: &mut Reader) -> Result<(), Failure> {
    if r.string()? == "system" {
        r.string()?;
        r.string()?;
        r.optional(|r| r.i32())?;
    } else {
        r.string()?;
    }
    Ok(())
}

/// A node of `settings.json`: a setting, or a group or page holding more.
#[derive(Deserialize)]
#[serde(rename_all = "camelCase")]
struct Node {
    #[serde(rename = "type")]
    kind: String,
    key: Option<String>,
    title: Option<String>,
    items: Option<Vec<Node>>,
    values: Option<Vec<String>>,
    titles: Option<Vec<String>>,
    options: Option<Vec<String>>,
    subtitle: Option<String>,
    placeholder: Option<String>,
    secure: Option<bool>,
    minimum_value: Option<f64>,
    maximum_value: Option<f64>,
    step_value: Option<f64>,
    #[serde(rename = "default")]
    default: Option<Json>,
}

impl Node {
    fn settings(self) -> Vec<Setting> {
        if self.kind == "group" || self.kind == "page" {
            if let Some(items) = self.items {
                return items.into_iter().flat_map(Node::settings).collect();
            }
        }
        let Some(key) = self.key.clone() else { return vec![] };
        let strings = |d: &Option<Json>| -> Option<Vec<String>> {
            d.as_ref()?
                .as_array()
                .map(|a| a.iter().filter_map(|v| v.as_str().map(String::from)).collect())
        };
        let d = &self.default;
        let kind = match self.kind.as_str() {
            "select" | "picker" => SettingKind::Select {
                values: self.values.unwrap_or_default(),
                titles: self.titles,
                default: d.as_ref().and_then(Json::as_str).map(String::from),
            },
            "multi-select" => SettingKind::MultiSelect {
                values: self.values.unwrap_or_default(),
                titles: self.titles,
                default: strings(d),
            },
            "switch" => SettingKind::Toggle {
                subtitle: self.subtitle,
                default: d.as_ref().and_then(Json::as_bool).unwrap_or(false),
            },
            "stepper" => SettingKind::Stepper {
                minimum: self.minimum_value.unwrap_or(1.0),
                maximum: self.maximum_value.unwrap_or(10.0),
                step: self.step_value,
                default: d.as_ref().and_then(Json::as_f64),
            },
            "segment" => SettingKind::Segment {
                options: self.options.unwrap_or_default(),
                default: d.as_ref().and_then(Json::as_f64).map(|v| v as i32),
            },
            "text" => SettingKind::Text {
                placeholder: self.placeholder,
                secure: self.secure.unwrap_or(false),
                default: d.as_ref().and_then(Json::as_str).map(String::from),
            },
            "editable-list" => SettingKind::EditableList { default: strings(d) },
            other => SettingKind::Unsupported { kind: other.into() },
        };
        vec![Setting {
            title: self.title.unwrap_or_else(|| key.clone()),
            key,
            kind,
        }]
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn flattens_settings_json() {
        let s = Setting::parse_json(
            br#"[{"type":"group","title":"General","items":[
                {"type":"switch","key":"nsfw","title":"Show adult titles","default":true},
                {"type":"select","key":"quality","title":"Quality","values":["hd","sd"],"titles":["High","Low"],"default":"hd"},
                {"type":"button","key":"clear","title":"Clear"}
            ]}]"#,
        )
        .unwrap();
        assert_eq!(s.len(), 3);
        assert_eq!(s[0].default_value(), Some(Value::Bool(true)));
        assert_eq!(s[1].value_kind(), Some(Kind::String));
        assert_eq!(s[2].value_kind(), None);
        let view = s[1].to_view(None);
        assert_eq!(view["kind"], "select");
        assert_eq!(view["value"], "hd");
        assert_eq!(view["options"][0]["title"], "High");
    }
}
