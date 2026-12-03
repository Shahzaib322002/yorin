//! One sync (contract § Push and pull): pull to the end, apply what is newer in the cloud and push what is newer
//! here (at most 2000 rows per call), then pull once more.

use std::sync::Mutex;

use serde::Serialize;
use serde_json::{json, Value};
use yorin_db::rusqlite::Connection;

use crate::{
    merge::{Row, Table, WireRow},
    store::{self, Counts},
    time, AccountError, Client, Result,
};

/// Rows per `sync_push` call (the server refuses more).
pub const PUSH_BATCH: usize = 2000;
/// Rows per table per `sync_pull` page.
pub const PULL_LIMIT: i64 = 1000;
/// A runaway server can't keep a sync pulling forever.
const MAX_PAGES: usize = 10_000;

#[derive(Debug, Clone, PartialEq)]
pub struct Pulled {
    pub rows: Vec<Row>,
    pub cursor: i64,
    pub more: bool,
    /// Unix ms, the server's clock.
    pub server_time: Option<i64>,
}

#[derive(Debug, Clone, Default, PartialEq, Serialize)]
pub struct SyncReport {
    pub pulled: u32,
    pub pushed: u32,
    pub applied: u32,
    pub manga_changed: bool,
    pub media_changed: bool,
    #[serde(skip)]
    pub counts: Counts,
}

/// The rows of one push call each.
pub fn batches(rows: &[Row]) -> std::slice::Chunks<'_, Row> {
    rows.chunks(PUSH_BATCH)
}

/// `{library: [...], progress: [...], categories: [...]}` for `p_changes`.
pub fn changes(rows: &[Row]) -> Value {
    let mut out = json!({ "library": [], "progress": [], "categories": [] });
    for row in rows {
        if let Some(list) = out[row.table.name()].as_array_mut() {
            list.push(serde_json::to_value(row.to_wire()).unwrap_or(Value::Null));
        }
    }
    out
}

impl Client {
    /// One `sync_push` call (≤ [`PUSH_BATCH`] rows). Returns the rows the server changed.
    pub async fn sync_push(&self, token: &str, rows: &[Row]) -> Result<i64> {
        if rows.len() > PUSH_BATCH {
            return Err(AccountError::Invalid(format!("at most {PUSH_BATCH} rows per push")));
        }
        let req = self
            .request("POST", "/rest/v1/rpc/sync_push")
            .json(&json!({ "p_changes": changes(rows) }));
        Ok(self.send(req, Some(token)).await?.as_i64().unwrap_or(0))
    }

    /// One `sync_pull` page after `cursor`.
    pub async fn sync_pull(&self, token: &str, cursor: i64) -> Result<Pulled> {
        let req = self
            .request("POST", "/rest/v1/rpc/sync_pull")
            .json(&json!({ "p_cursor": cursor, "p_limit": PULL_LIMIT }));
        let v = self.send(req, Some(token)).await?;
        let mut rows = Vec::new();
        for table in Table::ALL {
            for item in v.get(table.name()).and_then(Value::as_array).into_iter().flatten() {
                let wire: WireRow = serde_json::from_value(item.clone())?;
                rows.push(Row::from_wire(table, &wire)?);
            }
        }
        let next = v
            .get("cursor")
            .and_then(|c| c.as_i64().or_else(|| c.as_str().and_then(|s| s.parse().ok())))
            .unwrap_or(cursor);
        Ok(Pulled {
            rows,
            cursor: next.max(cursor),
            more: v.get("more").and_then(Value::as_bool).unwrap_or(false),
            server_time: v.get("server_time").and_then(Value::as_str).and_then(time::parse_iso),
        })
    }
}

fn lock(db: &Mutex<Connection>) -> std::sync::MutexGuard<'_, Connection> {
    db.lock().unwrap_or_else(|e| e.into_inner())
}

/// Pulls every page after the stored cursor into the mirror. Returns (rows received, rows that changed).
pub async fn pull_all(
    client: &Client,
    token: &str,
    db: &Mutex<Connection>,
    now: &(dyn Fn() -> i64 + Sync),
) -> Result<(u32, usize)> {
    let mut cursor = store::meta_i64(&lock(db), store::META_CURSOR)?;
    let (mut received, mut changed) = (0u32, 0usize);
    for _ in 0..MAX_PAGES {
        let page = client.sync_pull(token, cursor).await?;
        let arrived = now();
        {
            let mut conn = lock(db);
            changed += store::store_pulled(&mut conn, &page.rows)?;
            store::meta_set(&conn, store::META_CURSOR, &page.cursor.to_string())?;
            if let Some(server) = page.server_time {
                store::meta_set(&conn, store::META_OFFSET, &(server - arrived).to_string())?;
            }
        }
        received += page.rows.len() as u32;
        let stuck = page.cursor == cursor && page.more;
        cursor = page.cursor;
        if !page.more || stuck {
            break;
        }
    }
    Ok((received, changed))
}

/// Pushes rows in batches; each accepted batch goes into the mirror.
pub async fn push_all(client: &Client, token: &str, db: &Mutex<Connection>, rows: &[Row]) -> Result<u32> {
    let mut pushed = 0;
    for batch in batches(rows) {
        client.sync_push(token, batch).await?;
        store::record_pushed(&mut lock(db), batch)?;
        pushed += batch.len() as u32;
    }
    Ok(pushed)
}

/// A whole sync. `now` is the device clock (ms).
pub async fn run(
    client: &Client,
    token: &str,
    user_id: &str,
    db: &Mutex<Connection>,
    now: &(dyn Fn() -> i64 + Sync),
) -> Result<SyncReport> {
    store::bind_user(&lock(db), user_id)?;
    let mut report = SyncReport::default();
    let (received, _) = pull_all(client, token, db, now).await?;
    report.pulled += received;

    let reconcile = |report: &mut SyncReport| -> Result<Vec<Row>> {
        let mut conn = lock(db);
        let offset = store::meta_i64(&conn, store::META_OFFSET)?;
        let r = store::reconcile(&mut conn, offset, now())?;
        report.applied += r.applied;
        report.manga_changed |= r.manga_changed;
        report.media_changed |= r.media_changed;
        Ok(r.push)
    };
    let push = reconcile(&mut report)?;
    report.pushed += push_all(client, token, db, &push).await?;

    let (received, changed) = pull_all(client, token, db, now).await?;
    report.pulled += received;
    if changed > 0 {
        // Someone else synced meanwhile: take it now, and send what this device still has newer.
        let push = reconcile(&mut report)?;
        report.pushed += push_all(client, token, db, &push).await?;
    }
    let conn = lock(db);
    store::meta_set(&conn, store::META_LAST_SYNC, &now().to_string())?;
    report.counts = store::counts(&conn)?;
    Ok(report)
}
