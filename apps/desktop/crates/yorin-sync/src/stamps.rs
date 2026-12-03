//! `sync_changes` / `media_sync_changes` by entity, key and field (`SyncStamps` in `SyncLocalState.swift`), and
//! the other-device positions table (`SyncPositionSchema` in `SyncPosition.swift`).

use std::collections::HashMap;

use yorin_db::rusqlite::{params, Connection};

use crate::model::{Millis, SyncPositionDevice};

#[derive(Debug, Default, Clone)]
pub(crate) struct Stamps {
    pub(crate) entries: HashMap<String, HashMap<String, HashMap<String, Millis>>>,
}

impl Stamps {
    pub(crate) fn get(&self, entity: &str, key: &str, field: &str) -> Millis {
        self.entries
            .get(entity)
            .and_then(|e| e.get(key))
            .and_then(|f| f.get(field))
            .copied()
            .unwrap_or(0)
    }

    /// `table` is `sync_changes` or `media_sync_changes`.
    pub(crate) fn read(conn: &Connection, table: &str) -> yorin_db::rusqlite::Result<Self> {
        let mut stamps = Stamps::default();
        let mut stmt = conn.prepare(&format!("SELECT entity, key, field, updated_at FROM {table}"))?;
        let mut rows = stmt.query([])?;
        while let Some(row) = rows.next()? {
            let (entity, key, field): (String, String, String) = (row.get(0)?, row.get(1)?, row.get(2)?);
            stamps
                .entries
                .entry(entity)
                .or_default()
                .entry(key)
                .or_default()
                .insert(field, row.get(3)?);
        }
        Ok(stamps)
    }

    /// Tracker entries removed here (a `deleted` stamp), by parent key and tracker id (`trackTombstones`).
    pub(crate) fn track_tombstones(&self) -> HashMap<String, HashMap<i64, Millis>> {
        let mut result: HashMap<String, HashMap<i64, Millis>> = HashMap::new();
        for (key, fields) in self.entries.get("track").into_iter().flatten() {
            let Some(&deleted) = fields.get("deleted") else {
                continue;
            };
            let Some((parent, id)) = key.rsplit_once('\n') else {
                continue;
            };
            let Ok(id) = id.parse::<i64>() else { continue };
            result.entry(parent.to_owned()).or_default().insert(id, deleted);
        }
        result
    }
}

/// A position another device set (`SyncPositionSchema.Entry`).
#[derive(Debug, Clone)]
pub(crate) struct PositionEntry {
    pub(crate) device: Option<SyncPositionDevice>,
    pub(crate) updated_at: Millis,
}

impl PositionEntry {
    pub(crate) fn from_row(device_id: String, device_name: String, updated_at: Millis) -> Self {
        Self {
            device: (!device_id.is_empty()).then_some(SyncPositionDevice {
                id: device_id,
                name: device_name,
            }),
            updated_at,
        }
    }
}

/// `table` is `sync_position_devices` or `media_sync_position_devices`.
pub(crate) fn read_positions(
    conn: &Connection,
    table: &str,
) -> yorin_db::rusqlite::Result<HashMap<String, PositionEntry>> {
    let mut stmt = conn.prepare(&format!("SELECT key, device_id, device_name, updated_at FROM {table}"))?;
    let rows = stmt.query_map([], |r| {
        Ok((
            r.get::<_, String>(0)?,
            PositionEntry::from_row(r.get(1)?, r.get(2)?, r.get(3)?),
        ))
    })?;
    rows.collect()
}

/// The device behind a position stamped at `stamp`: another device's when the recorded entry is for that same
/// change, else this device (`local`). Nil when the position never changed (`SyncPositionSchema.device`).
pub(crate) fn position_device(
    entry: Option<&PositionEntry>,
    stamp: Millis,
    local: Option<&SyncPositionDevice>,
) -> Option<SyncPositionDevice> {
    if stamp <= 0 {
        return None;
    }
    match entry {
        Some(entry) if entry.updated_at == stamp => entry.device.clone(),
        _ => local.cloned(),
    }
}

/// Remembers that the position at `key` now comes from `device` (nil: unknown) (`SyncPositionSchema.record`).
pub(crate) fn record_position(
    conn: &Connection,
    table: &str,
    device: Option<&SyncPositionDevice>,
    key: &str,
    time: Millis,
) -> yorin_db::rusqlite::Result<()> {
    conn.execute(
        &format!(
            "INSERT INTO {table}(key, device_id, device_name, updated_at) VALUES (?, ?, ?, ?) \
             ON CONFLICT(key) DO UPDATE SET device_id = excluded.device_id, device_name = excluded.device_name, \
             updated_at = excluded.updated_at"
        ),
        params![
            key,
            device.map_or("", |d| d.id.as_str()),
            device.map_or("", |d| d.name.as_str()),
            time
        ],
    )?;
    Ok(())
}

/// Records a merged change time unless this device already has it (`SyncApplier.stamp`).
pub(crate) fn stamp(
    conn: &Connection,
    table: &str,
    local: &Stamps,
    time: Millis,
    entity: &str,
    key: &str,
    field: &str,
) -> yorin_db::rusqlite::Result<()> {
    if time <= 0 || time <= local.get(entity, key, field) {
        return Ok(());
    }
    conn.execute(
        &format!(
            "INSERT INTO {table}(entity, key, field, updated_at) VALUES (?, ?, ?, ?) \
             ON CONFLICT(entity, key, field) DO UPDATE SET updated_at = MAX(updated_at, excluded.updated_at)"
        ),
        params![entity, key, field, time],
    )?;
    Ok(())
}

/// While sync applies other devices' changes, the triggers are off (`sync_flags.suppress`), so the changes land
/// with the other devices' times instead of "now" (`AppDatabase.applySync`). Shared by manga and media.
pub(crate) fn set_suppressed(conn: &Connection, on: bool) -> yorin_db::rusqlite::Result<()> {
    conn.execute("UPDATE sync_flags SET suppress = ? WHERE id = 1", [on as i64])?;
    Ok(())
}
