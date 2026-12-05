//! Filters a source declares in `filters.json` or from `get_filters` (iOS `AixFilters`), shown with the app's filter
//! sheet: they become the SDK filter JSON the sheet draws (`src/lib/manga/filters.ts`), and the states the sheet sends
//! back are matched to these filters by position.

use serde::Deserialize;
use serde_json::{json, Value as Json};

use crate::{
    models::FilterValue,
    postcard::{Failure, Reader},
};

#[derive(Debug, Clone, PartialEq)]
pub enum FilterKind {
    Text,
    Sort {
        options: Vec<String>,
        default_index: Option<i32>,
        default_ascending: bool,
    },
    Check {
        name: Option<String>,
        can_exclude: bool,
        default: Option<bool>,
    },
    Select {
        options: Vec<String>,
        ids: Option<Vec<String>>,
        default: Option<String>,
    },
    MultiSelect {
        can_exclude: bool,
        options: Vec<String>,
        ids: Option<Vec<String>>,
        included: Vec<String>,
        excluded: Vec<String>,
    },
    Note(String),
    Range,
}

#[derive(Debug, Clone, PartialEq)]
pub struct Filter {
    pub id: String,
    pub title: Option<String>,
    pub kind: FilterKind,
}

#[derive(Deserialize)]
#[serde(rename_all = "camelCase")]
struct RawFilter {
    #[serde(rename = "type")]
    kind: String,
    id: Option<String>,
    title: Option<String>,
    name: Option<String>,
    #[serde(default)]
    options: Vec<String>,
    ids: Option<Vec<String>>,
    can_exclude: Option<bool>,
    text: Option<String>,
    #[serde(rename = "default")]
    default: Option<Json>,
    default_included: Option<Vec<String>>,
    default_excluded: Option<Vec<String>>,
}

impl Filter {
    /// `filters.json`.
    pub fn parse_json(data: &[u8]) -> Result<Vec<Filter>, String> {
        let raw: Vec<RawFilter> = serde_json::from_slice(data).map_err(|e| e.to_string())?;
        raw.into_iter().map(Self::from_raw).collect()
    }

    fn from_raw(r: RawFilter) -> Result<Filter, String> {
        // "If not provided, it defaults to the title, and then the filter type."
        let id = r.id.clone().or(r.title.clone()).unwrap_or(r.kind.clone());
        let title = r
            .title
            .clone()
            .or(if r.kind == "check" { None } else { r.name.clone() });
        let can_exclude = r.can_exclude.unwrap_or(false);
        let kind = match r.kind.as_str() {
            "text" => FilterKind::Text,
            "sort" => FilterKind::Sort {
                options: r.options,
                default_index: r
                    .default
                    .as_ref()
                    .and_then(|d| d.get("index"))
                    .and_then(Json::as_i64)
                    .map(|i| i as i32),
                default_ascending: r
                    .default
                    .as_ref()
                    .and_then(|d| d.get("ascending"))
                    .and_then(Json::as_bool)
                    .unwrap_or(false),
            },
            "check" => FilterKind::Check {
                name: r.name,
                can_exclude,
                default: r.default.as_ref().and_then(Json::as_bool),
            },
            "select" => FilterKind::Select {
                options: r.options,
                ids: r.ids,
                default: r.default.as_ref().and_then(Json::as_str).map(String::from),
            },
            "multi-select" => FilterKind::MultiSelect {
                can_exclude,
                options: r.options,
                ids: r.ids,
                included: r.default_included.unwrap_or_default(),
                excluded: r.default_excluded.unwrap_or_default(),
            },
            "note" => FilterKind::Note(r.text.unwrap_or_default()),
            "range" => FilterKind::Range,
            other => return Err(format!("Unknown filter type {other}")),
        };
        Ok(Filter { id, title, kind })
    }

