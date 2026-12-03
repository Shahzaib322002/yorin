//! Sync rows and the merge rule (contract § Merge rule), the same on every client and on the server.

use serde::{Deserialize, Serialize};
use serde_json::Value;

use crate::{keys, time, AccountError, Result};

#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash)]
pub enum Table {
    Library,
    Progress,
    Categories,
}

impl Table {
    pub const ALL: [Table; 3] = [Table::Library, Table::Progress, Table::Categories];

    pub fn name(self) -> &'static str {
        match self {
            Table::Library => "library",
            Table::Progress => "progress",
            Table::Categories => "categories",
        }
    }

    pub fn parse(s: &str) -> Option<Self> {
        Self::ALL.into_iter().find(|t| t.name() == s)
    }
}

/// A row as `sync_push` takes it and `sync_pull` returns it.
#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
pub struct WireRow {
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub item_key: Option<String>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub unit_key: Option<String>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub category_key: Option<String>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub kind: Option<String>,
    #[serde(default)]
    pub data: Value,
    /// ISO 8601 UTC with milliseconds.
    pub updated_at: String,
    #[serde(default)]
    pub deleted: bool,
    /// Server sequence number (pull only).
    #[serde(default, skip_serializing)]
    pub rev: Option<i64>,
}

/// A row with its time in ms and its key as the local mirror stores it (`item_key`, `item_key\nunit_key`, or the
/// `category_key`).
#[derive(Debug, Clone, PartialEq)]
pub struct Row {
    pub table: Table,
    pub key: String,
    /// Library only: `manga`, `anime`, `movie` or `tv`.
    pub kind: Option<String>,
    pub data: Value,
    pub updated_at: i64,
    pub deleted: bool,
}

impl Row {
    pub fn from_wire(table: Table, w: &WireRow) -> Result<Self> {
        let bad = |what: &str| AccountError::Invalid(format!("a {} row without {what}", table.name()));
        let key = match table {
            Table::Library => w.item_key.clone().ok_or_else(|| bad("item_key"))?,
            Table::Progress => keys::progress_key(
                w.item_key.as_deref().ok_or_else(|| bad("item_key"))?,
                w.unit_key.as_deref().ok_or_else(|| bad("unit_key"))?,
            ),
            Table::Categories => w.category_key.clone().ok_or_else(|| bad("category_key"))?,
        };
        Ok(Self {
            table,
            key,
            kind: w.kind.clone(),
            data: if w.data.is_object() {
                w.data.clone()
            } else {
                Value::Object(Default::default())
            },
            updated_at: time::parse_iso(&w.updated_at).ok_or_else(|| bad("a valid updated_at"))?,
            deleted: w.deleted,
        })
    }

    pub fn to_wire(&self) -> WireRow {
        let mut w = WireRow {
            item_key: None,
            unit_key: None,
            category_key: None,
            kind: None,
            data: self.data.clone(),
            updated_at: time::iso(self.updated_at),
            deleted: self.deleted,
            rev: None,
        };
        match self.table {
            Table::Library => {
                w.item_key = Some(self.key.clone());
                w.kind = self.kind.clone();
            }
            Table::Progress => {
                let (item, unit) = keys::split_progress_key(&self.key).unwrap_or((&self.key, ""));
                w.item_key = Some(item.to_string());
                w.unit_key = Some(unit.to_string());
            }
            Table::Categories => w.category_key = Some(self.key.clone()),
        }
        w
    }

    pub fn position_ms(&self) -> i64 {
        position_ms(&self.data)
    }
}

/// `data.position_ms`, missing counting as 0.
pub fn position_ms(data: &Value) -> i64 {
    data.get("position_ms")
        .and_then(|p| p.as_i64().or_else(|| p.as_f64().map(|f| f as i64)))
        .unwrap_or(0)
}

/// Whether `incoming` replaces `local`: no local row (and not a tombstone), a newer `updated_at`, or for progress
/// an equal time with a further position.
pub fn incoming_wins(
    table: Table,
    local: Option<(i64, &Value)>,
    incoming_at: i64,
    incoming: &Value,
    incoming_deleted: bool,
) -> bool {
    match local {
        None => !incoming_deleted,
        Some((local_at, local_data)) => {
            incoming_at > local_at
                || (table == Table::Progress
                    && incoming_at == local_at
                    && position_ms(incoming) > position_ms(local_data))
        }
    }
}

/// [`incoming_wins`] on two rows.
pub fn replaces(local: Option<&Row>, incoming: &Row) -> bool {
    incoming_wins(
        incoming.table,
        local.map(|l| (l.updated_at, &l.data)),
        incoming.updated_at,
        &incoming.data,
        incoming.deleted,
    )
}

#[cfg(test)]
mod tests {
    use super::*;

    /// Every case in `contracts/fixtures/sync/merge-cases.json`.
    #[test]
    fn merge_fixtures() {
        let text = include_str!("../../../../../contracts/fixtures/sync/merge-cases.json");
        let file: Value = serde_json::from_str(text).unwrap();
        let cases = file["cases"].as_array().unwrap();
        assert!(cases.len() >= 14);
        for case in cases {
            let name = case["name"].as_str().unwrap();
            let table = Table::parse(case["table"].as_str().unwrap()).unwrap();
            let parse = |v: &Value| -> Option<Row> {
                if v.is_null() {
                    return None;
                }
                let w: WireRow = serde_json::from_value(v.clone()).unwrap();
                Some(Row::from_wire(table, &w).unwrap())
            };
            let local = parse(&case["local"]);
            let incoming = parse(&case["incoming"]).unwrap();
            let got = if replaces(local.as_ref(), &incoming) {
                "incoming"
            } else {
                "local"
            };
            assert_eq!(got, case["expect"].as_str().unwrap(), "{name}");
        }
    }

    #[test]
    fn wire_round_trip() {
        let w: WireRow = serde_json::from_value(serde_json::json!({
            "item_key": "media:1:/a", "unit_key": "ep:1:3", "data": { "watched": true },
            "updated_at": "2026-12-01T10:00:00.12+00:00", "deleted": false, "rev": 42
        }))
        .unwrap();
        let row = Row::from_wire(Table::Progress, &w).unwrap();
        assert_eq!(row.key, "media:1:/a\nep:1:3");
        let back = serde_json::to_value(row.to_wire()).unwrap();
        assert_eq!(
            back,
            serde_json::json!({ "item_key": "media:1:/a", "unit_key": "ep:1:3", "data": { "watched": true },
                                "updated_at": "2026-12-01T10:00:00.120Z", "deleted": false })
        );
    }
}