    /// A filter from `get_filters`, which serialises the same fields as `filters.json`, in order.
    pub fn decode(r: &mut Reader) -> Result<Filter, Failure> {
        let id = r.opt_string()?;
        let title = r.opt_string()?;
        let _hide_from_header = r.opt_bool()?;
        let kind_name = r.string()?;
        let kind = match kind_name.as_str() {
            "text" => {
                r.opt_string()?;
                FilterKind::Text
            }
            "sort" => {
                let _can_ascend = r.opt_bool()?;
                let options = r.strings()?;
                let default = r.optional(|r| Ok((r.i32()?, r.bool()?)))?;
                FilterKind::Sort {
                    options,
                    default_index: default.map(|d| d.0),
                    default_ascending: default.map(|d| d.1).unwrap_or(false),
                }
            }
            "check" => FilterKind::Check {
                name: r.opt_string()?,
                can_exclude: r.opt_bool()?.unwrap_or(false),
                default: r.opt_bool()?,
            },
            "select" => {
                r.opt_bool()?;
                r.opt_bool()?;
                FilterKind::Select {
                    options: r.strings()?,
                    ids: r.opt_strings()?,
                    default: r.opt_string()?,
                }
            }
            "multi-select" => {
                r.opt_bool()?;
                let can_exclude = r.opt_bool()?.unwrap_or(false);
                r.opt_bool()?;
                FilterKind::MultiSelect {
                    can_exclude,
                    options: r.strings()?,
                    ids: r.opt_strings()?,
                    included: r.opt_strings()?.unwrap_or_default(),
                    excluded: r.opt_strings()?.unwrap_or_default(),
                }
            }
            "note" => FilterKind::Note(r.string()?),
            "range" => {
                r.optional(|r| r.f32())?;
                r.optional(|r| r.f32())?;
                r.opt_bool()?;
                FilterKind::Range
            }
            other => return Err(Failure(format!("Unknown filter type {other}"))),
        };
        let id = id.or(title.clone()).unwrap_or(kind_name);
        Ok(Filter { id, title, kind })
    }

    pub fn display_name(&self) -> &str {
        self.title.as_deref().unwrap_or(&self.id)
    }

    fn default_select_index(options: &[String], ids: &Option<Vec<String>>, value: &Option<String>) -> Option<usize> {
        let v = value.as_ref()?;
        ids.as_ref()
            .unwrap_or(&options.to_vec())
            .iter()
            .position(|x| x == v)
            .or_else(|| options.iter().position(|x| x == v))
    }

    /// The filter as the sheet's JSON, in its default state.
    pub fn to_json(&self) -> Json {
        let name = self.display_name();
        match &self.kind {
            FilterKind::Text => json!({ "type": "text", "name": name, "state": "" }),
            FilterKind::Sort {
                options,
                default_index,
                default_ascending,
            } => json!({
                "type": "sort", "name": name, "values": options,
                "state": default_index.map(|i| json!({ "index": i, "ascending": default_ascending })),
            }),
            FilterKind::Check {
                name: label,
                can_exclude,
                default,
            } => {
                let label = label.as_deref().unwrap_or(name);
                if *can_exclude {
                    let state = match default {
                        Some(true) => 1,
                        Some(false) => 2,
                        None => 0,
                    };
                    json!({ "type": "tristate", "name": label, "state": state })
                } else {
                    json!({ "type": "checkbox", "name": label, "state": default.unwrap_or(false) })
                }
            }
            FilterKind::Select { options, ids, default } => json!({
                "type": "select", "name": name, "values": options,
                "state": Self::default_select_index(options, ids, default).unwrap_or(0),
            }),
            FilterKind::MultiSelect {
                can_exclude,
                options,
                ids,
                included,
                excluded,
            } => {
                let values = ids.clone().unwrap_or_else(|| options.clone());
                let children: Vec<Json> = options
                    .iter()
                    .zip(values)
                    .map(|(option, value)| {
                        if *can_exclude {
                            let state = if included.contains(&value) {
                                1
                            } else if excluded.contains(&value) {
                                2
                            } else {
                                0
                            };
                            json!({ "type": "tristate", "name": option, "state": state })
                        } else {
                            json!({ "type": "checkbox", "name": option, "state": included.contains(&value) })
                        }
                    })
                    .collect();
                json!({ "type": "group", "name": name, "state": children })
            }
            FilterKind::Note(text) => json!({ "type": "header", "name": text }),
            FilterKind::Range => json!({ "type": "group", "name": name, "state": [
                { "type": "text", "name": "From", "state": "" },
                { "type": "text", "name": "To", "state": "" },
            ]}),
        }
    }

    /// What to send for the sheet's state `state` of this filter, or `None` in the default state (sources treat
    /// that as "not set").
    pub fn value(&self, state: &Json) -> Option<FilterValue> {
        let s = state.get("state")?;
        let id = self.id.clone();
        match &self.kind {
            FilterKind::Text => {
                let v = s.as_str()?;
                (!v.is_empty()).then(|| FilterValue::Text { id, value: v.into() })
            }
            FilterKind::Sort { .. } => Some(FilterValue::Sort {
                id,
                index: s.get("index")?.as_i64()? as i32,
                ascending: s.get("ascending").and_then(Json::as_bool).unwrap_or(false),
            }),
            FilterKind::Check { .. } => match s {
                Json::Bool(true) => Some(FilterValue::Check { id, value: 1 }),
                Json::Number(n) if n.as_i64() == Some(1) => Some(FilterValue::Check { id, value: 1 }),
                Json::Number(n) if n.as_i64() == Some(2) => Some(FilterValue::Check { id, value: 0 }),
                _ => None,
            },
            FilterKind::Select { options, ids, default } => {
                let index = s.as_u64()? as usize;
                if index >= options.len() || index == Self::default_select_index(options, ids, default).unwrap_or(0) {
                    return None;
                }
                let values = ids.as_ref().unwrap_or(options);
                Some(FilterValue::Select {
                    id,
                    value: values.get(index).unwrap_or(&options[index]).clone(),
                })
            }
            FilterKind::MultiSelect { options, ids, .. } => {
                let values = ids.as_ref().unwrap_or(options);
                let (mut included, mut excluded) = (vec![], vec![]);
                for (value, child) in values.iter().zip(s.as_array()?) {
                    match child.get("state") {
                        Some(Json::Bool(true)) => included.push(value.clone()),
                        Some(Json::Number(n)) if n.as_i64() == Some(1) => included.push(value.clone()),
                        Some(Json::Number(n)) if n.as_i64() == Some(2) => excluded.push(value.clone()),
                        _ => {}
                    }
                }
                (!included.is_empty() || !excluded.is_empty()).then_some(FilterValue::MultiSelect {
                    id,
                    included,
                    excluded,
                })
            }
            FilterKind::Range => {
                let bounds: Vec<Option<f32>> = s
                    .as_array()?
                    .iter()
                    .map(|c| {
                        c.get("state")
                            .and_then(Json::as_str)
                            .and_then(|t| t.trim().parse().ok())
                    })
                    .collect();
                let from = bounds.first().copied().flatten();
                let to = bounds.get(1).copied().flatten();
                (from.is_some() || to.is_some()).then_some(FilterValue::Range { id, from, to })
            }
            FilterKind::Note(_) => None,
        }
    }
}

/// The values to send for the sheet's `states`, matched by position.
pub fn values(filters: &[Filter], states: &Json) -> Vec<FilterValue> {
    let Some(states) = states.as_array() else { return vec![] };
    filters.iter().zip(states).filter_map(|(f, s)| f.value(s)).collect()
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn maps_filters_to_the_sheet_and_back() {
        let filters = Filter::parse_json(
            br#"[
              {"type":"text","title":"Author","id":"author"},
              {"type":"sort","title":"Sort","options":["Latest","Popular"],"default":{"index":0,"ascending":false}},
              {"type":"select","title":"Status","options":["Any","Ongoing"],"ids":["","ongoing"]},
              {"type":"multi-select","title":"Genres","canExclude":true,"options":["Action","Drama"],"ids":["1","2"]},
              {"type":"check","id":"adult","name":"Adult","canExclude":false},
              {"type":"note","text":"Hello"}
            ]"#,
        )
        .unwrap();
        let mut sheet: Vec<Json> = filters.iter().map(Filter::to_json).collect();
        assert_eq!(sheet[3]["type"], "group");
        assert_eq!(sheet[5]["type"], "header");
        assert!(values(&filters, &Json::Array(sheet.clone())).len() == 1); // only the sort has a default
        sheet[0]["state"] = json!("Someone");
        sheet[2]["state"] = json!(1);
        sheet[3]["state"][0]["state"] = json!(1);
        sheet[3]["state"][1]["state"] = json!(2);
        sheet[4]["state"] = json!(true);
        let v = values(&filters, &Json::Array(sheet));
        assert!(v.contains(&FilterValue::Text {
            id: "author".into(),
            value: "Someone".into()
        }));
        assert!(v.contains(&FilterValue::Select {
            id: "Status".into(),
            value: "ongoing".into()
        }));
        assert!(v.contains(&FilterValue::MultiSelect {
            id: "Genres".into(),
            included: vec!["1".into()],
            excluded: vec!["2".into()]
        }));
        assert!(v.contains(&FilterValue::Check {
            id: "adult".into(),
            value: 1
        }));
    }
}
